import AppIntents
import Combine
import SwiftUI
import UniformTypeIdentifiers

#if canImport(HowmCore)
  import HowmCore
#endif

@main struct iHowmApp: App {
  @StateObject private var store = Store.shared
  var body: some Scene { WindowGroup { ContentView().environmentObject(store) } }
}
struct OpenTodayNoteIntent: AppIntent {
  static let title: LocalizedStringResource = "今日のメモを開く"
  static var supportedModes: IntentModes { .foreground }

  @MainActor func perform() async throws -> some IntentResult {
    try await Store.shared.openToday()
    return .result()
  }
}

struct ContentView: View {
  @EnvironmentObject var store: Store
  @Environment(\.scenePhase) var phase
  @State private var folderPicker = false
  @State private var creating = false
  @State private var capture = false
  @State private var title = ""
  @State private var bodyText = ""
  @State private var target: EditTarget?
  @State private var editorOverCreationForm: EditTarget?
  @State private var showingHistory = false
  @State private var reading = false
  var body: some View {
    TabView {
      NotesView(open: open, showingHistory: $showingHistory, reading: $reading).safeAreaInset(edge: .bottom) { actions }.tabItem {
        Label("メモ", systemImage: "note.text")
      }
      TodosView(
        open: open,
        complete: { n, r in
          target = EditTarget(note: n, line: r.line, range: r.range, completing: r)
        }
      ).safeAreaInset(edge: .bottom) { actions }.tabItem {
        Label("Todo・予定", systemImage: "checklist")
      }
      CalendarView(open: open).safeAreaInset(edge: .bottom) { actions }.tabItem {
        Label("カレンダー", systemImage: "calendar")
      }
      SettingsView(folderPicker: $folderPicker).safeAreaInset(edge: .bottom) { actions }.tabItem {
        Label("設定", systemImage: "gearshape")
      }
    }
    .fileImporter(isPresented: $folderPicker, allowedContentTypes: [.folder]) { result in
      do { try store.select(result.get()) } catch { store.error = error.localizedDescription }
    }
    .sheet(isPresented: $creating) {
      NavigationStack {
        Form {
          if !capture { TextField("タイトル（空でも可）", text: $title) }
          TextEditor(text: $bodyText).frame(minHeight: 180)
        }.navigationTitle(capture ? "速記" : "新しいメモ").toolbar {
          ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { creating = false } }
          ToolbarItem(placement: .confirmationAction) {
            Button("作成") {
              do {
                let n = try store.create(title: capture ? "" : title, body: bodyText)
                creating = false
                target = EditTarget(note: n, line: n.startLine)
              } catch { store.error = error.localizedDescription }
            }.disabled(capture && bodyText.isEmpty)
          }
        }
      }
      .sheet(item: $editorOverCreationForm) { EditorView(target: $0).environmentObject(store) }
    }
    .sheet(item: $target) { EditorView(target: $0).environmentObject(store) }
    .alert(
      "howm",
      isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })
    ) {
      Button("OK") { store.error = nil }
    } message: {
      Text(store.error ?? "")
    }
    .onChange(of: store.todayTarget?.id, initial: true) { _, _ in
      guard target == nil, editorOverCreationForm == nil, let requested = store.todayTarget else { return }
      if creating {
        editorOverCreationForm = requested
      } else {
        folderPicker = false
        showingHistory = false
        reading = false
        target = requested
      }
      store.todayTarget = nil
    }
    .onChange(of: phase) { _, value in if value == .active { store.refresh() } }
  }
  @ViewBuilder var actions: some View {
    if store.root == nil {
      Button("保存先フォルダを選択") { folderPicker = true }.buttonStyle(.borderedProminent).padding()
    } else {
      HStack {
        Button {
          title = ""
          bodyText = ""
          capture = false
          creating = true
        } label: {
          Label("新規", systemImage: "square.and.pencil")
        }
        Button {
          Task {
            do { try await store.openToday() }
            catch { store.error = error.localizedDescription }
          }
        } label: {
          Label("今日のメモを開く", systemImage: "calendar.badge.clock")
            .labelStyle(.iconOnly)
        }
        .disabled(store.openingToday)
        Spacer()
        Button {
          title = ""
          bodyText = ""
          capture = true
          creating = true
        } label: {
          Label("速記", systemImage: "bolt")
        }
        Spacer()
        Button {
          store.refresh()
        } label: {
          Image(systemName: "arrow.clockwise")
        }
      }.padding(.horizontal).padding(.vertical, 8).background(.bar)
    }
  }

  func open(_ note: Note, _ line: Int, _ range: NSRange?) {
    target = EditTarget(note: note, line: line, range: range)
  }
}
typealias OpenNote = (Note, Int, NSRange?) -> Void
struct NotesView: View {
  @EnvironmentObject var store: Store
  let open: OpenNote
  @State private var query = ""
  @State private var effectiveQuery = ""
  @State private var lineMode = false
  @State private var regexMode = false
  @State private var regexResults: [Note] = []
  @State private var searching = false
  @State private var searchTask: Task<Void, Never>?
  @State private var limit = 200
  @Binding var showingHistory: Bool
  @Binding var reading: Bool
  @State private var resultSnapshot: [Note] = []
  var results: [Note] { regexMode ? regexResults : Howm.search(store.notes, query: effectiveQuery) }
  var hits: [LineHit] { Howm.lineSearch(store.notes, query: effectiveQuery) }
  var body: some View {
    NavigationStack {
      List {
        if store.loading || searching { ProgressView("読み込み中") }
        if regexMode { Text("正規表現はICU構文です。入力後に検索キーで実行します。").font(.caption) }
        if lineMode && !query.isEmpty {
          Text("\(hits.count)行・\(Set(hits.map { $0.note.id }).count)メモ").font(.caption)
          ForEach(Array(hits.prefix(limit))) { hit in
            Button {
              open(hit.note, hit.line, hit.ranges.first)
            } label: {
              VStack(alignment: .leading, spacing: 4) {
                Text(hit.note.title).font(.headline)
                Text("\(hit.line+1): \(Text(highlight(hit)))")
              }
              .foregroundStyle(Color.primary)
            }
          }
          if hits.count > limit { Button("さらに表示") { limit += 200 } }
        } else {
          ForEach(results) { n in
            Button {
              open(n, n.startLine, nil)
            } label: {
              NoteRow(note: n)
            }.disabled(!regexMode && query != effectiveQuery)
          }
        }
        if store.notes.isEmpty {
          Text(store.root == nil ? "設定で保存先を選択してください" : "メモがありません")
        } else if !query.isEmpty && (lineMode ? hits.isEmpty : results.isEmpty) {
          Text("一致するメモがありません")
        }
      }
      .navigationTitle("メモ")
      .searchable(text: $query, prompt: "原文を検索")
      .onSubmit(of: .search) { runSearch() }
      .onChange(of: query) { _, _ in
        limit = 200
        searchTask?.cancel()
        searching = false
        regexResults = []
        if query.isEmpty { effectiveQuery = "" }
      }
      .task(id: query) {
        guard !regexMode else { return }
        try? await Task.sleep(for: .milliseconds(200))
        if !Task.isCancelled { effectiveQuery = query }
      }
      .refreshable { store.refresh() }
      .toolbar {
        ToolbarItem(placement: .primaryAction) {
          Menu {
            Toggle("行検索", isOn: $lineMode).disabled(regexMode)
            Toggle("正規表現（ICU）", isOn: $regexMode).onChange(of: regexMode) { _, _ in
              lineMode = false
              runSearch()
            }
            Button("検索履歴") { showingHistory = true }
            Button("連結して読む") {
              resultSnapshot = results
              reading = true
            }
            Button("最近50件") {
              resultSnapshot = Array(store.notes.prefix(50))
              reading = true
            }
            Button("ランダム") { if let n = store.notes.randomElement() { open(n, n.startLine, nil) } }
          } label: {
            Image(systemName: "ellipsis.circle")
          }
        }
      }
      .sheet(isPresented: $showingHistory) {
        NavigationStack {
          List(store.history, id: \.self) { h in
            Button((h.regex ? "正規表現: " : "") + h.query) {
              query = h.query
              regexMode = h.regex
              showingHistory = false
              runSearch()
            }
            .foregroundStyle(Color.primary)
          }.navigationTitle("検索履歴").toolbar { Button("閉じる") { showingHistory = false } }
        }
      }
      .sheet(isPresented: $reading) {
        NavigationStack {
          List {
            ForEach(resultSnapshot) { n in
              Section {
                Text(n.text).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                Button("元のメモを開く") {
                  reading = false
                  open(n, n.startLine, nil)
                }
              } header: {
                Text(n.title)
              }
            }
          }.navigationTitle("連結して読む").toolbar { Button("閉じる") { reading = false } }
        }
      }
    }
  }
  func highlight(_ hit: LineHit) -> AttributedString {
    let excerpt = Howm.excerpt(hit)
    var result = AttributedString(excerpt.text)
    result.font = .system(.caption, design: .monospaced)
    for nsRange in excerpt.ranges {
      if let range = Range(nsRange, in: excerpt.text),
        let lo = AttributedString.Index(range.lowerBound, within: result),
        let hi = AttributedString.Index(range.upperBound, within: result)
      {
        result[lo..<hi].font = .system(.caption, design: .monospaced).bold()
      }
    }
    return result
  }
  func runSearch() {
    effectiveQuery = query
    store.record(query, regex: regexMode)
    guard regexMode else { return }
    searchTask?.cancel()
    searching = true
    let snapshot = store.notes
    let input = query
    searchTask = Task {
      let result = await Task.detached { Result { try Howm.regexSearch(snapshot, query: input) } }
        .value
      guard !Task.isCancelled, query == input else { return }
      searching = false
      switch result {
      case .success(let notes): regexResults = notes
      case .failure(let error): store.error = error.localizedDescription
      }
    }
  }

}
struct NoteRow: View {
  let note: Note
  var title: String? = nil
  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(title ?? note.title).font(.headline).foregroundStyle(Color.primary)
      Text("\(note.date.description) · \(note.dateSource)").font(.caption).foregroundStyle(
        Color.secondary)
      Text("\(note.path):\(note.startLine+1)").font(.caption2).foregroundStyle(Color.secondary)
    }.frame(maxWidth: .infinity, alignment: .leading)
  }
}
struct TodosView: View {
  @EnvironmentObject var store: Store
  let open: OpenNote
  let complete: (Note, Reminder) -> Void
  @State private var today = CivilDate.local()
  let timer = Timer.publish(every: 60, on: .main, in: .common).autoconnect()
  var reminders: [Reminder] { store.notes.flatMap(\.reminders).filter { $0.kind != "." } }
  var todos: [Reminder] {
    let eligible: [Reminder] = reminders.filter {
      $0.kind != "@" && $0.priority(today: today).isFinite
    }
    let indexed = Array(eligible.enumerated())
    let sorted = indexed.sorted { lhs, rhs in
      let leftPriority = lhs.element.priority(today: today)
      let rightPriority = rhs.element.priority(today: today)
      if leftPriority == rightPriority {
        return lhs.offset < rhs.offset
      }
      return leftPriority > rightPriority
    }
    return sorted.map { $0.element }
  }
  var schedule: [Reminder] {
    let eligible: [Reminder] = reminders.filter {
      ($0.kind == "@" || $0.kind == "!") && $0.date >= today
    }
    let indexed = Array(eligible.enumerated())
    let sorted = indexed.sorted { lhs, rhs in
      if lhs.element.date == rhs.element.date {
        return lhs.offset < rhs.offset
      }
      return lhs.element.date < rhs.element.date
    }
    return sorted.map { $0.element }
  }
  var hidden: [Reminder] {
    let ids = Set((todos + schedule).map(\.id))
    return reminders.filter { !ids.contains($0.id) }
  }
  var body: some View {
    NavigationStack {
      List {
        if !todos.isEmpty { Section("Todo（優先度順）") { rows(todos) } }
        if !schedule.isEmpty { Section("これからの予定・締切") { rows(schedule) } }
        if !hidden.isEmpty { DisclosureGroup("開始前のTodo・過去の予定") { rows(hidden) } }
        if reminders.isEmpty { Text(store.notes.isEmpty ? "メモがありません" : "未完了リマインダはありません") }
      }.navigationTitle("Todo・予定（\(reminders.count)）").refreshable {
        store.refresh()
        today = .local()
      }.onReceive(timer) { _ in today = .local() }
    }
  }
  @ViewBuilder func rows(_ items: [Reminder]) -> some View {
    ForEach(items) { r in
      if let n = store.notes.first(where: { $0.id == r.noteID }) {
        Button {
          open(n, r.line, r.range)
        } label: {
          VStack(alignment: .leading) {
            Text(r.body.isEmpty ? "本文なし" : r.body).foregroundStyle(Color.primary)
            Text("\(r.date.description)\(r.kind) · \(n.title)").font(.caption).foregroundStyle(
              Color.secondary)
          }
        }
        .swipeActions(edge: .trailing) {
          Button("完了", systemImage: "checkmark") { complete(n, r) }.tint(.accentColor)
        }
      }
    }
  }

}
struct CalendarView: View {
  @EnvironmentObject var store: Store
  let open: OpenNote
  @AppStorage("mondayFirst") private var monday = false
  @State private var month = Calendar(identifier: .gregorian).dateInterval(of: .month, for: Date())!
    .start
  @State private var selected = CivilDate.local()
  var calendar: Calendar {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(secondsFromGMT: 0)!
    return c
  }
  var firstDate: Date {
    let components = Calendar(identifier: .gregorian).dateComponents([.year, .month], from: month)
    return calendar.date(from: components)!
  }
  var days: Int { calendar.range(of: .day, in: .month, for: firstDate)!.count }
  var padding: Int {
    let w = calendar.component(.weekday, from: firstDate) - 1
    return (w + (monday ? 6 : 0)) % 7
  }
  private var weekdaySymbols: [String] {
    if monday {
      return ["月", "火", "水", "木", "金", "土", "日"]
    }
    return ["日", "月", "火", "水", "木", "金", "土"]
  }
  var monthTitle: String {
    let c = calendar.dateComponents([.year, .month], from: firstDate)
    return "\(c.year!)年\(c.month!)月"
  }
  func date(_ day: Int) -> CivilDate {
    let c = calendar.dateComponents([.year, .month], from: firstDate)
    return CivilDate(String(format: "%04d-%02d-%02d", c.year!, c.month!, day))!
  }
  func notes(_ date: CivilDate) -> [Note] {
    store.notes.filter {
      $0.date == date || $0.reminders.contains { $0.kind != "." && $0.date == date }
    }
  }
  func marked(_ date: CivilDate) -> Bool {
    store.notes.contains { $0.reminders.contains { $0.kind != "." && $0.date == date } }
  }
  var body: some View {
    NavigationStack {
      VStack(spacing: 16) {
        HStack {
          Button {
            move(-1)
          } label: {
            Image(systemName: "chevron.left")
          }
          Spacer()
          Text(monthTitle).font(.headline)
          Spacer()
          Button {
            move(1)
          } label: {
            Image(systemName: "chevron.right")
          }
        }.padding(.horizontal)
        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 7), spacing: 8) {
          ForEach(weekdaySymbols, id: \.self) { weekday in
            Text(weekday).font(.caption).foregroundStyle(Color.secondary)
          }
          ForEach(0..<((padding + days + 6) / 7 * 7), id: \.self) { index in
            let day = index - padding + 1
            if day >= 1 && day <= days {
              let d = date(day)
              CalendarDayCell(
                  day: day,
                  date: d,
                  noteCount: notes(d).count,
                  isMarked: marked(d),
                  isSelected: selected == d,
                  isToday: d == .local(),
                  select: { selected = d }
              )
            } else {
              Color.clear.frame(height: 44)
            }
          }
        }.padding(.horizontal)
        VStack(spacing: 6) {
          Text("\(selected.description) · \(notes(selected).count)メモ")
            .font(.headline)
          Divider().padding(.horizontal)
          ScrollView {
            LazyVStack(spacing: 16) {
              if notes(selected).isEmpty {
                Text("この日のメモはありません").foregroundStyle(Color.secondary)
              }
              ForEach(notes(selected)) { n in
                Button {
                  open(n, n.startLine, nil)
                } label: {
                  NoteRow(note: n, title: n.calendarText(on: selected))
                    .padding().background(Color.secondary.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }.padding(.horizontal)
              }
            }
            .frame(maxWidth: .infinity)
            .padding(.bottom)
          }.refreshable { store.refresh() }
        }.padding(.top, -8)
      }.padding(.top).navigationTitle("カレンダー")
        .navigationBarTitleDisplayMode(.inline).toolbar {
          Button("今日") {
            month = Date()
            selected = .local()
          }
        }
    }
  }
  func move(_ amount: Int) {
    guard let next = calendar.date(byAdding: .month, value: amount, to: firstDate),
      (1...9999).contains(calendar.component(.year, from: next))
    else { return }
    month = calendar.date(byAdding: .hour, value: 12, to: next)!
    let c = calendar.dateComponents([.year, .month], from: next)
    selected = CivilDate(String(format: "%04d-%02d-01", c.year!, c.month!))!
  }
}
private struct CalendarDayCell: View {
    let day: Int
    let date: CivilDate
    let noteCount: Int
    let isMarked: Bool
    let isSelected: Bool
    let isToday: Bool
    let select: () -> Void

