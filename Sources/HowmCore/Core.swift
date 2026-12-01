import Foundation

public struct CivilDate: Hashable, Comparable, Sendable, CustomStringConvertible {
  public let year: Int
  public let month: Int
  public let day: Int
  public init?(_ value: String) {
    guard value.utf16.count == 10,
      value.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil
    else { return nil }
    let parts = value.split(separator: "-").compactMap { Int($0) }
    let y = parts[0]
    let m = parts[1]
    let d = parts[2]
    guard (0...9999).contains(y), (1...12).contains(m) else { return nil }
    let days = [
      31, y % 4 == 0 && (y % 100 != 0 || y % 400 == 0) ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31,
      30, 31,
    ]
    guard (1...days[m - 1]).contains(d) else { return nil }
    year = y
    month = m
    day = d
  }
  public var description: String { String(format: "%04d-%02d-%02d", year, month, day) }
  public var dayNumber: Int {
    let y = year - (month <= 2 ? 1 : 0)
    let era = (y >= 0 ? y : y - 399) / 400
    let yo = y - era * 400
    let mp = month + (month > 2 ? -3 : 9)
    return era * 146097 + yo * 365 + yo / 4 - yo / 100 + (153 * mp + 2) / 5 + day - 1
  }
  public static func < (lhs: Self, rhs: Self) -> Bool { lhs.dayNumber < rhs.dayNumber }
  public static func local(_ date: Date = Date()) -> Self {
    let c = localCalendar.dateComponents([.year, .month, .day], from: date)
    return Self(String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!))!
  }
  public static var localCalendar: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .autoupdatingCurrent
    return calendar
  }

  public func date(in calendar: Calendar = localCalendar) -> Date? {
    calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))
  }
}

public struct Reminder: Identifiable, Sendable {
  public let noteID: String
  public let line: Int
  public let range: NSRange
  public let date: CivilDate
  public let kind: String
  public let days: Double
  public let body: String
  public let token: String
  public var id: String { "\(noteID):\(line):\(range.location)" }
  public func priority(today: CivilDate) -> Double {
    let a = Double(today.dayNumber - date.dayNumber)
    switch kind {
    case "@": return a == 0 ? 1000 : -.infinity
    case "+": return a >= 0 ? 100 * a / days : -.infinity
    case "-": return a >= 0 ? 100 - 100 * a / days : -.infinity
    case "~": return a >= 0 ? 50 + 50 * cos(2 * .pi * a / days) : -.infinity
    case "!": return a >= 0 ? 1000 + a : (a >= -days ? 100 + 100 * (1 + a / days) : -.infinity)
    default: return -.infinity
    }
  }
}
public struct HowmLink: Sendable {
  public let line: Int
  public let range: NSRange
  public let target: String
}
public struct Note: Identifiable, Sendable {
  public let path: String
  public let startLine: Int
  public let endLine: Int
  public let title: String
  public let text: String
  public let source: String
  public let modified: Date
  public let lines: [String]
  public let active: [String]
  public let date: CivilDate
  public let dateSource: String
  public let keywords: [String]
  public let reminders: [Reminder]
  public var links: [HowmLink]
  public var id: String { "\(path):\(startLine)" }
  public func calendarText(on date: CivilDate) -> String {
    let matching = reminders.filter { $0.kind != "." && $0.date == date }
    return matching.isEmpty
      ? title
      : matching.map { $0.body.isEmpty ? "本文なし" : $0.body }.joined(separator: "\n")
  }
}
public struct LineHit: Identifiable {
  public let note: Note
  public let line: Int
  public let text: String
  public let ranges: [NSRange]
  public var id: String { "\(note.id):\(line)" }
}

