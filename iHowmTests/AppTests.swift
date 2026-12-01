import SwiftUI
import UIKit
import XCTest

@testable import iHowm

@MainActor final class AppTests: XCTestCase {
  private func makeWindow(frame: CGRect? = nil) throws -> UIWindow {
    let scene = try XCTUnwrap(
      UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first)
    let window = UIWindow(windowScene: scene)
    if let frame {
      window.frame = frame
    }
    return window
  }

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
  func testOpenTodayCreatesOnceAcrossConcurrentRequestsAndReopens() async throws {
    let folder = try fixture()
    defer {
      try? FileManager.default.removeItem(at: folder)
      UserDefaults.standard.removeObject(forKey: "folderBookmark")
    }
    let store = Store()
    try store.select(folder)
    async let first: Void = store.openToday()
    async let second: Void = store.openToday()
    _ = try await (first, second)
    let note = try XCTUnwrap(store.todayTarget?.note)
    XCTAssertEqual(Howm.filenameDate(note.path), .local())
    try await store.openToday()
    XCTAssertEqual(store.notes.count, 1)
    XCTAssertEqual(store.todayTarget?.note.id, note.id)
    XCTAssertEqual(try store.open(note).text, note.source)
  }

  func testOpenTodayWaitsForCloudPlaceholder() async throws {
    let folder = try fixture()
    defer {
      try? FileManager.default.removeItem(at: folder)
      UserDefaults.standard.removeObject(forKey: "folderBookmark")
    }
    let name = "\(CivilDate.local())-090000.md"
    let placeholder = folder.appendingPathComponent(".\(name).icloud")
    try Data().write(to: placeholder)
    let store = Store()
    try store.select(folder)
    do {
      try await store.openToday()
      XCTFail("Created a note while its iCloud placeholder was present")
    } catch {
      XCTAssertTrue(error.localizedDescription.contains(name))
    }
    XCTAssertNil(store.todayTarget)
    XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [placeholder.lastPathComponent])
    try FileManager.default.removeItem(at: placeholder)
    try Data("# Downloaded".utf8).write(to: folder.appendingPathComponent(name))
    try await store.openToday()
    XCTAssertEqual(store.todayTarget?.note.title, "Downloaded")
  }

  func testInaccessibleFolderDoesNotCreateTodaysNote() async throws {
    let folder = try fixture()
    defer { UserDefaults.standard.removeObject(forKey: "folderBookmark") }
    let store = Store()
    try store.select(folder)
    try await loaded(store)
    try FileManager.default.removeItem(at: folder)
    do {
      try await store.openToday()
      XCTFail("Created a note after the provider folder disappeared")
    } catch {
      XCTAssertNil(store.todayTarget)
      XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
    }
  }

  func testIntentOpensTodaysNoteInAppStore() async throws {
    let folder = try fixture()
    defer {
      try? FileManager.default.removeItem(at: folder)
      UserDefaults.standard.removeObject(forKey: "folderBookmark")
    }
    let name = "\(CivilDate.local())-123456.md"
    try Data("# Shortcut".utf8).write(to: folder.appendingPathComponent(name))
    let store = Store.shared
    try store.select(folder)
    _ = try await OpenTodayNoteIntent().perform()
    let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
    var editor: UIViewController?
    for _ in 0..<100 {
      editor = scene.windows.compactMap { $0.rootViewController?.presentedViewController }
        .first { textView(in: $0.view)?.text == "# Shortcut" && !$0.isBeingPresented }
      if editor != nil { break }
      try await Task.sleep(for: .milliseconds(30))
    }
    let presented = try XCTUnwrap(editor)
    defer { presented.dismiss(animated: false) }
    _ = try await OpenTodayNoteIntent().perform()
    for _ in 0..<100 {
      if store.todayTarget == nil { break }
      try await Task.sleep(for: .milliseconds(20))
    }
    XCTAssertNil(store.todayTarget)
    XCTAssertNil(presented.presentedViewController)
    XCTAssertNotNil(presented.presentingViewController)
    XCTAssertEqual(store.notes.count, 1)
  }

  func testTextViewKeepsCRLFAndUndo() throws {
    let initial = "前文\r\n# 😀 **A**  \r\n[2026-10-21]!7 task\r\n# B\r\n"
    var text = initial
    var selection = NSRange(location: 0, length: 0)
    let editor = RawEditor(
      text: Binding(get: { text }, set: { text = $0 }),
      selection: Binding(get: { selection }, set: { selection = $0 }), initialSelection: selection)
    let host = UIHostingController(rootView: editor)
    let window = try makeWindow()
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

  func testDateInsertionReplacesUTF16SelectionAndSupportsUndoRedo() async throws {
    var text = "日本語😀 selected end"
    var selection = (text as NSString).range(of: "selected")
    let original = text
    let originalSelection = selection
    let commands = EditorCommands()
    let editor = RawEditor(
      text: Binding(get: { text }, set: { text = $0 }),
      selection: Binding(get: { selection }, set: { selection = $0 }),
      initialSelection: selection, commands: commands)
    let host = UIHostingController(rootView: editor)
    let window = try makeWindow()
    window.rootViewController = host
    window.makeKeyAndVisible()
    defer { window.isHidden = true }
    host.view.layoutIfNeeded()
    try await Task.sleep(for: .milliseconds(40))

    XCTAssertEqual(commands.selectionForEditing(), originalSelection)
    XCTAssertTrue(commands.replace(originalSelection, with: "[2026-12-02]"))
    XCTAssertEqual(text, "日本語😀 [2026-12-02] end")
    XCTAssertEqual(selection, NSRange(location: originalSelection.location + 12, length: 0))
    XCTAssertTrue(commands.view?.isFirstResponder == true)
    commands.undo()
    try await Task.sleep(for: .milliseconds(20))
    XCTAssertEqual(text, original)
    commands.redo()
    try await Task.sleep(for: .milliseconds(20))
    XCTAssertEqual(text, "日本語😀 [2026-12-02] end")
  }

  func testDateInsertionAtCursorAndCancelLeavesTextUnchanged() async throws {
    var text = "😀末尾"
    var selection = NSRange(location: text.utf16.count, length: 0)
    let commands = EditorCommands()
    let editor = RawEditor(
      text: Binding(get: { text }, set: { text = $0 }),
      selection: Binding(get: { selection }, set: { selection = $0 }),
      initialSelection: selection, commands: commands)
    let host = UIHostingController(rootView: editor)
    let window = try makeWindow()
    window.rootViewController = host
    window.makeKeyAndVisible()
    defer { window.isHidden = true }
    host.view.layoutIfNeeded()
    try await Task.sleep(for: .milliseconds(40))

    var request = DateInsertionRequest(selection: selection)
    request.choose(CivilDate("2026-12-02")!)
    request.cancel()
    if let date = request.date {
      _ = commands.replace(request.selection, with: "[\(date)]")
    }
    XCTAssertEqual(text, "😀末尾")
    XCTAssertEqual(commands.selectionForEditing(), selection)
    XCTAssertTrue(commands.replace(selection, with: "[2026-12-02]"))
    XCTAssertEqual(text, "😀末尾[2026-12-02]")
  }
}

