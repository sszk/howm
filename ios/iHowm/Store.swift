import Foundation
import SwiftUI

#if canImport(HowmCore)
  import HowmCore
#endif

typealias DiskDocument = FileSnapshot
struct EditTarget: Identifiable {
  let note: Note
  var line: Int
  var range: NSRange?
  var completing: Reminder? = nil
  var id: String { note.id }
}
struct SearchHistory: Codable, Hashable {
  let query: String
  var regex: Bool = false
}
struct SavedDraft: Codable {
  let text: String
  let baseline: DiskDocument
}
enum NoteLinkResolution {
  case web(URL)
  case note(Note)
  case choices([Note])
  case missing(String)
}

@MainActor final class Store: ObservableObject {
  static let shared = Store()
  @Published var todayTarget: EditTarget?
  @Published private(set) var openingToday = false
  private var todayTask: Task<Void, Error>?
  private var scanIssues: [ScanIssue] = []
  @Published var notes: [Note] = []
  @Published var root: URL?
  @Published var status = "保存先フォルダを選択してください"
  @Published var error: String?
  @Published var loading = false
  @Published var drafts: [String: String] = [:]
  @Published var history: [SearchHistory] = []
  var filenamePattern: String {
    get {
      UserDefaults.standard.string(forKey: "filenamePattern")
        ?? "{YYYY}/{MM}/{YYYY}-{MM}-{DD}-{HH}{mm}{ss}.md"
    }
    set { UserDefaults.standard.set(newValue, forKey: "filenamePattern") }
  }
  var template: String {
    get {
      UserDefaults.standard.string(forKey: "template") ?? "# {title}\n\n[{date} {time}]\n\n{body}\n"
    }
    set { UserDefaults.standard.set(newValue, forKey: "template") }
  }
  var maximumKB: Int { max(1, UserDefaults.standard.object(forKey: "maximumKB") as? Int ?? 1024) }
  private var disk: [String: DiskDocument] = [:]
  private var draftBases: [String: DiskDocument] = [:]
  private var access = false
  private var presenter: FolderPresenter?
  private var refreshTask: Task<Void, Never>?
  private var scanTask: Task<Void, Never>?
  private var rescan = false
  private var folderGeneration = 0
  private var versions: [String: Int] = [:]
  init() {
    if let data = UserDefaults.standard.data(forKey: "history"),
      let h = try? JSONDecoder().decode([SearchHistory].self, from: data)
    {
      history = h
    }
    if let data = UserDefaults.standard.data(forKey: "folderBookmark") {
      do {
        var stale = false
        let url = try URL(
          resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
        try select(url)
      } catch { self.error = "保存先へのアクセスを復元できません。フォルダを選び直してください。\(error.localizedDescription)" }
    }
  }
  func select(_ url: URL) throws {
    if !drafts.isEmpty {
      throw NSError(
        domain: "howm", code: 1, userInfo: [NSLocalizedDescriptionKey: "保存先の変更前に編集中のファイルを保存してください。"]
      )
    }
    let started = url.startAccessingSecurityScopedResource()
    do {
      let bookmark = try url.bookmarkData(
        options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
      if let presenter { NSFileCoordinator.removeFilePresenter(presenter) }
      if access, let root { root.stopAccessingSecurityScopedResource() }
      folderGeneration += 1
      root = url
      access = started
      disk = [:]
      notes = []
      draftBases = [:]
      versions = [:]
      if let data = UserDefaults.standard.data(forKey: "drafts:" + url.path),
        let saved = try? JSONDecoder().decode([String: SavedDraft].self, from: data)
      {
        drafts = saved.mapValues(\.text)
        draftBases = saved.mapValues(\.baseline)
        disk = draftBases
      }
      UserDefaults.standard.set(bookmark, forKey: "folderBookmark")
      let p = FolderPresenter(url: url) { [weak self] in
        Task { @MainActor in self?.scheduleRefresh() }
      }
      presenter = p
      NSFileCoordinator.addFilePresenter(p)
      refresh()
    } catch {
      if started { url.stopAccessingSecurityScopedResource() }
      throw error
    }
  }
  func scheduleRefresh() {
    refreshTask?.cancel()
    refreshTask = Task {
      try? await Task.sleep(for: .milliseconds(200))
      if !Task.isCancelled { refresh() }
    }
  }
  func coordinatedRead(_ url: URL) throws -> DiskDocument {
    var failure: NSError?
    var result: Result<DiskDocument, Error>?
    NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &failure) {
      coordinated in result = Result { try DiskDocument.read(coordinated) }
    }
    if let failure { throw failure }
    guard let result else { throw CocoaError(.fileReadUnknown) }
    return try result.get()
  }
  func refresh() {
    guard let root else { return }
    if scanTask != nil {
      rescan = true
      return
    }
    loading = true
    let generation = folderGeneration
    let maximum = maximumKB
    let startedVersions = versions
    scanTask = Task {
      let result = await Task.detached(priority: .userInitiated) {
        Self.scan(root, maximumKB: maximum)
      }.value
      scanTask = nil
      if generation == folderGeneration {
        scanIssues = result.issues
        let changed = disk.filter {
          versions[$0.key, default: 0] != startedVersions[$0.key, default: 0]
        }
        let failures = result.issues.filter { !$0.oversized }
        if !failures.contains(where: { $0.path == nil }) {
          let unreadable = Set(failures.compactMap(\.path))
          disk = disk.filter { unreadable.contains($0.key) }
        }
        disk.merge(result.files) { _, new in new }
        disk.merge(changed) { _, new in new }
        rebuild()
        status =
          "\(notes.count)メモ · サイズ超過\(result.oversized)件"
          + (failures.isEmpty ? "" : "\n" + failures.map(\.message).joined(separator: "\n"))
      }
      loading = false
      if rescan || generation != folderGeneration {
        rescan = false
        refresh()
      }
    }
  }
  func openToday() async throws {
    if let todayTask { return try await todayTask.value }
    guard root != nil else {
      throw NSError(domain: "howm", code: 3, userInfo: [NSLocalizedDescriptionKey: status])
    }
    let generation = folderGeneration
    openingToday = true
    let task = Task {
      defer {
        todayTask = nil
        openingToday = false
      }
      if scanTask == nil { refresh() }
      while let scanTask { await scanTask.value }
      guard generation == folderGeneration else { throw CancellationError() }
      let now = Date()
      let day = CivilDate.local(now)
      if let issue = scanIssues.first(where: { $0.blocksSelection(on: day) }) {
        throw NSError(domain: "howm", code: 4, userInfo: [NSLocalizedDescriptionKey: issue.message])
      }
      let note: Note
      if let path = Howm.latestPath(on: day, in: disk) {
        guard let first = notes.first(where: { $0.path == path }) else {
          throw CocoaError(.fileReadUnknown)
        }
        note = first
      } else {
        note = try create(title: "", body: "", now: now)
      }
      todayTarget = EditTarget(note: note, line: note.startLine)
    }
    todayTask = task
    try await task.value
  }

  nonisolated static func scan(_ root: URL, maximumKB: Int) -> ScanResult {
    var output = ScanResult()
    func requestDownload(_ item: URL, path: String) {
      let reason: String
      do {
        try FileManager.default.startDownloadingUbiquitousItem(at: item)
        reason = "ダウンロード待ち"
      } catch { reason = error.localizedDescription }
      output.issues.append(ScanIssue(path: path, message: "\(path): \(reason)"))
    }
    func walk(_ directory: URL) {
      do {
        let children = try FileManager.default.contentsOfDirectory(
          at: directory,
          includingPropertiesForKeys: [
            .isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .isHiddenKey, .fileSizeKey,
            .ubiquitousItemDownloadingStatusKey,
          ], options: [])
        for url in children {
          let name = url.lastPathComponent
          if name.hasPrefix(".") {
            // Some iCloud providers enumerate a hidden .<filename>.icloud placeholder.
            if name.lowercased().hasSuffix(".md.icloud") {
              let logicalName = String(name.dropFirst().dropLast(".icloud".count))
              let item = directory.appendingPathComponent(logicalName)
              requestDownload(item, path: String(item.path.dropFirst(root.path.count + 1)))
            }
            continue
          }
          if name == "node_modules" { continue }
          var filePath: String?
          do {
            let v = try url.resourceValues(forKeys: [
              .isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .isHiddenKey, .fileSizeKey,
              .ubiquitousItemDownloadingStatusKey,
            ])
            if v.isHidden == true || v.isSymbolicLink == true { continue }
            if v.isDirectory == true {
              walk(url)
              continue
            }
            guard url.pathExtension.lowercased() == "md" else { continue }
            let path = String(url.path.dropFirst(root.path.count + 1))
            filePath = path
            if (v.fileSize ?? 0) > maximumKB * 1024 {
              output.issues.append(ScanIssue(path: path, message: "\(path): サイズ超過", oversized: true))
              continue
            }
            if let state = v.ubiquitousItemDownloadingStatus, state == .notDownloaded {
              requestDownload(url, path: path)
              continue
            }
            guard v.isRegularFile == true else { continue }
            var error: NSError?
            var result: Result<DiskDocument, Error>?
            NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &error) {
              coordinated in result = Result { try DiskDocument.read(coordinated) }
            }
            if let error { throw error }
            guard let result else { throw CocoaError(.fileReadUnknown) }
            output.files[path] = try result.get()
          } catch {
            output.issues.append(ScanIssue(path: filePath, message: "\(name): \(error.localizedDescription)"))
          }
        }
      } catch { output.issues.append(ScanIssue(path: nil, message: error.localizedDescription)) }
    }
    walk(root)
    return output
  }
  func rebuild() {
    var all: [Note] = []
    let sources = disk.merging(draftBases) { current, _ in current }
    for (path, doc) in sources {
      all += Howm.parse(
        path: path, text: drafts[path] ?? doc.text,
        modified: drafts[path] == nil ? doc.modified : Date())
    }
    notes = Howm.linkNotes(Howm.sorted(all))
  }
  func persistDrafts() {
    guard let root else { return }
    var saved: [String: SavedDraft] = [:]
    for (path, text) in drafts {
      if let baseline = draftBases[path] {
        saved[path] = SavedDraft(text: text, baseline: baseline)
      }
    }
    UserDefaults.standard.set(try? JSONEncoder().encode(saved), forKey: "drafts:" + root.path)
  }
  func update(path: String, text: String) {
    let base = draftBases[path] ?? disk[path]
    if let base, Howm.literalEqual(text, base.text) {
      drafts.removeValue(forKey: path)
      draftBases.removeValue(forKey: path)
    } else {
      if draftBases[path] == nil { draftBases[path] = disk[path] }
      drafts[path] = text
    }
    persistDrafts()
    rebuild()
  }
  func discard(path: String) {
    drafts.removeValue(forKey: path)
    draftBases.removeValue(forKey: path)
    persistDrafts()
    refresh()
  }
  func url(_ path: String) throws -> URL {
    guard let root else { throw CocoaError(.fileNoSuchFile) }
    let url = root.appendingPathComponent(path).standardizedFileURL
    guard url.resolvingSymlinksInPath().path.hasPrefix(root.resolvingSymlinksInPath().path + "/"),
      url.pathExtension.lowercased() == "md"
    else { throw CocoaError(.fileReadNoPermission) }
    return url
  }
  func open(_ note: Note) throws -> DiskDocument {
    let latest = try coordinatedRead(url(note.path))
    let current = drafts[note.path] ?? latest.text
    guard Howm.literalEqual(current, note.source) else {
      refresh()
      throw NSError(
        domain: "howm", code: 2, userInfo: [NSLocalizedDescriptionKey: "メモが更新されました。一覧から選び直してください。"])
    }
    return draftBases[note.path] ?? disk[note.path] ?? latest
  }
  func save(path: String, text: String, baseline: DiskDocument) throws -> DiskDocument {
    let target = try url(path)
    var failure: NSError?
    var operationError: Error?
    NSFileCoordinator().coordinate(writingItemAt: target, options: .forReplacing, error: &failure) {
      coordinated in
      do {
        try baseline.save(text, to: coordinated)
      } catch { operationError = error }
    }
    if let failure { throw failure }
    if let operationError { throw operationError }
    let saved = try coordinatedRead(target)
    versions[path, default: 0] += 1
    disk[path] = saved
    drafts.removeValue(forKey: path)
    draftBases.removeValue(forKey: path)
    persistDrafts()
    rebuild()
    return saved
  }
  func create(title: String, body: String, now: Date = Date()) throws -> Note {
    guard let root else { throw CocoaError(.fileNoSuchFile) }
    let name = try Howm.filename(pattern: filenamePattern, now: now)
    let content = Howm.template(template, title: title, body: body, now: now)
    let original = root.appendingPathComponent(name)
    try FileManager.default.createDirectory(
      at: original.deletingLastPathComponent(), withIntermediateDirectories: true)
    for counter in 0..<10000 {
      let actual =
        counter == 0
        ? original
        : original.deletingLastPathComponent().appendingPathComponent(
          original.deletingPathExtension().lastPathComponent + "-\(counter).md")
      do {
        try Data(content.utf8).write(to: actual, options: .withoutOverwriting)
        let path = String(actual.path.dropFirst(root.path.count + 1))
        versions[path, default: 0] += 1
        disk[path] = try coordinatedRead(actual)
        rebuild()
        return notes.first { $0.path == path }!
      } catch let e as CocoaError where e.code == .fileWriteFileExists { continue }
    }
    throw CocoaError(.fileWriteFileExists)
  }
  func record(_ query: String, regex: Bool = false) {
    guard !query.isEmpty else { return }
    history.removeAll { $0.query == query && $0.regex == regex }
    history.insert(SearchHistory(query: query, regex: regex), at: 0)
    history = Array(history.prefix(50))
    UserDefaults.standard.set(try? JSONEncoder().encode(history), forKey: "history")
  }
  func cloudStatus(path: String) -> String {
    do {
      let values = try url(path).resourceValues(forKeys: [
        .isUbiquitousItemKey, .ubiquitousItemIsUploadedKey, .ubiquitousItemIsUploadingKey,
        .ubiquitousItemUploadingErrorKey, .ubiquitousItemHasUnresolvedConflictsKey,
      ])
      if values.ubiquitousItemHasUnresolvedConflicts == true { return "iCloudに競合あり" }
      if values.ubiquitousItemUploadingError != nil { return "端末に保存済み・iCloud反映に失敗" }
      if values.isUbiquitousItem != true { return "端末に保存済み" }
      if values.ubiquitousItemIsUploading == true { return "端末に保存済み・iCloud反映中" }
      return values.ubiquitousItemIsUploaded == true ? "iCloudに反映済み" : "端末に保存済み・iCloud反映待ち"
    } catch { return "ファイル状態を取得できません" }
  }
  func follow(_ target: String, from note: Note) -> Note? {
    guard let root else { return nil }
    let pathLike =
      target.hasPrefix(".") || target.hasPrefix("/") || target.hasPrefix("~/")
      || target.range(of: #"\.[A-Za-z0-9]{1,8}$"#, options: .regularExpression) != nil
    if pathLike {
      let base = root.appendingPathComponent(note.path).deletingLastPathComponent()
      let destination =
        (target.hasPrefix("/") ? URL(fileURLWithPath: target) : base.appendingPathComponent(target))
        .standardizedFileURL.resolvingSymlinksInPath()
      let canonicalRoot = root.standardizedFileURL.resolvingSymlinksInPath()
      if destination.path.hasPrefix(canonicalRoot.path + "/") {
        let path = String(destination.path.dropFirst(canonicalRoot.path.count + 1))
        if let n = notes.filter({ $0.path == path }).min(by: { $0.startLine < $1.startLine }) {
          return n
        }
      }
    }
    return nil
  }

  func resolve(_ link: TappableLink, from note: Note) -> NoteLinkResolution {
    switch link.destination {
    case .web(let url): return .web(url)
    case .note(let target):
      if let found = follow(target, from: note) { return .note(found) }
      let results = Howm.search(notes, query: target)
      if results.count == 1 { return .note(results[0]) }
      return results.isEmpty ? .missing(target) : .choices(results)
    }
  }

  /// Resume an editor after a descendant may have edited/saved the same file.
  /// Keep the draft's original baseline so external changes still cause conflicts.
  func editorSnapshot(path: String) -> SavedDraft? {
    guard let baseline = draftBases[path] ?? disk[path] else { return nil }
    return SavedDraft(text: drafts[path] ?? baseline.text, baseline: baseline)
  }
}

final class FolderPresenter: NSObject, NSFilePresenter, @unchecked Sendable {
  let presentedItemURL: URL?
  let presentedItemOperationQueue: OperationQueue = {
    let q = OperationQueue()
    q.maxConcurrentOperationCount = 1
    return q
  }()
  let changed: @Sendable () -> Void
  init(url: URL, changed: @escaping @Sendable () -> Void) {
    presentedItemURL = url
    self.changed = changed
  }
  func presentedItemDidChange() { changed() }
  func presentedSubitemDidChange(at url: URL) { changed() }
  func presentedSubitemDidAppear(at url: URL) { changed() }
  func presentedSubitem(at oldURL: URL, didMoveTo newURL: URL) { changed() }
  func accommodatePresentedSubitemDeletion(
    at url: URL, completionHandler: @escaping (Error?) -> Void
  ) {
    changed()
    completionHandler(nil)
  }
}

struct ScanIssue: Sendable {
  let path: String?
  let message: String
  var oversized = false

  func blocksSelection(on day: CivilDate) -> Bool {
    guard let path else { return true } // An unreadable directory may contain any date.
    return Howm.filenameDate(path) == day
  }
}

struct ScanResult: Sendable {
  var files: [String: DiskDocument] = [:]
  var issues: [ScanIssue] = []
  var oversized: Int { issues.filter(\.oversized).count }
}
