import SwiftUI
import UIKit
import XCTest

@testable import iHowm

@MainActor final class AppTests: XCTestCase {
  func fixture() throws -> URL {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    return root
  }
  func loaded(_ store: Store) async throws {
    for _ in 0..<100 {
      if !store.loading { return }
      try await Task.sleep(for: .milliseconds(20))
    }
    XCTFail("scan did not finish")
  }
  func testStorePreservesSourceAndDraftBaseline() async throws {
    UserDefaults.standard.removeObject(forKey: "folderBookmark")
    let folder = try fixture()
    defer {
      try? FileManager.default.removeItem(at: folder)
      UserDefaults.standard.removeObject(forKey: "folderBookmark")
    }
    let file = folder.appendingPathComponent("x.md")
    let original =
      Data([0xef, 0xbb, 0xbf]) + Data("前文\r\n# A\r\n[2026-10-14]+7 todo\r\n# B\r\n末尾  ".utf8)
    try original.write(to: file)
    let store = Store()
    try store.select(folder)
    try await loaded(store)
    XCTAssertEqual(store.notes.count, 2)
    let base = try store.open(store.notes[0])
    let edited = base.text.replacingOccurrences(of: "todo", with: "done")
    store.update(path: "x.md", text: edited)
    XCTAssertEqual(try Data(contentsOf: file), original)
    let restored = Store()
    try await loaded(restored)
    XCTAssertEqual(restored.drafts["x.md"], edited)
    try Data("# external\n".utf8).write(to: file)
    restored.refresh()
    try await loaded(restored)
    let restoredNote = try XCTUnwrap(restored.notes.first { $0.title == "A" })
    let restoredBase = try restored.open(restoredNote)
    XCTAssertEqual(restoredBase.bytes, original)
    XCTAssertThrowsError(try restored.save(path: "x.md", text: edited, baseline: restoredBase))
    XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "# external\n")
    restored.discard(path: "x.md")
    try await loaded(restored)
  }
  func testCreateNeverOverwritesAndPreservesTemplate() async throws {
    UserDefaults.standard.removeObject(forKey: "folderBookmark")
    let folder = try fixture()
    defer {
      try? FileManager.default.removeItem(at: folder)
      UserDefaults.standard.removeObject(forKey: "folderBookmark")
      UserDefaults.standard.removeObject(forKey: "filenamePattern")
    }
    let store = Store()
    try store.select(folder)
    try await loaded(store)
    store.filenamePattern = "same.md"
    let a = try store.create(title: "{body}", body: "one")
    let b = try store.create(title: "B", body: "two")
    XCTAssertEqual(a.path, "same.md")
    XCTAssertEqual(b.path, "same-1.md")
    XCTAssertTrue(a.source.contains("# {body}"))
    XCTAssertTrue(a.source.contains("one"))
    XCTAssertEqual(
      try String(contentsOf: folder.appendingPathComponent(a.path), encoding: .utf8), a.source)
  }
  func testTextViewKeepsCRLFAndUndo() throws {
    let initial = "前文\r\n# 😀 **A**  \r\n[2026-10-21]!7 task\r\n# B\r\n"
    var text = initial
    var selection = NSRange(location: 0, length: 0)
    let editor = RawEditor(
      text: Binding(get: { text }, set: { text = $0 }),
      selection: Binding(get: { selection }, set: { selection = $0 }), initialSelection: selection)
    let host = UIHostingController(rootView: editor)
    let window = UIWindow(frame: UIScreen.main.bounds)
    window.rootViewController = host
    window.makeKeyAndVisible()
    host.view.layoutIfNeeded()
    func find(_ v: UIView) -> UITextView? {
      if let t = v as? UITextView { return t }
      for c in v.subviews { if let t = find(c) { return t } }
      return nil
    }
    let view = try XCTUnwrap(find(host.view))
    XCTAssertEqual(Array(view.text.utf16), Array(initial.utf16))
    let coordinator = editor.makeCoordinator()
    view.becomeFirstResponder()
    let ns = view.text as NSString
    let token = ns.range(of: "[2026-10-21]!7")
    let start = try XCTUnwrap(view.position(from: view.beginningOfDocument, offset: token.location))
    let end = try XCTUnwrap(view.position(from: start, offset: token.length))
    let range = try XCTUnwrap(view.textRange(from: start, to: end))
    view.replace(range, withText: "[2026-10-14]. [2026-10-21]:!7")
    coordinator.textViewDidChange(view)
    XCTAssertEqual(
      text,
      initial.replacingOccurrences(of: "[2026-10-21]!7", with: "[2026-10-14]. [2026-10-21]:!7"))
    XCTAssertTrue(view.undoManager?.canUndo == true)
    view.undoManager?.undo()
    coordinator.textViewDidChange(view)
    XCTAssertEqual(Array(text.utf16), Array(initial.utf16))
    window.isHidden = true
  }
}

extension AppTests {
  func testInlineCompletionIsUndoableWithoutSaving() async throws {
    let source = "# A\r\n[2026-10-21]!7 task\r\n"
    var text = source
    var selection = NSRange(location: 0, length: 0)
    let reminder = try XCTUnwrap(
      Howm.parse(path: "x.md", text: source, modified: Date()).first?.reminders.first)
    let range = NSRange(
      location: Howm.offset(line: reminder.line, in: source) + reminder.range.location,
      length: reminder.range.length)
    let commands = EditorCommands()
    let editor = RawEditor(
      text: Binding(get: { text }, set: { text = $0 }),
      selection: Binding(get: { selection }, set: { selection = $0 }), initialSelection: range,
      commands: commands,
      initialReplacement: TextReplacement(
        range: range, value: Howm.completion(reminder, today: CivilDate("2026-10-14")!)))
    let host = UIHostingController(rootView: editor)
    let window = UIWindow(frame: UIScreen.main.bounds)
    window.rootViewController = host
    window.makeKeyAndVisible()
    host.view.layoutIfNeeded()
    try await Task.sleep(for: .milliseconds(100))
    XCTAssertEqual(text, "# A\r\n[2026-10-14]. [2026-10-21]:!7 task\r\n")
    XCTAssertTrue(commands.view?.undoManager?.canUndo == true)
    commands.undo()
    try await Task.sleep(for: .milliseconds(20))
    XCTAssertEqual(text, source)
    commands.redo()
    try await Task.sleep(for: .milliseconds(20))
    XCTAssertTrue(text.contains("[2026-10-14]."))
    window.isHidden = true
  }
}