extension AppTests {
  private func textView(in view: UIView) -> UITextView? {
    if let text = view as? UITextView { return text }
    return view.subviews.lazy.compactMap { self.textView(in: $0) }.first
  }

  func testLinkHitTestingPreservesEditingAndIgnoresMarginsAndIME() throws {
    let original =
      "# A\n😀 [日本語のリンク](https://example.com/long/path/that/wraps)\n"
      + String(repeating: "本文\n", count: 50)
      + "https://example.org\n"
    var source = original
    var selection = NSRange(location: 0, length: 0)
    var opened: [TappableLink] = []
    let links = Howm.linkNotes(Howm.parse(path: "a.md", text: source, modified: Date()))
      .flatMap { Howm.tappableLinks(in: $0) }
    let editor = RawEditor(
      text: Binding(get: { source }, set: { source = $0 }),
      selection: Binding(get: { selection }, set: { selection = $0 }),
      initialSelection: selection, syntaxHighlighting: false,
      linkAt: { offset in links.first { NSLocationInRange(offset, $0.range) } },
      onOpenLink: { opened.append($0) })
    let host = UIHostingController(rootView: editor)
    let window = try makeWindow(frame: CGRect(x: 0, y: 0, width: 240, height: 300))
    window.rootViewController = host
    window.makeKeyAndVisible()
    defer { window.isHidden = true }
    host.view.layoutIfNeeded()
    let view = try XCTUnwrap(textView(in: host.view))
    let coordinator = try XCTUnwrap(view.delegate as? RawEditor.Coordinator)
    func rects(_ link: TappableLink) throws -> [CGRect] {
      let start = try XCTUnwrap(
        view.position(from: view.beginningOfDocument, offset: link.range.location))
      let end = try XCTUnwrap(view.position(from: start, offset: link.range.length))
      let range = try XCTUnwrap(view.textRange(from: start, to: end))
      return view.selectionRects(for: range).map(\.rect).filter { !$0.isEmpty }
    }
    for link in links {
      var index = link.range.location
      while index < NSMaxRange(link.range) {
        let character = (source as NSString).rangeOfComposedCharacterSequence(at: index)
        let start = try XCTUnwrap(
          view.position(from: view.beginningOfDocument, offset: character.location))
        let end = try XCTUnwrap(view.position(from: start, offset: character.length))
        let range = try XCTUnwrap(view.textRange(from: start, to: end))
        let rect = view.firstRect(for: range)
        let top = min(max(0, rect.minY - 16), max(0, view.contentSize.height - view.bounds.height))
        view.setContentOffset(CGPoint(x: 0, y: top), animated: false)
        view.layoutIfNeeded()
        let point = CGPoint(x: rect.midX, y: rect.midY)
        let hit = try XCTUnwrap(
          coordinator.link(at: point, in: view),
          "character=\(character) rect=\(rect) bounds=\(view.bounds)")
        XCTAssertEqual(hit.1, link)
        index = NSMaxRange(character)
      }
    }
    view.setContentOffset(.zero, animated: false)
    let rect = try XCTUnwrap(rects(links[0]).first)
    XCTAssertNil(coordinator.link(at: CGPoint(x: 1, y: rect.midY), in: view))
    XCTAssertNil(coordinator.link(at: CGPoint(x: view.bounds.maxX - 1, y: rect.midY), in: view))
    XCTAssertNil(coordinator.link(at: CGPoint(x: rect.midX, y: -20), in: view))
    let beforeSelection = view.selectedRange
    XCTAssertTrue(coordinator.activate(links[0], at: links[0].range.location, in: view))
    XCTAssertEqual(opened, [links[0]])
    XCTAssertEqual(view.selectedRange, beforeSelection)
    XCTAssertEqual(Array(view.text.utf16), Array(original.utf16))
    XCTAssertEqual(Array(source.utf16), Array(original.utf16))
    // Long-press selection and input still belong to the editable UITextView.
    XCTAssertTrue(view.isEditable)
    XCTAssertTrue(view.isSelectable)
    XCTAssertTrue(view.gestureRecognizers?.contains { $0 is LinkTapGestureRecognizer } == true)
    view.becomeFirstResponder()
    view.selectedRange = NSRange(location: view.text.utf16.count, length: 0)
    view.setMarkedText("にほん", selectedRange: NSRange(location: 3, length: 0))
    XCTAssertNotNil(view.markedTextRange)
    XCTAssertFalse(coordinator.activate(links[0], at: links[0].range.location, in: view))
    XCTAssertNil(coordinator.link(at: CGPoint(x: rect.midX, y: rect.midY), in: view))
    XCTAssertEqual(opened.count, 1)
    view.unmarkText()
    coordinator.parent.linkAt = { _ in nil }
    XCTAssertFalse(coordinator.activate(links[0], at: links[0].range.location, in: view))
  }

