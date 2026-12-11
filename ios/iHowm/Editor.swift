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
  func selectionForEditing() -> NSRange? {
    guard let view else { return nil }
    if view.markedTextRange != nil {
      view.unmarkText()
      (view.delegate as? RawEditor.Coordinator)?.textViewDidChange(view)
    }
    guard view.markedTextRange == nil else { return nil }
    return view.selectedRange
  }
  @discardableResult func replace(_ range: NSRange, with value: String) -> Bool {
    guard let view, NSMaxRange(range) <= view.text.utf16.count,
      let start = view.position(from: view.beginningOfDocument, offset: range.location),
      let end = view.position(from: start, offset: range.length),
      let textRange = view.textRange(from: start, to: end)
    else { return false }
    view.undoManager?.beginUndoGrouping()
    view.replace(textRange, withText: value)
    view.undoManager?.endUndoGrouping()
    view.selectedRange = NSRange(location: range.location + value.utf16.count, length: 0)
    (view.delegate as? RawEditor.Coordinator)?.textViewDidChange(view)
    view.becomeFirstResponder()
    return true
  }
  func reveal(_ range: NSRange) {
    guard let view, NSMaxRange(range) <= view.text.utf16.count else { return }
    view.resignFirstResponder()
    view.selectedRange = range
    view.scrollRangeToVisible(range)
  }
  func adopt(_ text: String) {
    guard let view, !Howm.literalEqual(view.text, text) else { return }
    let selection = view.selectedRange
    let offset = view.contentOffset
    view.text = text
    // Undo from an older editor version must not overwrite descendant edits.
    view.undoManager?.removeAllActions()
    view.selectedRange = NSRange(location: min(selection.location, text.utf16.count), length: 0)
    view.layoutIfNeeded()
    let top = -view.adjustedContentInset.top
    let bottom = max(
      top, view.contentSize.height - view.bounds.height + view.adjustedContentInset.bottom)
    view.setContentOffset(
      CGPoint(x: offset.x, y: min(max(top, offset.y), bottom)), animated: false)
  }
}

/// A long press remains a text-selection gesture, even if UIKit's text
/// interactions change their recognizers between OS releases.
final class LinkTapGestureRecognizer: UITapGestureRecognizer {
  private var beganAt: TimeInterval = 0
  override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
    beganAt = touches.first?.timestamp ?? 0
    super.touchesBegan(touches, with: event)
  }
  override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
    if (touches.first?.timestamp ?? 0) - beganAt > 0.35 {
      state = .failed
    } else {
      super.touchesEnded(touches, with: event)
    }
  }
}

@MainActor enum NoteLinkActions {
  static func open(
    _ resolution: NoteLinkResolution,
    openURL: (URL, @escaping (Bool) -> Void) -> Void,
    openNote: (Note) -> Void, choose: ([Note]) -> Void,
    report: @escaping (String) -> Void
  ) {
    switch resolution {
    case .web(let url):
      openURL(url) { accepted in
        if !accepted { report("このURLを開けませんでした。") }
      }
    case .note(let note): openNote(note)
    case .choices(let notes): choose(notes)
    case .missing(let target): report("「\(target)」に一致するメモがありません。")
    }
  }
}
struct TextReplacement {
  let range: NSRange
  let value: String
}

struct DateInsertionRequest {
  let selection: NSRange
  var date: CivilDate?

  mutating func choose(_ date: CivilDate) { self.date = date }
  mutating func cancel() { date = nil }
}

struct DateInsertionSheet: View {
  let today: Date
  let insert: (CivilDate) -> Void
  let cancel: () -> Void
  @State private var selectedDate: Date
  @State private var input: String
  @State private var inputError = false

  init(today: Date, insert: @escaping (CivilDate) -> Void, cancel: @escaping () -> Void) {
    self.today = today
    self.insert = insert
    self.cancel = cancel
    let date = CivilDate.local(today)
    _selectedDate = State(initialValue: date.date() ?? today)
    _input = State(initialValue: date.description)
  }

