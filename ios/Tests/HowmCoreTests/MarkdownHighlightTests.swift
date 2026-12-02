import XCTest

@testable import HowmCore

final class MarkdownHighlightTests: XCTestCase {
  func spans(_ source: String) -> [MarkdownSpan] {
    MarkdownHighlightParser().update(source as NSString).spans
  }

  func testAllSyntaxAndUTF16SourceRanges() {
    let source =
      "# 見出し😀\r\n**太字** *斜体* ~~削除~~ [日本語😀](https://example.com)\r\n- [ ] task\n- [x] done\n12. list\n> 引用\n`**code**`\n"
    let result = spans(source)
    func token(_ style: MarkdownSpan.Style) -> String? {
      result.first(where: { $0.style == style }).map {
        (source as NSString).substring(with: $0.range)
      }
    }
    XCTAssertEqual(token(.heading(1)), "# 見出し😀\r\n")
    XCTAssertEqual(token(.bold), "**太字**")
    XCTAssertEqual(token(.italic), "*斜体*")
    XCTAssertEqual(token(.strikethrough), "~~削除~~")
    XCTAssertEqual(token(.linkText), "日本語😀")
    XCTAssertEqual(token(.linkURL), "https://example.com")
    XCTAssertEqual(token(.checkbox(false)), "[ ]")
    XCTAssertEqual(token(.checkbox(true)), "[x]")
    XCTAssertEqual(token(.inlineCode), "`**code**`")
    XCTAssertEqual(token(.quoteMarker), ">")
    XCTAssertEqual(result.filter { $0.style == .listMarker }.count, 3)
    XCTAssertEqual(result.filter { $0.style == .bold }.count, 1)
    for span in result { XCTAssertLessThanOrEqual(NSMaxRange(span.range), source.utf16.count) }
  }

  func testHeadingLevelsMarkersEscapesAndUnfinishedSyntax() {
    for level in 1...6 {
      XCTAssertTrue(
        spans(String(repeating: "#", count: level) + " title").contains {
          $0.style == .heading(level)
        })
    }
    for text in ["####### title", "#hashtag", "**unfinished", "[x](", "\\*escaped*", "plain"] {
      XCTAssertTrue(spans(text).isEmpty, text)
    }
    for marker in ["-", "+", "*", "1.", "123)"] {
      XCTAssertTrue(spans("  \(marker) text").contains { $0.style == .listMarker })
    }
    XCTAssertEqual(spans("***both***").map(\.style), [.bold, .italic])
    XCTAssertEqual(spans("``a ` **b**``").map(\.style), [.inlineCode])
  }

  func testFencesProtectAllMarkdownIncludingUnclosedBlocks() {
    let source = "````md\n# title **bold**\n```\n> [link](url)\n````\n# visible\n~~~\n*still code*"
    let result = spans(source)
    XCTAssertEqual(result.filter { $0.style == .fence }.count, 3)
    XCTAssertEqual(result.filter { $0.style == .codeBlock }.count, 4)
    XCTAssertEqual(result.filter { $0.style == .heading(1) }.count, 1)
    XCTAssertFalse(
      result.contains { $0.style == .bold || $0.style == .italic || $0.style == .linkText })
  }

  func testIncrementalEditsMatchFullParseIncludingFencePropagation() {
    let parser = MarkdownHighlightParser()
    var source = "# 日本語😀\r\nplain\r\n**bold**\r\n> quote\r\nend"
    _ = parser.update(source as NSString)
    func edit(_ range: NSRange, _ replacement: String) {
      source = (source as NSString).replacingCharacters(in: range, with: replacement)
      let result = parser.update(
        source as NSString,
        editedRange: NSRange(location: range.location, length: replacement.utf16.count),
        changeInLength: replacement.utf16.count - range.length)
      let full = spans(source).filter { NSIntersectionRange($0.range, result.range).length > 0 }
      XCTAssertEqual(result.spans, full, source)
    }
    edit((source as NSString).range(of: "plain"), "```md")
    edit((source as NSString).range(of: "> quote"), "```\n> quote")
    edit((source as NSString).range(of: "```md"), "plain")
    edit((source as NSString).range(of: "\r\n"), "")
    edit(NSRange(location: 0, length: source.utf16.count), "")
    edit(NSRange(location: 0, length: 0), "**日本語😀**\r\n")
    edit(NSRange(location: source.utf16.count, length: 0), "# end")
  }

  func testRepeatedEditsAndLineBoundaryChangesMatchFullParse() {
    let parser = MarkdownHighlightParser()
    var source = "# start\r\n```\r\ncode\r\n```\r\nend\n"
    var cached = parser.update(source as NSString).spans
    var seed: UInt64 = 42
    func random(_ limit: Int) -> Int {
      seed = seed &* 6_364_136_223_846_793_005 &+ 1
      return Int(seed >> 32) % limit
    }
    let replacements = [
      "", "\n", "\r", "\r\n", "```\n", "~~strike~~", "**a**", "- [x] task\n", "text",
    ]
    for _ in 0..<400 {
      let location = random(source.utf16.count + 1)
      let count = random(min(8, source.utf16.count - location) + 1)
      let replacement = replacements[random(replacements.count)]
      let delta = replacement.utf16.count - count
      source = (source as NSString).replacingCharacters(
        in: NSRange(location: location, length: count), with: replacement)
      let update = parser.update(
        source as NSString,
        editedRange: NSRange(location: location, length: replacement.utf16.count),
        changeInLength: delta)
      cached = cached.compactMap { span in
        if NSMaxRange(span.range) <= update.range.location { return span }
        if span.range.location >= NSMaxRange(update.range) - delta {
          return MarkdownSpan(
            range: NSRange(location: span.range.location + delta, length: span.range.length),
            style: span.style)
        }
        return nil
      }
      cached += update.spans
      func sorted(_ list: [MarkdownSpan]) -> [String] {
        list.map { "\($0.range):\($0.style)" }.sorted()
      }
      XCTAssertEqual(sorted(cached), sorted(spans(source)), source)
    }
  }

  func testLongDocumentOnlyReparsesNeighbouringLines() {
    let parser = MarkdownHighlightParser()
    var source = String(repeating: "日本語 **bold** [link](url)\n", count: 20_000) as NSString
    _ = parser.update(source)
    let range = NSRange(location: source.length / 2 + 2, length: 0)
    for _ in 0..<40 {
      source = source.replacingCharacters(in: range, with: "あ") as NSString
      let update = parser.update(
        source, editedRange: NSRange(location: range.location, length: 1), changeInLength: 1)
      XCTAssertLessThanOrEqual(update.parsedLineCount, 4)
      XCTAssertLessThan(update.range.length, 150)
    }
    XCTAssertTrue(spans(String(repeating: "*", count: 30_000)).isEmpty)
  }
}
