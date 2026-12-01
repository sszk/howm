import XCTest

@testable import HowmCore

final class CoreTests: XCTestCase {
  let modified = Date(timeIntervalSince1970: 1_791_936_000)
  func parse(_ text: String, path: String = "2026/10/2026-10-14-090000.md") -> [Note] {
    Howm.parse(path: path, text: text, modified: modified)
  }
  func testSpecificationExample() {
    let text =
      "共有ファイルの説明（索引対象外）\n# 買い物\n[2026-10-14 09:00]\n<<< 牛乳\n[2026-10-14]+7 牛乳を買う\n\n# 読書\n[2026-10-13]\n>>> 牛乳\n[2026-10-21]!7 本のメモをまとめる\n## 候補\n読書と牛乳について。\n"
    let notes = parse(text)
    XCTAssertEqual(notes.count, 2)
    XCTAssertEqual(notes.map(\.startLine), [1, 6])
    XCTAssertEqual(notes.map { $0.date.description }, ["2026-10-14", "2026-10-13"])
    XCTAssertEqual(notes[0].keywords, ["牛乳"])
    XCTAssertEqual(notes.flatMap(\.reminders).map(\.line), [4, 9])
    XCTAssertEqual(Howm.lineSearch(notes, query: "牛乳").map(\.line), [3, 4, 8, 11])
    XCTAssertEqual(Howm.search(notes, query: "牛乳").first?.title, "買い物")
    let r = notes[1].reminders[0]
    XCTAssertEqual(r.priority(today: CivilDate("2026-10-14")!), 100)
    XCTAssertEqual(
      Howm.completion(r, today: CivilDate("2026-10-14")!), "[2026-10-14]. [2026-10-21]:!7")
  }
  func testTodaySelectionUsesFilenameAndDiskModificationTime() throws {
    let midnight = try XCTUnwrap(Calendar(identifier: .gregorian).date(
      from: DateComponents(year: 2026, month: 10, day: 15)))
    let yesterday = CivilDate.local(midnight.addingTimeInterval(-1))
    let today = CivilDate.local(midnight)
    let old = FileSnapshot(bytes: Data("[2026-10-15]".utf8), modified: midnight)
    let new = FileSnapshot(bytes: Data(), modified: midnight.addingTimeInterval(60))
    let early = "z/2026-10-15-080000.md"
    let late = "a/2026-10-15-130000-1.md"
    let previous = "2026-10-14-235959.md"
    var files = [previous: new, "2026-10-15/untitled.md": new]
    XCTAssertEqual(Howm.latestPath(on: yesterday, in: files), previous)
    XCTAssertNil(Howm.latestPath(on: today, in: files))
    files[early] = new
    XCTAssertEqual(Howm.latestPath(on: today, in: files), early)
    files[late] = old
    XCTAssertEqual(Howm.latestPath(on: today, in: files), early)
    files[late] = new
    XCTAssertEqual(Howm.latestPath(on: today, in: files), late)
  }

  func testCRLFAndUTF16() {
    let text = "前文\r\n# 😀\r\n😀 [2026-10-14]+0 x\r\n# 次\r\n"
    let notes = parse(text)
    XCTAssertEqual(notes[0].text, "# 😀\r\n😀 [2026-10-14]+0 x\r\n")
    XCTAssertEqual(notes[0].reminders[0].range.location, 3)
    XCTAssertEqual(notes[0].reminders[0].days, 7)
    XCTAssertEqual(Howm.offset(line: 2, in: text), 10)
  }
  func testCodeExclusion() {
    let notes = parse(
      "# A\n```md\n# B\n<<< hidden\n[2026-10-14]+ x\n```\n`<<< inline`\n    # C\n~~~\n# D")
    XCTAssertEqual(notes.count, 1)
    XCTAssertTrue(notes[0].keywords.isEmpty)
    XCTAssertTrue(notes[0].reminders.isEmpty)
    XCTAssertEqual(Howm.search(notes, query: "hidden").count, 1)
  }
  func testDateValidation() {
    XCTAssertNil(CivilDate("2026-02-29"))
    XCTAssertNotNil(CivilDate("2000-02-29"))
    XCTAssertNil(CivilDate("1900-02-29"))
    XCTAssertNotNil(CivilDate("0000-02-29"))
    XCTAssertEqual(CivilDate("2026-03-01")!.dayNumber - CivilDate("2026-02-28")!.dayNumber, 1)
  }
  func testTitleAndNoHeading() {
    XCTAssertEqual(
      parse("# title ###\n#\n#title\n## sub").map(\.title), ["title", "2026-10-14-090000.md"])
    XCTAssertEqual(parse("").count, 1)
    XCTAssertEqual(parse("abc")[0].text, "abc")
  }
  func testReminderQuirksAndHistory() {
    let n = parse(
      "# x\n[2026-10-14 99:99]+0 one [2026-10-21]!7 two\n[2026-10-14]. [2026-10-21]:!7 history")[0]
    XCTAssertEqual(n.reminders.count, 3)
    XCTAssertEqual(n.reminders[0].body, "one [2026-10-21]!7 two")
    XCTAssertEqual(n.reminders[2].kind, ".")
  }
  func testPriority() {
    let today = CivilDate("2026-10-14")!
    let rs = parse(
      "[2026-10-07]+7 x\n[2026-10-06]-7 x\n[2026-10-09]~10 x\n[2026-10-12]!7 x\n[2026-10-15]+ x")[0]
      .reminders
    XCTAssertEqual(rs[0].priority(today: today), 100)
    XCTAssertEqual(rs[1].priority(today: today), -100.0 / 7, accuracy: 0.0001)
    XCTAssertEqual(rs[2].priority(today: today), 0, accuracy: 0.0001)
    XCTAssertEqual(rs[3].priority(today: today), 1002)
    XCTAssertFalse(rs[4].priority(today: today).isFinite)
  }
  func testImplicitLinks() {
    let ns = Howm.linkNotes(parse("# A\n<<< 牛乳\n<<< 牛乳瓶\n# B\n😀 牛乳瓶 牛乳 `牛乳` [牛乳](x)"))
    XCTAssertEqual(ns[1].links.map(\.target), ["牛乳瓶", "牛乳"])
    XCTAssertEqual(ns[1].links[0].range.location, 3)
  }
  func testTemplateSinglePassAndFilename() throws {
    let now = modified
    XCTAssertEqual(
      Howm.template("{title}:{body}", title: "{body}", body: "x", now: now), "{body}:x")
    XCTAssertThrowsError(try Howm.filename(pattern: "../x.md", now: now))
    XCTAssertThrowsError(try Howm.filename(pattern: "a//x.md", now: now))
    XCTAssertEqual(try Howm.filename(pattern: "a/{unknown}.MD", now: now), "a/{unknown}.MD")
  }
}