  func testStoreLinkResolutionAndDraftSnapshots() async throws {
    UserDefaults.standard.removeObject(forKey: "folderBookmark")
    let folder = try fixture()
    defer {
      try? FileManager.default.removeItem(at: folder)
      UserDefaults.standard.removeObject(forKey: "folderBookmark")
      UserDefaults.standard.removeObject(forKey: "drafts:" + folder.path)
    }
    try FileManager.default.createDirectory(
      at: folder.appendingPathComponent("sub"), withIntermediateDirectories: true)
    try Data("# Origin\nshared\n".utf8).write(to: folder.appendingPathComponent("sub/a.md"))
    try Data("# First\nunique shared\n# Second\nbody\n".utf8).write(
      to: folder.appendingPathComponent("b.md"))
    let store = Store()
    try store.select(folder)
    try await loaded(store)
    let origin = try XCTUnwrap(store.notes.first { $0.path == "sub/a.md" })
    func resolve(_ target: String) -> NoteLinkResolution {
      store.resolve(
        TappableLink(range: NSRange(location: 0, length: 1), destination: .note(target)),
        from: origin)
    }
    guard case .note(let pathNote) = resolve("../b.md") else { return XCTFail("relative path") }
    XCTAssertEqual(pathNote.title, "First")
    guard case .note(let keywordNote) = resolve("unique") else { return XCTFail("single result") }
    XCTAssertEqual(keywordNote.id, pathNote.id)
    guard case .choices(let choices) = resolve("shared") else { return XCTFail("multiple results") }
    XCTAssertEqual(choices.count, 2)
    guard case .missing(let missing) = resolve("missing") else { return XCTFail("missing result") }
    XCTAssertEqual(missing, "missing")
    guard case .missing = resolve("../../outside.md") else { return XCTFail("outside root") }

    let base = try store.open(origin)
    store.update(path: origin.path, text: "# Origin\nparent draft\n")
    store.update(path: origin.path, text: "# Origin\ndescendant draft\n")
    var snapshot = try XCTUnwrap(store.editorSnapshot(path: origin.path))
    XCTAssertEqual(snapshot.text, "# Origin\ndescendant draft\n")
    XCTAssertEqual(snapshot.baseline.bytes, base.bytes)
    let saved = try store.save(path: origin.path, text: snapshot.text, baseline: snapshot.baseline)
    snapshot = try XCTUnwrap(store.editorSnapshot(path: origin.path))
    XCTAssertEqual(snapshot.baseline.bytes, saved.bytes)
    XCTAssertEqual(snapshot.text, saved.text)
    XCTAssertNil(store.drafts[origin.path])
    store.update(path: origin.path, text: saved.text + "next draft\n")
    snapshot = try XCTUnwrap(store.editorSnapshot(path: origin.path))
    try Data("# External\n".utf8).write(to: folder.appendingPathComponent(origin.path))
    XCTAssertThrowsError(
      try store.save(path: origin.path, text: snapshot.text, baseline: snapshot.baseline))
  }

