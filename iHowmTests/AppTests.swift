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
  private func highlightedView(_ text: String) -> (UIWindow, UITextView, MarkdownTextHighlighter) {
    let controller = UIViewController()
    let view = UITextView(frame: CGRect(x: 0, y: 0, width: 320, height: 300))
    controller.view.addSubview(view)
    let window = UIWindow(frame: UIScreen.main.bounds)
    window.rootViewController = controller
    window.makeKeyAndVisible()
    view.font = MarkdownTextHighlighter.baseFont
    view.text = text
    view.becomeFirstResponder()
    let highlighter = MarkdownTextHighlighter()
    highlighter.attach(to: view)
    highlighter.flush()
    return (window, view, highlighter)
  }

  func testHighlightingPreservesSourceSelectionScrollAndUndoRedo() throws {
    let source = "# 日本語😀\r\n**bold** and *italic*\r\n" + String(repeating: "line\n", count: 200)
    let (window, view, highlighter) = highlightedView(source)
    defer { window.isHidden = true }
    let undo = try XCTUnwrap(view.undoManager)
    undo.removeAllActions()
    undo.groupsByEvent = false
    let selection = (source as NSString).range(of: "bold** and *italic")
    view.selectedRange = selection
    view.setContentOffset(CGPoint(x: 0, y: 200), animated: false)
    let offset = view.contentOffset
    highlighter.enabled = false
    highlighter.flush()
    XCTAssertEqual(view.selectedRange, selection)
    XCTAssertEqual(view.contentOffset, offset)
    XCTAssertEqual(Array(view.text.utf16), Array(source.utf16))
    XCTAssertFalse(undo.canUndo)
    highlighter.enabled = true
    highlighter.flush()
    XCTAssertEqual(view.selectedRange, selection)
    XCTAssertEqual(view.contentOffset, offset)
    XCTAssertFalse(undo.canUndo)
    let boldLocation = (source as NSString).range(of: "bold").location
    let font = try XCTUnwrap(
      view.textStorage.attribute(.font, at: boldLocation, effectiveRange: nil) as? UIFont)
    XCTAssertTrue(font.fontDescriptor.symbolicTraits.contains(.traitBold))

    undo.beginUndoGrouping()
    view.insertText("複数行\n**置換**")
    undo.endUndoGrouping()
    let edited = view.text!
    let editedSelection = view.selectedRange
    highlighter.flush()
    XCTAssertEqual(view.selectedRange, editedSelection)
    XCTAssertEqual(
      edited, (source as NSString).replacingCharacters(in: selection, with: "複数行\n**置換**"))
    undo.undo()
    highlighter.flush()
    XCTAssertEqual(Array(view.text.utf16), Array(source.utf16))
    XCTAssertTrue(undo.canRedo)
    undo.redo()
    highlighter.flush()
    XCTAssertEqual(view.text, edited)
  }

  func testRawEditorPublishesCommittedJapaneseAndResumesHighlighting() async throws {
    var text = "**初期**\n"
    var selection = NSRange(location: 2, length: 2)
    let commands = EditorCommands()
    let editor = RawEditor(
      text: Binding(get: { text }, set: { text = $0 }),
      selection: Binding(get: { selection }, set: { selection = $0 }),
      initialSelection: selection, commands: commands)
    let host = UIHostingController(rootView: editor)
    let window = UIWindow(frame: UIScreen.main.bounds)
    window.rootViewController = host
    window.makeKeyAndVisible()
    host.view.layoutIfNeeded()
    defer { window.isHidden = true }
    try await Task.sleep(for: .milliseconds(60))
    let view = try XCTUnwrap(commands.view)
    view.becomeFirstResponder()
    view.setMarkedText("にほん", selectedRange: NSRange(location: 3, length: 0))
    try await Task.sleep(for: .milliseconds(60))
    XCTAssertNotNil(view.markedTextRange)
    XCTAssertEqual(text, "**初期**\n")
    view.setMarkedText("日本", selectedRange: NSRange(location: 2, length: 0))
    view.unmarkText()
    try await Task.sleep(for: .milliseconds(60))
    XCTAssertEqual(text, "**日本**\n")
    XCTAssertEqual(selection, view.selectedRange)
    let font = try XCTUnwrap(
      view.textStorage.attribute(.font, at: 2, effectiveRange: nil) as? UIFont)
    XCTAssertTrue(font.fontDescriptor.symbolicTraits.contains(.traitBold))
  }

  func testSyntaxRemovalCodePrecedenceAndAdaptiveColors() throws {
    let (window, view, highlighter) = highlightedView("**bold** `**code**`\n```\n# code\n```\n")
    defer { window.isHidden = true }
    view.selectedRange = NSRange(location: 0, length: 2)
    view.insertText("")
    highlighter.flush()
    let plainFont = try XCTUnwrap(
      view.textStorage.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)
    XCTAssertFalse(plainFont.fontDescriptor.symbolicTraits.contains(.traitBold))
    view.selectedRange = NSRange(location: 0, length: 0)
    view.insertText("**")
    highlighter.flush()
    let boldFont = try XCTUnwrap(
      view.textStorage.attribute(.font, at: 2, effectiveRange: nil) as? UIFont)
    XCTAssertTrue(boldFont.fontDescriptor.symbolicTraits.contains(.traitBold))
    let location = (view.text as NSString).range(of: "# code").location
    let codeFont = try XCTUnwrap(
      view.textStorage.attribute(.font, at: location, effectiveRange: nil) as? UIFont)
    XCTAssertEqual(codeFont, MarkdownTextHighlighter.baseFont)
    let color = try XCTUnwrap(
      view.textStorage.attribute(.foregroundColor, at: location, effectiveRange: nil) as? UIColor)
    for appearance in [UIUserInterfaceStyle.light, .dark] {
      let traits = UITraitCollection(userInterfaceStyle: appearance)
      XCTAssertEqual(
        color.resolvedColor(with: traits), UIColor.secondaryLabel.resolvedColor(with: traits))
    }
    let inline = (view.text as NSString).range(of: "`**code**`").location
    XCTAssertNotNil(view.textStorage.attribute(.backgroundColor, at: inline, effectiveRange: nil))
    let inlineFont = try XCTUnwrap(
      view.textStorage.attribute(.font, at: inline, effectiveRange: nil) as? UIFont)
    XCTAssertEqual(inlineFont, MarkdownTextHighlighter.baseFont)
  }

  func testContinuousEditsInLongTextViewKeepSourceAndSelection() {
    let source = String(repeating: "日本語 **bold** [link](url)\n", count: 2_000)
    let (window, view, highlighter) = highlightedView(source)
    defer { window.isHidden = true }
    let middle = source.utf16.count / 2
    view.selectedRange = NSRange(location: middle, length: 0)
    for index in 0..<40 {
      view.insertText("あ")
      let selection = view.selectedRange
      highlighter.flush()
      XCTAssertEqual(view.selectedRange, selection)
      XCTAssertEqual(view.selectedRange.location, middle + index + 1)
    }
    XCTAssertEqual(
      view.text,
      (source as NSString).replacingCharacters(
        in: NSRange(location: middle, length: 0), with: String(repeating: "あ", count: 40)))
  }

  func testMarkedJapaneseTextDefersAttributesUntilCommitAndReconversion() throws {
    let (window, view, highlighter) = highlightedView("**日本**\n")
    defer { window.isHidden = true }
    view.selectedRange = NSRange(location: 2, length: 2)
    for candidate in ["にほん", "日本", "にっぽん", "日本"] {
      view.setMarkedText(
        candidate, selectedRange: NSRange(location: candidate.utf16.count, length: 0))
      XCTAssertNotNil(view.markedTextRange)
      let before = NSAttributedString(attributedString: view.textStorage)
      let selection = view.selectedRange
      highlighter.flush()
      XCTAssertTrue(before.isEqual(to: view.textStorage))
      XCTAssertEqual(view.selectedRange, selection)
      XCTAssertNotNil(view.markedTextRange)
    }
    view.unmarkText()
    highlighter.flush()
    XCTAssertEqual(view.text, "**日本**\n")
    let font = try XCTUnwrap(
      view.textStorage.attribute(.font, at: 2, effectiveRange: nil) as? UIFont)
    XCTAssertTrue(font.fontDescriptor.symbolicTraits.contains(.traitBold))
    // Re-enter composition on already committed source, as reconversion does.
    view.selectedRange = NSRange(location: 2, length: 2)
    view.setMarkedText("にほん", selectedRange: NSRange(location: 3, length: 0))
    highlighter.flush()
    XCTAssertNotNil(view.markedTextRange)
    view.setMarkedText("日本", selectedRange: NSRange(location: 2, length: 0))
    view.unmarkText()
    highlighter.flush()
    XCTAssertEqual(view.text, "**日本**\n")
  }

  func testCopyPasteCutAndCoalescedEditsKeepPlainSource() async throws {
    let source = "# 日本語😀\r\n**bold**\r\n> 引用\r\n"
    let (window, view, highlighter) = highlightedView(source)
    defer { window.isHidden = true }
    let selection = (source as NSString).range(of: "**bold**\r\n> 引用")
    view.selectedRange = selection
    view.copy(nil)
    XCTAssertEqual(UIPasteboard.general.string, "**bold**\r\n> 引用")
    view.selectedRange = NSRange(location: source.utf16.count, length: 0)
    view.paste(nil)
    // UIKit loads clipboard item providers asynchronously.
    for _ in 0..<50 {
      if view.text == source + "**bold**\r\n> 引用" { break }
      try await Task.sleep(for: .milliseconds(10))
    }
    highlighter.flush()
    XCTAssertEqual(view.text, source + "**bold**\r\n> 引用")
    view.selectedRange = selection
    view.cut(nil)
    highlighter.flush()
    XCTAssertEqual(
      view.text,
      (source as NSString).replacingCharacters(in: selection, with: "") + "**bold**\r\n> 引用")
    // Different insert/delete locations before one decoration pass exercise the
    // edit-range union used during rapid typing and IME sessions.
    view.selectedRange = NSRange(location: 0, length: 0)
    view.insertText("```md\n")
    view.selectedRange = NSRange(location: view.text.utf16.count, length: 0)
    view.insertText("\n```\n# after")
    view.selectedRange = NSRange(location: 1, length: 2)
    view.insertText("``")
    highlighter.flush()
    let expected = MarkdownHighlightParser().update(view.text as NSString)
    for span in expected.spans where span.style == .codeBlock {
      XCTAssertEqual(
        view.textStorage.attribute(.foregroundColor, at: span.range.location, effectiveRange: nil)
          as? UIColor, .secondaryLabel)
    }
  }

  func testHighlightingDoesNotChangeSavedBytesOrRestoredDrafts() async throws {
    UserDefaults.standard.removeObject(forKey: "folderBookmark")
    let folder = try fixture()
    defer {
      try? FileManager.default.removeItem(at: folder)
      UserDefaults.standard.removeObject(forKey: "folderBookmark")
      UserDefaults.standard.removeObject(forKey: "drafts:" + folder.path)
    }
    let source = "# 日本語😀\r\n**bold** `code`\r\n- [x] task  \r\n"
    let bytes = Data([0xef, 0xbb, 0xbf]) + Data(source.utf8)
    let file = folder.appendingPathComponent("highlight.md")
    try bytes.write(to: file)
    let store = Store()
    try store.select(folder)
    try await loaded(store)
    let baseline = try store.open(XCTUnwrap(store.notes.first))
    let (window, view, highlighter) = highlightedView(baseline.text)
    defer { window.isHidden = true }
    view.selectedRange = NSRange(location: 0, length: 0)
    view.insertText("前文\r\n")
    highlighter.flush()
    let edited = view.text!
    store.update(path: "highlight.md", text: edited)
    let restored = Store()
    try await loaded(restored)
    XCTAssertEqual(restored.drafts["highlight.md"], edited)
    XCTAssertEqual(try Data(contentsOf: file), bytes)
    _ = try restored.save(path: "highlight.md", text: edited, baseline: baseline)
    XCTAssertEqual(try Data(contentsOf: file), Data([0xef, 0xbb, 0xbf]) + Data(edited.utf8))
    highlighter.enabled = false
    highlighter.flush()
    XCTAssertEqual(view.text, edited)
  }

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