  private var parsedDate: CivilDate? { Howm.dateInput(input, today: today) }
  private var preview: String { parsedDate.map { "[\($0)]" } ?? "—" }

  var body: some View {
    NavigationStack {
      Form {
        DatePicker("日付", selection: $selectedDate, displayedComponents: .date)
          .datePickerStyle(.graphical)
          .environment(\.calendar, CivilDate.localCalendar)
          .environment(\.timeZone, .autoupdatingCurrent)
          .onChange(of: selectedDate) { _, value in
            let day = CivilDate.local(value)
            if input != day.description { input = day.description }
            inputError = false
          }
        Section {
          HStack {
            quickButton("今日", days: 0)
            Spacer()
            quickButton("明日", days: 1)
            Spacer()
            quickButton("1週間後", days: 7)
          }
        }
        Section("簡易日付入力") {
          TextField("today、tomorrow、+N、12/25、mon", text: $input)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .onChange(of: input) { _, value in
              guard let day = Howm.dateInput(value, today: today), let date = day.date() else {
                inputError = true
                return
              }
              inputError = false
              if CivilDate.local(selectedDate) != day { selectedDate = date }
            }
          if inputError {
            Text("有効な日付を入力してください。").foregroundStyle(.red)
          }
        }
        Section("挿入される文字列") {
          Text(preview).font(.system(.body, design: .monospaced)).textSelection(.enabled)
        }
      }
      .navigationTitle("日付を挿入")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("キャンセル", action: cancel) }
        ToolbarItem(placement: .confirmationAction) {
          Button("挿入") { if let parsedDate { insert(parsedDate) } }.disabled(parsedDate == nil)
        }
      }
    }
  }

  private func quickButton(_ title: LocalizedStringKey, days: Int) -> some View {
    Button(title) {
      let calendar = CivilDate.localCalendar
      let start = calendar.startOfDay(for: today)
      guard let date = calendar.date(byAdding: .day, value: days, to: start) else { return }
      selectedDate = date
      input = CivilDate.local(date).description
      inputError = false
    }
    .buttonStyle(.bordered)
  }
}