public enum Howm {
  public static func dateInput(
    _ input: String, today: Date = Date(), calendar suppliedCalendar: Calendar = CivilDate.localCalendar
  ) -> CivilDate? {
    var calendar = suppliedCalendar
    calendar.locale = Locale(identifier: "en_US_POSIX")
    let value = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let start = calendar.startOfDay(for: today)

    func civil(_ date: Date) -> CivilDate {
      let components = calendar.dateComponents([.year, .month, .day], from: date)
      return CivilDate(
        String(format: "%04d-%02d-%02d", components.year!, components.month!, components.day!))!
    }
    func addDays(_ count: Int) -> CivilDate? {
      calendar.date(byAdding: .day, value: count, to: start).map(civil)
    }
    func validDate(year: Int, month: Int, day: Int) -> Date? {
      guard (1...9999).contains(year), (1...12).contains(month), (1...31).contains(day),
        let result = calendar.date(
          from: DateComponents(year: year, month: month, day: day, hour: 12))
      else { return nil }
      let components = calendar.dateComponents([.year, .month, .day], from: result)
      return components.year == year && components.month == month && components.day == day
        ? result : nil
    }

    if value.isEmpty || value == "0" || value == "today" { return civil(start) }
    if value == "tomorrow" { return addDays(1) }
    if value.range(of: #"^\+[0-9]+$"#, options: .regularExpression) != nil,
      let count = Int(value.dropFirst())
    {
      return addDays(count)
    }
    let weekdayNames = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]
    if let index = weekdayNames.firstIndex(of: value) {
      let current = calendar.component(.weekday, from: start) - 1
      return addDays((index - current + 7) % 7)
    }

    let normalized = value.replacingOccurrences(of: "/", with: "-")
    let parts = normalized.split(separator: "-", omittingEmptySubsequences: false)
    if parts.count == 3, let year = Int(parts[0]), let month = Int(parts[1]),
      let day = Int(parts[2]), let date = validDate(year: year, month: month, day: day)
    {
      return civil(date)
    }
    let current = calendar.dateComponents([.year, .month], from: start)
    if parts.count == 2, let month = Int(parts[0]), let day = Int(parts[1]),
      (1...12).contains(month), (1...31).contains(day)
    {
      for year in current.year!...9999 {
        if let date = validDate(year: year, month: month, day: day), date >= start {
          return civil(date)
        }
      }
      return nil
    }
    if parts.count == 1, let day = Int(parts[0]), (1...31).contains(day) {
      var cursor = calendar.date(
        from: DateComponents(year: current.year, month: current.month, day: 1, hour: 12))!
      while calendar.component(.year, from: cursor) <= 9999 {
        let components = calendar.dateComponents([.year, .month], from: cursor)
        if let date = validDate(year: components.year!, month: components.month!, day: day),
          date >= start
        {
          return civil(date)
        }
        guard let next = calendar.date(byAdding: .month, value: 1, to: cursor) else { break }
        cursor = next
      }
    }
    return nil
  }

