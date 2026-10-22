import Combine
import SwiftUI
import UIKit

#if canImport(HowmCore)
  import HowmCore
#endif

@MainActor final class EditorCommands: ObservableObject {
  weak var view: UITextView?
  func undo() { view?.undoManager?.undo() }
  func redo() { view?.undoManager?.redo() }
}
struct TextReplacement {
  let range: NSRange
  let value: String
}

struct RawEditor: UIViewRepresentable {
  @Binding var text: String
  @Binding var selection: NSRange
  var initialSelection: NSRange
  var commands: EditorCommands? = nil
  var initialReplacement: TextReplacement? = nil
  var syntaxHighlighting = true
  func makeUIView(context: Context) -> UITextView {
    let view = UITextView()
    view.delegate = context.coordinator
    view.font = .monospacedSystemFont(ofSize: 16, weight: .regular)
    view.backgroundColor = .systemBackground
    view.textColor = .label
    view.autocorrectionType = .no
    view.autocapitalizationType = .none
    view.smartQuotesType = .no
    view.smartDashesType = .no
    view.smartInsertDeleteType = .no
    view.textContainerInset = UIEdgeInsets(top: 16, left: 12, bottom: 32, right: 12)
    view.alwaysBounceVertical = true
    view.keyboardDismissMode = .interactive
    view.text = text
    view.selectedRange = initialSelection
    context.coordinator.highlighter.enabled = syntaxHighlighting
    context.coordinator.highlighter.attach(to: view)
    commands?.view = view
    DispatchQueue.main.async {
      view.scrollRangeToVisible(initialSelection)
      if let change = initialReplacement,
        let start = view.position(from: view.beginningOfDocument, offset: change.range.location),
        let end = view.position(from: start, offset: change.range.length),
        let range = view.textRange(from: start, to: end)
      {
        view.becomeFirstResponder()
        view.replace(range, withText: change.value)
        context.coordinator.textViewDidChange(view)
      }
    }
    return view
  }
  func updateUIView(_ view: UITextView, context: Context) {
    context.coordinator.parent = self
    context.coordinator.highlighter.enabled = syntaxHighlighting
    if !Howm.literalEqual(view.text, text), view.markedTextRange == nil {
      let old = view.selectedRange
      // Programmatic changes use the text input API so Undo remains available.
      if let range = view.textRange(from: view.beginningOfDocument, to: view.endOfDocument) {
        view.replace(range, withText: text)
      }
      view.selectedRange = NSRange(location: min(old.location, text.utf16.count), length: 0)
    }
  }
  func makeCoordinator() -> Coordinator { Coordinator(self) }
  final class Coordinator: NSObject, UITextViewDelegate {
    var parent: RawEditor
    let highlighter = MarkdownTextHighlighter()
    init(_ parent: RawEditor) { self.parent = parent }
    func textViewDidChange(_ view: UITextView) {
      guard !highlighter.isApplying else { return }
      if view.markedTextRange == nil { parent.text = view.text }
      parent.selection = view.selectedRange
      highlighter.schedule()
    }
    func textViewDidChangeSelection(_ view: UITextView) {
      guard !highlighter.isApplying else { return }
      parent.selection = view.selectedRange
      if view.markedTextRange == nil, !Howm.literalEqual(parent.text, view.text) {
        parent.text = view.text
      }
      highlighter.schedule()
    }
  }
}