    private var borderColor: Color {
        if isSelected { return .accentColor }
        return isToday ? .secondary : .clear
    }

    var body: some View {
        Button(action: select) {
            VStack(spacing: 2) {
                Text("\(day)")
                Circle()
                    .frame(width: 4, height: 4)
                    .opacity(noteCount == 0 ? 0 : 1)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(isMarked ? Color.accentColor : Color.clear)
            .foregroundStyle(isMarked ? Color.white : Color.primary)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .stroke(borderColor, lineWidth: 2)
            }
        }
        .accessibilityLabel("\(date.description)、\(noteCount)メモ")
    }
}

struct SettingsView: View {
  @EnvironmentObject var store: Store
  @Binding var folderPicker: Bool
  @AppStorage("filenamePattern") private var pattern =
    "{YYYY}/{MM}/{YYYY}-{MM}-{DD}-{HH}{mm}{ss}.md"
  @AppStorage("template") private var template = "# {title}\n\n[{date} {time}]\n\n{body}\n"
  @AppStorage("maximumKB") private var maximumKB = 1024
  @AppStorage("mondayFirst") private var monday = false
  @AppStorage("memoFontSize") private var memoFontSize = 16.0
  var body: some View {
    NavigationStack {
      Form {
        Section("保存先") {
          Text(store.root?.lastPathComponent ?? "未設定")
          Button("フォルダを選択") { folderPicker = true }
          Text(store.status).font(.caption)
          Button("索引を再構築") { store.refresh() }
        }
        Section("新規メモ") {
          TextField("ファイル名パターン", text: $pattern).textInputAutocapitalization(.never)
            .autocorrectionDisabled()
          TextEditor(text: $template).font(.system(.body, design: .monospaced)).frame(
            minHeight: 140)
        }
        Section("表示・読み込み") {
          VStack(alignment: .leading) {
            Text("メモの文字サイズ: \(Int(memoFontSize)) pt")
            Slider(value: $memoFontSize, in: 12...32, step: 1)
              .accessibilityLabel("メモの文字サイズ")
          }
          Toggle("週の始まりを月曜にする", isOn: $monday)
          Stepper("ファイル上限: \(maximumKB) KiB", value: $maximumKB, in: 1...102400).onChange(
            of: maximumKB
          ) { _, _ in store.refresh() }
        }
        Section("編集と保存") {
          Text("Markdown原文を直接編集します。既存のBOMと改行を保持します。保存は明示操作です。端末への保存後のクラウド反映はファイルプロバイダが行います。")
          Text("未保存のファイル: \(store.drafts.count)")
        }
      }.navigationTitle("設定")
    }
  }
}

#Preview {
    ContentView()
        .environmentObject(Store())
}