  static func matches(_ pattern: String, _ text: String, options: NSRegularExpression.Options = [])
    -> [NSTextCheckingResult]
  {
    guard let re = try? NSRegularExpression(pattern: pattern, options: options) else { return [] }
    return re.matches(in: text, range: NSRange(location: 0, length: text.utf16.count))
  }
  static func capture(_ match: NSTextCheckingResult, _ index: Int, _ text: String) -> String {
    let r = match.range(at: index)
    return r.location == NSNotFound ? "" : (text as NSString).substring(with: r)
  }
  public static func lines(_ text: String) -> [String] {
    text.components(separatedBy: "\n").map { $0.hasSuffix("\r") ? String($0.dropLast()) : $0 }
  }
  public static func offset(line: Int, in text: String) -> Int {
    let ns = text as NSString
    var current = 0
    var count = 0
    while current < ns.length && count < line {
      if ns.character(at: current) == 10 { count += 1 }
      current += 1
    }
    return current
  }
  public static func parse(path: String, text: String, modified: Date) -> [Note] {
    let raw = lines(text)
    var active = raw
    var fence: (String, Int)?
    for i in raw.indices {
      let line = raw[i]
      if let f = fence {
        active[i] = ""
        if !matches(
          "^ {0,3}" + NSRegularExpression.escapedPattern(for: f.0) + "{\(f.1),}[ \\t]*$", line
        ).isEmpty {
          fence = nil
        }
      } else if let m = matches(#"^ {0,3}(`{3,}|~{3,})"#, line).first {
        let token = capture(m, 1, line)
        fence = (String(token.prefix(1)), token.count)
        active[i] = ""
      } else if line.hasPrefix("    ") || line.hasPrefix("\t") {
        active[i] = ""
      } else {
        let s = NSMutableString(string: line)
        for m in matches(#"(`+).*?\1"#, line).reversed() {
          s.replaceCharacters(in: m.range, with: String(repeating: " ", count: m.range.length))
        }
        active[i] = s as String
      }
    }
    let headings = active.indices.filter {
      !matches(#"^ {0,3}#(?:[ \t]+|$)(.*)$"#, active[$0]).isEmpty
    }
    let starts = headings.isEmpty ? [0] : headings
    return starts.enumerated().map { index, start in
      let end = index + 1 < starts.count ? starts[index + 1] : raw.count
      let id = "\(path):\(start)"
      let heading = matches(#"^ {0,3}#(?:[ \t]+|$)(.*)$"#, active[start]).first
      let title =
        heading.map {
          capture($0, 1, raw[start]).replacingOccurrences(
            of: #"(?:^|[ \t]+)#+[ \t]*$"#, with: "", options: .regularExpression
          ).trimmingCharacters(in: .whitespaces)
        } ?? ""
      var keywords: [String] = []
      var links: [HowmLink] = []
      var reminders: [Reminder] = []
      var date: CivilDate?
      for i in start..<end {
        let line = active[i]
        if date == nil,
          let m = matches(#"^\s*\[(\d{4}-\d{2}-\d{2})(?: ([01]\d|2[0-3]):([0-5]\d))?\]\s*$"#, line)
            .first
        {
          date = CivilDate(capture(m, 1, line))
        }
        if let m = matches(#"^\s*(<<<|>>>)\s+(.+?)\s*$"#, line).first {
          let target = capture(m, 2, line)
          if capture(m, 1, line) == "<<<", !keywords.contains(where: { literalEqual($0, target) }) {
            keywords.append(target)
          }
          links.append(HowmLink(line: i, range: m.range(at: 2), target: target))
        }
        for m in matches(#"\[(\d{4}-\d{2}-\d{2})(?: \d{2}:\d{2})?\]([@+!~.\-])(\d*)"#, line) {
          guard let d = CivilDate(capture(m, 1, line)) else { continue }
          let kind = capture(m, 2, line)
          let n = Double(capture(m, 3, line)) ?? 0
          let fallback: Double = kind == "-" ? 1 : (kind == "~" ? 30 : 7)
          let body = (raw[i] as NSString).substring(from: NSMaxRange(m.range)).trimmingCharacters(
            in: .whitespaces)
          reminders.append(
            Reminder(
              noteID: id, line: i, range: m.range, date: d, kind: kind,
              days: max(1, n == 0 ? fallback : n), body: body,
              token: (raw[i] as NSString).substring(with: m.range)))
        }
      }
      var source = "メモ内の日付"
      if date == nil {
        source = "ファイル名の日付"
        date = filenameDate(path)
      }
      if date == nil {
        source = "更新日"
        date = .local(modified)
      }
      let lo = offset(line: start, in: text)
      let hi = end == raw.count ? text.utf16.count : offset(line: end, in: text)
      return Note(
        path: path, startLine: start, endLine: end,
        title: title.isEmpty ? (path as NSString).lastPathComponent : title,
        text: (text as NSString).substring(with: NSRange(location: lo, length: hi - lo)),
        source: text, modified: modified, lines: Array(raw[start..<end]),
        active: Array(active[start..<end]), date: date!, dateSource: source, keywords: keywords,
        reminders: reminders, links: links)
    }
  }
  public static func filenameDate(_ path: String) -> CivilDate? {
    let name = (path as NSString).lastPathComponent
    guard let match = matches(#"^([0-9]{4}-[0-9]{2}-[0-9]{2})(?=\D|$)"#, name).first
    else { return nil }
    return CivilDate(capture(match, 1, name))
  }

  public static func latestPath(on day: CivilDate, in files: [String: FileSnapshot]) -> String? {
    func time(_ path: String) -> String {
      let name = (path as NSString).lastPathComponent
      guard let match = matches(#"^.{10}-((?:[01][0-9]|2[0-3])[0-5][0-9][0-5][0-9])(?=\D|$)"#, name).first
      else { return "" }
      return capture(match, 1, name)
    }
    return files.filter { filenameDate($0.key) == day }.max { a, b in
      if a.value.modified != b.value.modified { return a.value.modified < b.value.modified }
      let left = time(a.key), right = time(b.key)
      if left != right { return left < right }
      return a.key > b.key
    }?.key
  }

  public static func sorted(_ notes: [Note]) -> [Note] {
    notes.sorted { a, b in
      if a.modified != b.modified { return a.modified > b.modified }
      if a.path != b.path { return a.path.localizedCompare(b.path) == .orderedAscending }
      return a.startLine < b.startLine
    }
  }
  public static func linkNotes(_ notes: [Note]) -> [Note] {
    var words: [String] = []
    for n in notes {
      for w in n.keywords where !words.contains(where: { literalEqual($0, w) }) { words.append(w) }
    }
    words = words.enumerated().sorted {
      $0.element.utf16.count == $1.element.utf16.count
        ? $0.offset < $1.offset : $0.element.utf16.count > $1.element.utf16.count
    }.map(\.element)
    return notes.map { original in
      var n = original
      for (relative, line) in n.active.enumerated() {
        let absolute = n.startLine + relative
        if n.links.contains(where: { $0.line == absolute }) { continue }
        var occupied = matches(#"!?\[[^\]]*\]\([^)]*\)|<[^>]*>"#, line).map(\.range)
        for word in words {
          let ns = line as NSString
          var start = 0
          while start < ns.length {
            let r = ns.range(
              of: word, options: .literal,
              range: NSRange(location: start, length: ns.length - start))
            if r.location == NSNotFound { break }
            start = NSMaxRange(r)
            if !occupied.contains(where: { NSIntersectionRange($0, r).length > 0 }) {
              n.links.append(HowmLink(line: absolute, range: r, target: word))
              occupied.append(r)
            }
          }
        }
      }
      return n
    }
  }
  public static func search(_ notes: [Note], query: String) -> [Note] {
    let q = query.lowercased()
    func rank(_ n: Note) -> Int {
      n.keywords.contains { literalEqual($0.lowercased(), q) }
        ? 2 : (n.keywords.contains { literalContains($0.lowercased(), q) } ? 1 : 0)
    }
    return sorted(notes).filter { literalContains($0.text.lowercased(), q) }.enumerated().sorted {
      rank($0.element) == rank($1.element)
        ? $0.offset < $1.offset : rank($0.element) > rank($1.element)
    }.map(\.element)
  }
  public static func lineSearch(_ notes: [Note], query: String) -> [LineHit] {
    guard !query.isEmpty else { return [] }
    return sorted(notes).flatMap { n in
      n.lines.enumerated().compactMap { i, line in
        let ranges = matches(
          NSRegularExpression.escapedPattern(for: query), line, options: .caseInsensitive
        ).map(\.range)
        return ranges.isEmpty
          ? nil : LineHit(note: n, line: n.startLine + i, text: line, ranges: ranges)
      }
    }
  }
  public static func completion(_ reminder: Reminder, today: CivilDate) -> String {
    "[\(today)]. "
      + reminder.token.replacingOccurrences(
        of: "]", with: "]:", range: reminder.token.range(of: "]"))
  }
  public static func filename(pattern: String, now: Date) throws -> String {
    let c = Calendar(identifier: .gregorian).dateComponents(
      [.year, .month, .day, .hour, .minute, .second], from: now)
    var result = pattern
    for (key, value) in [
      ("YYYY", c.year!), ("MM", c.month!), ("DD", c.day!), ("HH", c.hour!), ("mm", c.minute!),
      ("ss", c.second!),
    ] {
      result = result.replacingOccurrences(
        of: "{\(key)}", with: String(format: key == "YYYY" ? "%04d" : "%02d", value))
    }
    guard !result.isEmpty, !result.hasPrefix("/"), !result.contains("\\"), !result.contains(":"),
      !result.unicodeScalars.contains(where: { $0.value < 32 }),
      result.lowercased().hasSuffix(".md"),
      !result.components(separatedBy: "/").contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }
      )
    else { throw CocoaError(.fileWriteInvalidFileName) }
    return result
  }
  public static func template(_ pattern: String, title: String, body: String, now: Date) -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "HH:mm"
    let values = [
      "title": title, "body": body, "date": CivilDate.local(now).description,
      "time": f.string(from: now),
    ]
    let output = NSMutableString(string: pattern)
    for m in matches(#"\{(title|body|date|time)\}"#, pattern).reversed() {
      output.replaceCharacters(in: m.range, with: values[capture(m, 1, pattern)]!)
    }
    return output as String
  }
}

public enum RegexSearchError: Error, LocalizedError {
  case tooLong, timedOut
  public var errorDescription: String? {
    self == .tooLong ? "正規表現は256 UTF-16単位以内で入力してください。" : "検索が2秒を超えたため中断しました。"
  }
}
extension Howm {
  public static func literalContains(_ text: String, _ query: String) -> Bool {
    query.isEmpty || (text as NSString).range(of: query, options: .literal).location != NSNotFound
  }
  public static func literalEqual(_ a: String, _ b: String) -> Bool {
    a.utf16.elementsEqual(b.utf16)
  }
  /// ICU syntax; intentionally exposed as a separate mode from JavaScript RegExp.
  public static func regexSearch(_ notes: [Note], query: String, timeout: TimeInterval = 2) throws
    -> [Note]
  {
    guard query.utf16.count <= 256 else { throw RegexSearchError.tooLong }
    let expression = try NSRegularExpression(pattern: query, options: [.caseInsensitive])
    let deadline = ProcessInfo.processInfo.systemUptime + timeout
    var result: [Note] = []
    for note in sorted(notes) {
      var found = false
      var exceeded = false
      expression.enumerateMatches(
        in: note.text, options: [.reportProgress],
        range: NSRange(location: 0, length: note.text.utf16.count)
      ) { match, _, stop in
        if ProcessInfo.processInfo.systemUptime >= deadline {
          exceeded = true
          stop.pointee = true
        } else if match != nil {
          found = true
          stop.pointee = true
        }
      }
      if exceeded || ProcessInfo.processInfo.systemUptime >= deadline {
        throw RegexSearchError.timedOut
      }
      if found { result.append(note) }
    }
    let q = query.lowercased()
    func rank(_ n: Note) -> Int {
      n.keywords.contains { literalEqual($0.lowercased(), q) }
        ? 2 : (n.keywords.contains { literalContains($0.lowercased(), q) } ? 1 : 0)
    }
    return result.enumerated().sorted {
      rank($0.element) == rank($1.element)
        ? $0.offset < $1.offset : rank($0.element) > rank($1.element)
    }.map(\.element)
  }
}

public struct FileSnapshot: Codable, Sendable {
  public var text: String
  public var bytes: Data
  public var bom: Bool
  public var modified: Date
  public init(bytes: Data, modified: Date) {
    self.bytes = bytes
    self.modified = modified
    bom = bytes.starts(with: [0xef, 0xbb, 0xbf])
    text = String(decoding: bom ? bytes.dropFirst(3) : bytes[...], as: UTF8.self)
  }
  public static func read(_ url: URL) throws -> Self {
    Self(
      bytes: try Data(contentsOf: url),
      modified: (try url.resourceValues(forKeys: [.contentModificationDateKey]))
        .contentModificationDate ?? Date())
  }
  public func encoding(_ text: String) -> Data {
    var result = bom ? Data([0xef, 0xbb, 0xbf]) : Data()
    result.append(Data(text.utf8))
    return result
  }
  public func save(_ text: String, to url: URL) throws {
    let latest = try Self.read(url)
    guard latest.bytes == bytes,
      (NSFileVersion.unresolvedConflictVersionsOfItem(at: url) ?? []).isEmpty
    else {
      throw NSError(
        domain: "howm.conflict", code: 1,
        userInfo: [NSLocalizedDescriptionKey: "元ファイルが更新されています。編集内容を保持して最新版を確認してください。"])
    }
    try encoding(text).write(to: url, options: .atomic)
  }
}

public struct LineExcerpt {
  public let text: String
  public let ranges: [NSRange]
}
extension Howm {
  public static func excerpt(_ hit: LineHit) -> LineExcerpt {
    let ns = hit.text as NSString
    guard let first = hit.ranges.first else { return LineExcerpt(text: hit.text, ranges: []) }
    var lo = max(0, first.location - 40)
    var hi = min(ns.length, max(lo + 180, NSMaxRange(first)))
    if lo > 0, lo < ns.length, (0xdc00...0xdfff).contains(ns.character(at: lo)) { lo -= 1 }
    if hi > 0, hi < ns.length, (0xdc00...0xdfff).contains(ns.character(at: hi)) { hi += 1 }
    let prefix = lo > 0 ? "…" : ""
    let text =
      prefix + ns.substring(with: NSRange(location: lo, length: hi - lo))
      + (hi < ns.length ? "…" : "")
    let ranges = hit.ranges.compactMap { r -> NSRange? in
      let clipped = NSIntersectionRange(r, NSRange(location: lo, length: hi - lo))
      return clipped.length == 0
        ? nil
        : NSRange(location: clipped.location - lo + prefix.utf16.count, length: clipped.length)
    }
    return LineExcerpt(text: text, ranges: ranges)
  }
}