struct EditorView: View {
  @EnvironmentObject var store: Store
  @Environment(\.dismiss) var dismiss
  let target: EditTarget
  @StateObject private var commands = EditorCommands()
  @AppStorage("markdownHighlighting") private var syntaxHighlighting = true
  @State private var text = ""
  @State private var savedStatus = "端末に保存済み"
  let statusTimer = Timer.publish(every: 5, on: .main, in: .common).autoconnect()
  @State private var baseline: DiskDocument?
  @State private var selection = NSRange(location: 0, length: 0)
  @State private var initial = NSRange(location: 0, length: 0)
  @State private var ready = false
  @State private var message: String?
  @State private var conflict = false
  @State private var latest = ""
  @State private var showLatest = false
  @State private var closing = false
  @State private var dateInput = ""
  @State private var changingDate = false
  @State private var dateSnapshot = ""
  @State private var keywordPicker = false
  @State private var linkPicker = false
  @State private var relatedPicker = false
  @State private var destination: EditTarget?
  @State private var linkResults: [Note] = []
  var dirty: Bool { baseline.map { !Howm.literalEqual($0.text, text) } ?? false }
  var body: some View {
    NavigationStack {
      Group {
        if ready {
          RawEditor(
            text: $text, selection: $selection, initialSelection: initial, commands: commands,
            initialReplacement: target.completing.map {
              TextReplacement(
                range: NSRange(
                  location: Howm.offset(line: $0.line, in: text) + $0.range.location,
                  length: $0.range.length), value: Howm.completion($0, today: .local()))
            }, syntaxHighlighting: syntaxHighlighting
          ).onChange(of: text) { _, value in store.update(path: target.note.path, text: value) }
        } else {
          ProgressView()
        }
      }
      .navigationTitle(target.note.title).navigationBarTitleDisplayMode(.inline)
      .safeAreaInset(edge: .bottom) {
        HStack {
          Text(target.note.path).lineLimit(1)
          Spacer()
          Text(dirty ? "未保存" : savedStatus)
        }.font(.caption).padding(8).background(.bar)
      }
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("閉じる") { if dirty { closing = true } else { dismiss() } }
        }
        ToolbarItem(placement: .primaryAction) { Button("保存") { save() }.disabled(!dirty) }
        ToolbarItem(placement: .bottomBar) {
          Menu {
            Toggle("Markdownハイライト", isOn: $syntaxHighlighting)
            Button("取り消す") { commands.undo() }
            Button("やり直す") { commands.redo() }
            Button("リマインダを完了") { complete() }
            Button("日付を変更") {
              dateInput = CivilDate.local().description
              dateSnapshot = text
              changingDate = true
            }
            Button("今日の日付を挿入") { replaceSelection("[\(CivilDate.local())]") }
            Button("キーワードを挿入") { keywordPicker = true }
            Button("リンクを開く") { follow() }
            Button("関連メモ") { related() }
          } label: {
            Label("操作", systemImage: "ellipsis.circle")
          }
        }
      }
      .task {
        do {
          let doc = try store.open(target.note)
          baseline = doc
          text = store.drafts[target.note.path] ?? doc.text
          initial = NSRange(
            location: Howm.offset(line: target.line, in: text) + (target.range?.location ?? 0),
            length: target.range?.length ?? 0)
          selection = initial
          savedStatus = store.cloudStatus(path: target.note.path)
          ready = true
        } catch { message = error.localizedDescription }
      }
      .onReceive(statusTimer) { _ in
        if !dirty { savedStatus = store.cloudStatus(path: target.note.path) }
      }
      .alert(
        "操作できません", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })
      ) {
        Button("OK") { if !ready { dismiss() } }
      } message: {
        Text(message ?? "")
      }
      .alert("保存時の競合", isPresented: $conflict) {
        Button("最新版を確認") {
          do {
            latest = try store.coordinatedRead(store.url(target.note.path)).text
            showLatest = true
          } catch { message = error.localizedDescription }
        }
        Button("編集内容を別メモに保存") {
          do {
            _ = try store.create(title: target.note.title + "（競合時のコピー）", body: text)
            message = "編集内容を別ファイルに保存しました。元ファイルへの編集は未保存のままです。"
          } catch { message = error.localizedDescription }
        }
        Button("キャンセル", role: .cancel) {}
      } message: {
        Text("元ファイルは更新されています。編集内容はこの画面に保持しています。")
      }
      .confirmationDialog("未保存の編集があります", isPresented: $closing, titleVisibility: .visible) {
        Button("保存して閉じる") { if save() { dismiss() } }
        Button("編集を破棄", role: .destructive) {
          store.discard(path: target.note.path)
          dismiss()
        }
      }
      .alert("日付を変更", isPresented: $changingDate) {
        TextField("YYYY-MM-DD", text: $dateInput)
        Button("変更") { changeDate() }
        Button("キャンセル", role: .cancel) {}
      }
      .sheet(isPresented: $showLatest) {
        NavigationStack {
          ScrollView {
            Text(latest).font(.system(.body, design: .monospaced)).textSelection(.enabled).frame(
              maxWidth: .infinity, alignment: .leading
            ).padding()
          }.navigationTitle("最新版（読み取り専用）").toolbar { Button("閉じる") { showLatest = false } }
        }
      }
      .sheet(isPresented: $keywordPicker) {
        NavigationStack {
          List(Array(Set(store.notes.flatMap(\.keywords))).sorted(), id: \.self) { word in
            Button(word) {
              replaceSelection(word)
              keywordPicker = false
            }
          }.navigationTitle("キーワード").toolbar { Button("閉じる") { keywordPicker = false } }
        }
      }
      .sheet(isPresented: $linkPicker) {
        NavigationStack {
          List(linkResults) { n in
            Button(n.title) {
              destination = EditTarget(note: n, line: n.startLine)
              linkPicker = false
            }
          }.navigationTitle("リンク先").toolbar { Button("閉じる") { linkPicker = false } }
        }
      }
      .sheet(item: $destination) { EditorView(target: $0).environmentObject(store) }
    }.interactiveDismissDisabled(dirty)
  }
  @discardableResult func save() -> Bool {
    guard let baseline else { return false }
    do {
      self.baseline = try store.save(path: target.note.path, text: text, baseline: baseline)
      savedStatus = store.cloudStatus(path: target.note.path)
      return true
    } catch {
      if (error as NSError).domain == "howm.conflict" {
        conflict = true
      } else {
        message = error.localizedDescription
      }
      return false
    }
  }
  func replaceSelection(_ value: String) {
    let ns = text as NSString
    guard NSMaxRange(selection) <= ns.length else { return }
    text = ns.replacingCharacters(in: selection, with: value)
  }
  func current() -> (Note, Int)? {
    let line = (text as NSString).substring(to: min(selection.location, text.utf16.count)).utf16
      .filter { $0 == 10 }.count
    guard
      let note = Howm.parse(path: target.note.path, text: text, modified: Date()).first(where: {
        $0.startLine <= line && line < $0.endLine
      })
    else { return nil }
    return (note, line)
  }
  func complete() {
    guard let (note, line) = current(),
      let r = note.reminders.first(where: { $0.line == line && $0.kind != "." })
    else {
      message = "この行に未完了リマインダはありません。"
      return
    }
    let range = NSRange(
      location: Howm.offset(line: line, in: text) + r.range.location, length: r.range.length)
    text = (text as NSString).replacingCharacters(
      in: range, with: Howm.completion(r, today: .local()))
  }
  func changeDate() {
    guard Howm.literalEqual(text, dateSnapshot) else {
      message = "入力中に文書が変わりました。もう一度操作してください。"
      return
    }
    guard CivilDate(dateInput) != nil, let (n, line) = current() else {
      message = "有効な日付を入力してください。"
      return
    }
    let active = n.active[line - n.startLine]
    guard let re = try? NSRegularExpression(pattern: #"\[\d{4}-\d{2}-\d{2}"#),
      let m = re.firstMatch(in: active, range: NSRange(location: 0, length: active.utf16.count))
    else {
      message = "この行に日付がありません。"
      return
    }
    text = (text as NSString).replacingCharacters(
      in: NSRange(location: Howm.offset(line: line, in: text) + m.range.location + 1, length: 10),
      with: dateInput)
  }
  func follow() {
    guard let (n, line) = current() else { return }
    let linked = Howm.linkNotes(
      store.notes.filter { $0.path != n.path }
        + Howm.parse(path: n.path, text: text, modified: Date()))
    guard let current = linked.first(where: { $0.id == n.id }),
      let link = current.links.first(where: {
        $0.line == line
          && NSLocationInRange(selection.location - Howm.offset(line: line, in: text), $0.range)
      })
    else {
      message = "カーソル位置にhowmリンクがありません。"
      return
    }
    if let found = store.follow(link.target, from: n) {
      destination = EditTarget(note: found, line: found.startLine)
    } else {
      linkResults = Howm.search(store.notes, query: link.target)
      linkPicker = true
    }
  }
  func related() {
    guard let (n, _) = current() else { return }
    let terms = n.keywords + (store.notes.first { $0.id == n.id }?.links.map(\.target) ?? [])
    linkResults = store.notes.filter { candidate in
      candidate.id != n.id && terms.contains { Howm.literalContains(candidate.text, $0) }
    }
    linkPicker = true
  }
}