struct RawEditor: UIViewRepresentable {
  @Binding var text: String
  @Binding var selection: NSRange
  var initialSelection: NSRange
  var commands: EditorCommands? = nil
  var initialReplacement: TextReplacement? = nil
  var syntaxHighlighting = true
  var fontSize: CGFloat = 16
  var linkAt: ((Int) -> TappableLink?)? = nil
  var onOpenLink: ((TappableLink) -> Void)? = nil
  func makeUIView(context: Context) -> UITextView {
    let view = UITextView()
    view.delegate = context.coordinator
    let tap = LinkTapGestureRecognizer(
      target: context.coordinator, action: #selector(Coordinator.openTappedLink(_:)))
    tap.delegate = context.coordinator
    view.addGestureRecognizer(tap)
    view.font = .monospacedSystemFont(ofSize: fontSize, weight: .regular)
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
    context.coordinator.highlighter.fontSize = fontSize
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
    view.font = .monospacedSystemFont(ofSize: fontSize, weight: .regular)
    context.coordinator.highlighter.enabled = syntaxHighlighting
    context.coordinator.highlighter.fontSize = fontSize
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
  final class Coordinator: NSObject, UITextViewDelegate, UIGestureRecognizerDelegate {
    var parent: RawEditor
    let highlighter = MarkdownTextHighlighter()
    private var tappedLink: TappableLink?
    private var tappedOffset: Int?
    init(_ parent: RawEditor) { self.parent = parent }
    func link(at point: CGPoint, in view: UITextView) -> (Int, TappableLink)? {
      guard view.markedTextRange == nil, !view.isDragging, !view.isDecelerating,
        view.bounds.contains(point), let position = view.closestPosition(to: point)
      else { return nil }
      let offset = view.offset(from: view.beginningOfDocument, to: position)
      let source = view.text as NSString
      // closestPosition is a caret boundary, which may be on either side of a
      // glyph. Confirm a complete composed character's actual drawing bounds;
      // nearest-character APIs alone also match empty space beside a line.
      for index in [offset, offset - 1] where index >= 0 && index < source.length {
        let character = source.rangeOfComposedCharacterSequence(at: index)
        guard let start = view.position(from: view.beginningOfDocument, offset: character.location),
          let end = view.position(from: start, offset: character.length),
          let range = view.textRange(from: start, to: end),
          view.selectionRects(for: range).contains(where: { $0.rect.contains(point) }),
          let link = parent.linkAt?(character.location)
        else { continue }
        return (character.location, link)
      }
      return nil
    }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch)
      -> Bool
    {
      guard let view = gestureRecognizer.view as? UITextView,
        let (offset, link) = link(at: touch.location(in: view), in: view)
      else { return false }
      tappedOffset = offset
      tappedLink = link
      return true
    }
    func gestureRecognizer(
      _ gestureRecognizer: UIGestureRecognizer,
      shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
      // Link taps take precedence over UIKit's ordinary caret-placement tap.
      (otherGestureRecognizer as? UITapGestureRecognizer)?.numberOfTapsRequired == 1
    }
    @objc func openTappedLink(_ gesture: UITapGestureRecognizer) {
      guard gesture.state == .ended, let view = gesture.view as? UITextView,
        let offset = tappedOffset, let link = tappedLink
      else { return }
      activate(link, at: offset, in: view)
    }
    @discardableResult func activate(_ link: TappableLink, at offset: Int, in view: UITextView)
      -> Bool
    {
      guard view.markedTextRange == nil, !view.isDragging, !view.isDecelerating,
        parent.linkAt?(offset) == link
      else { return false }
      parent.onOpenLink?(link)
      return true
    }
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
  @Environment(\.openURL) var openURL
  let target: EditTarget
  @StateObject private var commands = EditorCommands()
  @AppStorage("markdownHighlighting") private var syntaxHighlighting = true
  @AppStorage("memoFontSize") private var memoFontSize = 16.0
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
  @State private var pickedNote: Note?
  @State private var displayedTitle: String?
  @State private var linkResults: [Note] = []
  @State private var showingDateInsertion = false
  @State private var dateInsertionRequest: DateInsertionRequest?
  @State private var dateInsertionToday = Date()
  var dirty: Bool { baseline.map { !Howm.literalEqual($0.text, text) } ?? false }
  var dateInsertionButton: some View {
    Button {
      guard let insertionSelection = commands.selectionForEditing() else { return }
      dateInsertionToday = Date()
      dateInsertionRequest = DateInsertionRequest(selection: insertionSelection)
      showingDateInsertion = true
    } label: {
      Image(systemName: "calendar")
    }
    .accessibilityLabel("日付を挿入")
    .contextMenu {
      Button("今日の日付を挿入", systemImage: "calendar") {
        guard let insertionSelection = commands.selectionForEditing() else { return }
        insertDate(.local(), at: insertionSelection)
      }
    }
  }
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
            }, syntaxHighlighting: syntaxHighlighting, fontSize: CGFloat(memoFontSize),
            linkAt: link(at:), onOpenLink: follow
          ).onChange(of: text) { _, value in store.update(path: target.note.path, text: value) }
        } else {
          ProgressView()
        }
      }
      .navigationTitle(displayedTitle ?? target.note.title).navigationBarTitleDisplayMode(.inline)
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
        ToolbarItem(placement: .bottomBar) { dateInsertionButton }
        ToolbarItem(placement: .keyboard) { dateInsertionButton }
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
            Button("キーワードを挿入") { keywordPicker = true }
            Button("リンクを開く") { follow() }
            Button("関連メモ") { related() }
          } label: {
            Label("操作", systemImage: "ellipsis.circle")
          }
        }
      }
      .task {
        guard !ready else { return }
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
      .onChange(of: store.todayTarget?.id, initial: true) { _, _ in
        guard destination == nil, let requested = store.todayTarget else { return }
        store.todayTarget = nil
        keywordPicker = false
        pickedNote = nil
        linkPicker = false
        showLatest = false
        if requested.note.path != target.note.path { navigate(to: requested.note) }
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
      .sheet(isPresented: $showingDateInsertion, onDismiss: finishDateInsertion) {
        DateInsertionSheet(
          today: dateInsertionToday,
          insert: {
            dateInsertionRequest?.choose($0)
            showingDateInsertion = false
          },
          cancel: {
            dateInsertionRequest?.cancel()
            showingDateInsertion = false
          })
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
      .sheet(
        isPresented: $linkPicker,
        onDismiss: {
          if let note = pickedNote {
            pickedNote = nil
            navigate(to: note)
          }
        }
      ) {
        NavigationStack {
          List(linkResults) { n in
            Button {
              pickedNote = n
              linkPicker = false
            } label: {
              VStack(alignment: .leading) {
                Text(n.title)
                Text("\(n.path):\(n.startLine + 1)").font(.caption).foregroundStyle(.secondary)
              }
            }
          }.navigationTitle("リンク先").toolbar { Button("閉じる") { linkPicker = false } }
        }
      }
      .sheet(item: $destination, onDismiss: resume) {
        EditorView(target: $0).environmentObject(store)
      }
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
  func insertDate(_ date: CivilDate, at range: NSRange) {
    guard commands.replace(range, with: "[\(date)]") else { return }
    selection = commands.view?.selectedRange
      ?? NSRange(location: range.location + date.description.utf16.count + 2, length: 0)
  }
  func finishDateInsertion() {
    if let request = dateInsertionRequest, let date = request.date {
      dateInsertionRequest = nil
      insertDate(date, at: request.selection)
    } else {
      dateInsertionRequest = nil
      commands.view?.becomeFirstResponder()
    }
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
  func linkedNote(at offset: Int) -> Note? {
    let line = (text as NSString).substring(to: min(max(0, offset), text.utf16.count)).utf16
      .filter { $0 == 10 }.count
    let linked = Howm.linkNotes(
      store.notes.filter { $0.path != target.note.path }
        + Howm.parse(path: target.note.path, text: text, modified: Date()))
    return linked.first { $0.path == target.note.path && $0.startLine <= line && line < $0.endLine }
  }
  func link(at offset: Int) -> TappableLink? {
    guard let note = linkedNote(at: offset) else { return nil }
    return Howm.tappableLinks(in: note).first { NSLocationInRange(offset, $0.range) }
  }
  func follow() {
    guard let link = link(at: selection.location) else {
      message = "カーソル位置にリンクがありません。"
      return
    }
    follow(link)
  }
  func follow(_ link: TappableLink) {
    guard let note = linkedNote(at: link.range.location) else { return }
    store.update(path: target.note.path, text: text)
    NoteLinkActions.open(
      store.resolve(link, from: note),
      openURL: { url, completion in openURL(url, completion: completion) },
      openNote: navigate(to:),
      choose: { notes in
        linkResults = notes
        linkPicker = true
      }, report: { message = $0 })
  }
  func navigate(to note: Note) {
    if note.path == target.note.path {
      displayedTitle = note.title
      selection = NSRange(location: Howm.offset(line: note.startLine, in: text), length: 0)
      commands.reveal(selection)
    } else {
      commands.view?.resignFirstResponder()
      destination = EditTarget(note: note, line: note.startLine)
    }
  }
  func resume() {
    guard let snapshot = store.editorSnapshot(path: target.note.path) else { return }
    baseline = snapshot.baseline
    commands.adopt(snapshot.text)
    text = snapshot.text
    selection = commands.view?.selectedRange ?? selection
    savedStatus = store.cloudStatus(path: target.note.path)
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