extension CoreTests {
  func testBOMCRLFRoundTripAndTargetedEdit() throws {
    let bytes =
      Data([0xef, 0xbb, 0xbf]) + Data("前文\r\n# 😀 **原文**  \r\n[2026-10-21]!7 本文\r\n# B\r\n末尾".utf8)
    let snapshot = FileSnapshot(bytes: bytes, modified: modified)
    XCTAssertTrue(snapshot.bom)
    XCTAssertEqual(snapshot.encoding(snapshot.text), bytes)
    let r = parse(snapshot.text)[0].reminders[0]
    let range = NSRange(
      location: Howm.offset(line: r.line, in: snapshot.text) + r.range.location,
      length: r.range.length)
    let edited = (snapshot.text as NSString).replacingCharacters(
      in: range, with: Howm.completion(r, today: CivilDate("2026-10-14")!))
    XCTAssertEqual(
      snapshot.encoding(edited),
      Data([0xef, 0xbb, 0xbf])
        + Data("前文\r\n# 😀 **原文**  \r\n[2026-10-14]. [2026-10-21]:!7 本文\r\n# B\r\n末尾".utf8))
  }
  func testSaveRefusesExternalUpdateAndDeletion() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = folder.appendingPathComponent("x.md")
    try Data("# original\r\n".utf8).write(to: url)
    let baseline = try FileSnapshot.read(url)
    try Data("# external\r\n".utf8).write(to: url)
    XCTAssertThrowsError(try baseline.save("# edited\r\n", to: url))
    XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "# external\r\n")
    try FileManager.default.removeItem(at: url)
    XCTAssertThrowsError(try baseline.save("# edited", to: url))
    XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
  }
  func testSavePreservesBytes() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(
      UUID().uuidString + ".md")
    defer { try? FileManager.default.removeItem(at: url) }
    let bytes = Data([0xef, 0xbb, 0xbf]) + Data("# A\r\ntext  \r\n".utf8)
    try bytes.write(to: url)
    let baseline = try FileSnapshot.read(url)
    try baseline.save(baseline.text, to: url)
    XCTAssertEqual(try Data(contentsOf: url), bytes)
  }
  func testSearchDoesNotNormalizeUnicode() {
    let notes = parse("# x\ncafé")
    XCTAssertEqual(Howm.search(notes, query: "cafe\u{301}").count, 0)
    XCTAssertEqual(Howm.search(notes, query: "CAFÉ").count, 1)
  }
  func testRegexSearch() throws {
    let notes = parse("# A\nx\n# B\ny")
    XCTAssertEqual(try Howm.regexSearch(notes, query: "[xy]").count, 2)
    XCTAssertThrowsError(try Howm.regexSearch(notes, query: "["))
    XCTAssertThrowsError(try Howm.regexSearch(notes, query: String(repeating: "a", count: 257)))
    XCTAssertThrowsError(try Howm.regexSearch(notes, query: "x", timeout: 0))
    let pathological = parse(String(repeating: "a", count: 10000) + "!")
    XCTAssertThrowsError(try Howm.regexSearch(pathological, query: "(a+)+$", timeout: 0.02))
  }
  func testCalendarDatePrecedenceAndFenceVariants() {
    let notes = parse(
      "# A\n[2026-02-29]\n[2026-10-12 24:00]\n[2026-10-13 23:59]\n~~~lang\n# ignored\n~~~~  \n# B\n"
    )
    XCTAssertEqual(notes.count, 2)
    XCTAssertEqual(notes[0].date.description, "2026-10-13")
    XCTAssertEqual(notes[1].date.description, "2026-10-14")
  }
}

extension CoreTests {
  func testLongLineExcerptContainsMatchWithoutSplittingEmoji() {
    let text = String(repeating: "😀", count: 60) + "MATCH" + String(repeating: "z", count: 300)
    let hits = Howm.lineSearch(parse(text), query: "MATCH")
    let excerpt = Howm.excerpt(hits[0])
    XCTAssertTrue(excerpt.text.hasPrefix("…"))
    XCTAssertTrue(excerpt.text.hasSuffix("…"))
    XCTAssertEqual((excerpt.text as NSString).substring(with: excerpt.ranges[0]), "MATCH")
    XCTAssertFalse(excerpt.text.contains("�"))
  }
}