  func testLinkActionsOpenWebURLAndReportFailures() throws {
    let note = try XCTUnwrap(Howm.parse(path: "a.md", text: "# A", modified: Date()).first)
    let url = try XCTUnwrap(URL(string: "https://example.com"))
    var urls: [URL] = []
    var notes: [Note] = []
    var choices: [Note] = []
    var messages: [String] = []
    var completion: ((Bool) -> Void)?
    func open(_ resolution: NoteLinkResolution) {
      NoteLinkActions.open(
        resolution,
        openURL: { url, callback in
          urls.append(url)
          completion = callback
        }, openNote: { notes.append($0) }, choose: { choices = $0 }, report: { messages.append($0) }
      )
    }
    open(.web(url))
    XCTAssertEqual(urls, [url])
    XCTAssertTrue(messages.isEmpty)
    completion?(false)
    XCTAssertEqual(messages, ["このURLを開けませんでした。"])
    completion?(true)
    XCTAssertEqual(messages.count, 1)
    open(.note(note))
    XCTAssertEqual(notes.map(\.id), [note.id])
    open(.choices([note, note]))
    XCTAssertEqual(choices.count, 2)
    open(.missing("unknown"))
    XCTAssertEqual(messages.last, "「unknown」に一致するメモがありません。")
  }

  func testEditorLinksJumpWithinFileAndUseInjectedBrowser() async throws {
    UserDefaults.standard.removeObject(forKey: "folderBookmark")
    let folder = try fixture()
    defer {
      try? FileManager.default.removeItem(at: folder)
      UserDefaults.standard.removeObject(forKey: "folderBookmark")
      UserDefaults.standard.removeObject(forKey: "drafts:" + folder.path)
    }
    let original = "# First\r\n[次](%74oken)\r\n[web](https://example.com)\r\n# Second\r\ntoken\r\n"
    try (Data([0xef, 0xbb, 0xbf]) + Data(original.utf8)).write(
      to: folder.appendingPathComponent("a.md"))
    let store = Store()
    try store.select(folder)
    try await loaded(store)
    let note = try XCTUnwrap(store.notes.first { $0.title == "First" })
    var urls: [URL] = []
    let host = UIHostingController(
      rootView:
        EditorView(target: EditTarget(note: note, line: 0)).environmentObject(store)
        .environment(
          \.openURL,
          OpenURLAction { url in
            urls.append(url)
            return .handled
          }))
    let window = try makeWindow()
    window.rootViewController = host
    window.makeKeyAndVisible()
    defer { window.isHidden = true }
    host.view.layoutIfNeeded()
    for _ in 0..<100 {
      if textView(in: host.view) != nil { break }
      try await Task.sleep(for: .milliseconds(20))
    }
    let view = try XCTUnwrap(textView(in: host.view))
    view.becomeFirstResponder()
    view.selectedRange = NSRange(location: view.text.utf16.count, length: 0)
    view.insertText("draft")
    try await Task.sleep(for: .milliseconds(80))
    let coordinator = try XCTUnwrap(view.delegate as? RawEditor.Coordinator)
    let next = try XCTUnwrap(
      coordinator.parent.linkAt?((original as NSString).range(of: "次").location))
    coordinator.parent.onOpenLink?(next)
    XCTAssertNil(host.presentedViewController)
    XCTAssertEqual(view.selectedRange.location, Howm.offset(line: 3, in: original))
    XCTAssertEqual(view.text, original + "draft")
    XCTAssertEqual(store.drafts["a.md"], original + "draft")
    let web = try XCTUnwrap(
      coordinator.parent.linkAt?((original as NSString).range(of: "web").location))
    coordinator.parent.onOpenLink?(web)
    XCTAssertEqual(urls, [URL(string: "https://example.com")!])
    XCTAssertEqual(
      try Data(contentsOf: folder.appendingPathComponent("a.md")),
      Data([0xef, 0xbb, 0xbf]) + Data(original.utf8))
  }

