import XCTest

@testable import HowmCore

final class NoteLinkTests: XCTestCase {
  private func links(_ source: String) -> [TappableLink] {
    Howm.linkNotes(Howm.parse(path: "notes/a.md", text: source, modified: Date()))
      .flatMap { Howm.tappableLinks(in: $0) }
  }

  func testMarkdownLabelAndDestinationHaveFileUTF16Offsets() {
    let source = "前文\r\n# 最初\r\n本文\r\n# 次😀\r\n😀 [日本語](./別のメモ.md)\r\n"
    let found = links(source)
    XCTAssertEqual(
      found,
      [
        TappableLink(range: (source as NSString).range(of: "日本語"), destination: .note("./別のメモ.md")),
        TappableLink(
          range: (source as NSString).range(of: "./別のメモ.md"), destination: .note("./別のメモ.md")),
      ])
  }

  func testWebURLsAndMarkdownTakePrecedenceOverKeywords() {
    let source =
      "# A\n<<< example\n# B\nhttps://example.com/path?q=1#top\n[example](https://example.org)\nexample\n"
    let found = links(source)
    XCTAssertEqual(found.count, 5)
    XCTAssertEqual(found[0].destination, .note("example"))
    XCTAssertEqual(found[1].destination, .web(URL(string: "https://example.com/path?q=1#top")!))
    XCTAssertEqual(found[2].destination, .web(URL(string: "https://example.org")!))
    XCTAssertEqual(found[3].destination, found[2].destination)
    XCTAssertEqual(found[4].destination, .note("example"))
    for pair in zip(found, found.dropFirst()) {
      XCTAssertLessThanOrEqual(NSMaxRange(pair.0.range), pair.1.range.location)
    }
  }

  func testAllHowmLinkKindsAndLongestKeyword() {
    let source = "# A\n<<< 牛乳\n<<< 牛乳瓶\n# B\n>>> ./other.md\n牛乳瓶 牛乳\n"
    XCTAssertEqual(
      links(source).map(\.destination),
      [
        .note("牛乳"), .note("牛乳瓶"), .note("./other.md"), .note("牛乳瓶"), .note("牛乳"),
      ])
  }

  func testCodeImagesAndUnsupportedLinksAreExcluded() {
    let source = """
      # A
      <<< keyword
      # B
      `https://example.com` `[keyword](./note.md)` `keyword`
      ```md
      https://example.com
      >>> keyword
      [keyword](./note.md)
      ```
          https://example.com
      ![keyword](https://example.com)
      [keyword](mailto:test@example.com)
      [keyword](#heading)
      [keyword](other.md#heading)
      [keyword][reference]
      \\[keyword](./note.md)
      """
    // Reference-style Markdown isn't a tappable Markdown link. Its ordinary
    // keyword text still follows the existing howm implicit-link rules.
    let found = links(source)
    XCTAssertEqual(found.map(\.destination), [.note("keyword"), .note("keyword")])
    XCTAssertEqual((source as NSString).substring(with: found.last!.range), "keyword")
  }

  func testBareURLPunctuationAndMultipleLinks() {
    let source =
      "# A\nURL: https://example.com, next http://example.org.\n>>> https://example.net\n"
    XCTAssertEqual(
      links(source).map(\.destination),
      [
        .web(URL(string: "https://example.com")!),
        .web(URL(string: "http://example.org")!),
        .web(URL(string: "https://example.net")!),
      ])
  }

  func testEmptyInvalidAndEncodedTargets() {
    let source = "# A\n[empty]() [bad](https://) [custom](myapp://memo) [file](./a%20b.md)\n"
    XCTAssertEqual(links(source).map(\.destination), [.note("./a b.md"), .note("./a b.md")])
    XCTAssertTrue(links("").isEmpty)
    XCTAssertTrue(links("https://example.com\n# A\ntext").isEmpty)
  }

  func testHowmKeywordsKeepLiteralPunctuation() {
    let source = "# A\n<<< C#\n<<< Project: notes\n# B\n>>> C#\nProject: notes\n"
    XCTAssertEqual(
      links(source).map(\.destination),
      [
        .note("C#"), .note("Project: notes"), .note("C#"), .note("Project: notes"),
      ])
  }

  func testInlineCodeInsideMarkdownLabelIsNotAnActivationRegion() {
    let source = "# A\n[label `code` end](https://example.com)\n"
    XCTAssertEqual(
      links(source).map { (source as NSString).substring(with: $0.range) },
      [
        "label ", " end", "https://example.com",
      ])
  }
}