  func testReturningFromLinkedFileAdoptsLatestDraft() async throws {
    UserDefaults.standard.removeObject(forKey: "folderBookmark")
    let folder = try fixture()
    defer {
      try? FileManager.default.removeItem(at: folder)
      UserDefaults.standard.removeObject(forKey: "folderBookmark")
      UserDefaults.standard.removeObject(forKey: "drafts:" + folder.path)
    }
    let original = "# A\n[B](./b.md)\n"
    try Data(original.utf8).write(to: folder.appendingPathComponent("a.md"))
    try Data("# B\nbody\n".utf8).write(to: folder.appendingPathComponent("b.md"))
    let store = Store()
    try store.select(folder)
    try await loaded(store)
    let note = try XCTUnwrap(store.notes.first { $0.path == "a.md" })
    let host = UIHostingController(
      rootView:
        EditorView(target: EditTarget(note: note, line: 0)).environmentObject(store))
    let window = try makeWindow()
    window.rootViewController = host
    window.makeKeyAndVisible()
    defer { window.isHidden = true }
    host.view.layoutIfNeeded()
    for _ in 0..<100 {
      if textView(in: host.view) != nil { break }
      try await Task.sleep(for: .milliseconds(20))
    }
    let view = try XCTUnwrap(textView(in: host.view))
    view.becomeFirstResponder()
    view.selectedRange = NSRange(location: view.text.utf16.count, length: 0)
    view.insertText("parent draft\n")
    try await Task.sleep(for: .milliseconds(80))
    let coordinator = try XCTUnwrap(view.delegate as? RawEditor.Coordinator)
    let link = try XCTUnwrap(
      coordinator.parent.linkAt?((original as NSString).range(of: "[B]").location + 1))
    coordinator.parent.onOpenLink?(link)
    for _ in 0..<100 {
      if let presented = host.presentedViewController, !presented.isBeingPresented { break }
      try await Task.sleep(for: .milliseconds(20))
    }
    let presented = try XCTUnwrap(host.presentedViewController)
    XCTAssertEqual(store.drafts["a.md"], original + "parent draft\n")
    // Another editor in the link chain changes the ancestor file.
    let descendant = original + "parent draft\ndescendant draft\n"
    store.update(path: "a.md", text: descendant)
    let presentation = presented.presentationController
    let delegate = presentation?.delegate
    presented.dismiss(animated: false)
    if let presentation { delegate?.presentationControllerDidDismiss?(presentation) }
    for _ in 0..<100 {
      if view.text == descendant { break }
      try await Task.sleep(for: .milliseconds(20))
    }
    XCTAssertEqual(view.text, descendant)
    XCTAssertEqual(store.drafts["a.md"], descendant)
    XCTAssertEqual(
      try String(contentsOf: folder.appendingPathComponent("a.md"), encoding: .utf8), original)
    XCTAssertFalse(view.undoManager?.canUndo == true)
  }
}

extension AppTests {
  private func highlightedView(_ text: String) throws
    -> (UIWindow, UITextView, MarkdownTextHighlighter)
  {
    let controller = UIViewController()
    let view = UITextView(frame: CGRect(x: 0, y: 0, width: 320, height: 300))
    view.smartInsertDeleteType = .no
    controller.view.addSubview(view)
    let window = try makeWindow()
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
    let (window, view, highlighter) = try highlightedView(source)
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
    let window = try makeWindow()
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
    let (window, view, highlighter) = try highlightedView(
      "**bold** `**code**`\n```\n# code\n```\n")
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

  func testContinuousEditsInLongTextViewKeepSourceAndSelection() throws {
    let source = String(repeating: "日本語 **bold** [link](url)\n", count: 2_000)
    let (window, view, highlighter) = try highlightedView(source)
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
    let (window, view, highlighter) = try highlightedView("**日本**\n")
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
    let (window, view, highlighter) = try highlightedView(source)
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
    let (window, view, highlighter) = try highlightedView(baseline.text)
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
    let window = try makeWindow()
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
