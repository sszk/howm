import Foundation

/// UTF-16 source ranges only. No text is rewritten or rendered by the parser.
public struct MarkdownSpan: Equatable {
  public enum Style: Equatable {
    case heading(Int)
    case bold, italic, strikethrough, linkText, linkURL
    case listMarker
    case checkbox(Bool)
    case inlineCode, codeBlock, fence, quoteMarker, quoteText
  }
  public let range: NSRange
  public let style: Style
}

public struct MarkdownHighlightUpdate {
  public let range: NSRange
  public let spans: [MarkdownSpan]
  public let parsedLineCount: Int
}

/// Caches line-local tokens and the fence state at each line boundary. Ordinary edits
/// reparse the changed lines plus a neighbour; fence edits propagate until state agrees.
public final class MarkdownHighlightParser {
  private struct Fence: Equatable {
    let marker: UInt16
    let count: Int
  }
  private struct Line {
    var range: NSRange
    let spans: [MarkdownSpan]
    let after: Fence?
  }
  private var lines: [Line] = []
  private var length = 0

  public init() {}

  /// editedRange is in the NEW string, matching NSTextStorage's edit notification.
  public func update(
    _ text: NSString, editedRange: NSRange? = nil, changeInLength delta: Int = 0
  ) -> MarkdownHighlightUpdate {
    let incremental = editedRange != nil && !lines.isEmpty && text.length == length + delta
    let edit = editedRange ?? NSRange(location: 0, length: text.length)
    let first = incremental ? max(0, lineIndex(at: edit.location) - 1) : 0
    let oldEnd = incremental ? min(length, NSMaxRange(edit) - delta) : length
    let last = incremental ? min(lines.count, lineIndex(at: oldEnd) + 2) : lines.count
    let start = incremental ? lines[first].range.location : 0
    let stop = incremental && last < lines.count ? lines[last].range.location + delta : text.length
    var state = first > 0 ? lines[first - 1].after : nil
    var replacement: [Line] = []
    var position = start
    var suffix = last
    var parsed = 0

    while position < text.length {
      // Reuse the untouched suffix as soon as the incoming block state converges.
      if position >= stop && suffix < lines.count {
        if state == lines[suffix - 1].after { break }
        suffix += 1
      }
      let range = text.lineRange(for: NSRange(location: position, length: 0))
      let source = text.substring(with: range)
      let result = Self.parseLine(source, state: state)
      replacement.append(Line(range: range, spans: result.0, after: result.1))
      state = result.1
      position = NSMaxRange(range)
      parsed += 1
    }
    if incremental {
      for index in suffix..<lines.count { lines[index].range.location += delta }
      lines.replaceSubrange(first..<suffix, with: replacement)
    } else {
      lines = replacement
    }
    length = text.length
    return MarkdownHighlightUpdate(
      range: NSRange(location: start, length: position - start),
      spans: replacement.flatMap { line in
        line.spans.map {
          MarkdownSpan(
            range: NSRange(
              location: line.range.location + $0.range.location, length: $0.range.length),
            style: $0.style)
        }
      }, parsedLineCount: parsed)
  }

  private func lineIndex(at offset: Int) -> Int {
    var low = 0
    var high = lines.count
    while low < high {
      let middle = (low + high) / 2
      if NSMaxRange(lines[middle].range) <= offset { low = middle + 1 } else { high = middle }
    }
    return min(low, lines.count - 1)
  }

  private static let fenceRE = regex(#"^ {0,3}(`{3,}|~{3,})(.*?)[\r\n]*$"#)
  private static let headingRE = regex(#"^ {0,3}(#{1,6})(?:[ \t]+|$)"#)
  private static let listRE = regex(#"^[ \t]*(?:[-+*]|[0-9]{1,9}[.)])(?=[ \t]+)"#)
  private static let taskRE = regex(#"^[ \t]*[-+*][ \t]+(\[([ xX])\])(?=[ \t\r\n]|$)"#)
  private static let quoteRE = regex(#"^ {0,3}(>(?:[ \t]*>)*)[ \t]?"#)
  private static let codeRE = regex(#"(?<!`)(`+)(?!`)(.+?)(?<!`)\1(?!`)"#)
  private static let linkRE = regex(#"(?<!!)\[([^\]\r\n]+)\]\(([^)\r\n]*)\)"#)
  private static let tripleRE = regex(#"(?<!\*)\*{3}(?=\S)(.+?)(?<=\S)\*{3}(?!\*)"#)
  private static let boldRE = regex(#"\*{2}(?=\S)(.+?)(?<=\S)\*{2}"#)
  private static let italicRE = regex(#"(?<!\*)\*(?!\*)(?=\S)(.+?)(?<=\S)\*(?!\*)"#)
  private static let strikeRE = regex(#"~~(?=\S)(.+?)(?<=\S)~~"#)
  private static func regex(_ pattern: String) -> NSRegularExpression {
    // Patterns are fixed program constants, independent of user input.
    try! NSRegularExpression(pattern: pattern)
  }

  private static func parseLine(_ text: String, state: Fence?) -> ([MarkdownSpan], Fence?) {
    let ns = text as NSString
    let whole = NSRange(location: 0, length: ns.length)
    var spans: [MarkdownSpan] = []
    func add(_ range: NSRange, _ style: MarkdownSpan.Style) {
      if range.length > 0 { spans.append(MarkdownSpan(range: range, style: style)) }
    }
    if let match = fenceRE.firstMatch(in: text, range: whole) {
      let marker = ns.character(at: match.range(at: 1).location)
      let count = match.range(at: 1).length
      let tail = ns.substring(with: match.range(at: 2))
        .trimmingCharacters(in: .whitespacesAndNewlines)
      if let state {
        if marker == state.marker && count >= state.count && tail.isEmpty {
          add(whole, .fence)
          return (spans, nil)
        }
      } else if marker != 96 || !tail.contains("`") {
        add(whole, .fence)
        return (spans, Fence(marker: marker, count: count))
      }
    }
    if let state {
      add(whole, .codeBlock)
      return (spans, state)
    }
    // Bound regex work for pathological, very long single lines. Fence detection
    // still works; the line remains fully editable as plain source.
    guard ns.length <= 16_384 else { return ([], nil) }
    if let match = headingRE.firstMatch(in: text, range: whole) {
      add(whole, .heading(match.range(at: 1).length))
    }
    if let match = quoteRE.firstMatch(in: text, range: whole) {
      add(whole, .quoteText)
      add(match.range(at: 1), .quoteMarker)
    }
    if let match = listRE.firstMatch(in: text, range: whole) {
      let trimmed = ns.substring(with: match.range).trimmingCharacters(in: .whitespaces)
      add(
        NSRange(
          location: NSMaxRange(match.range) - trimmed.utf16.count,
          length: trimmed.utf16.count), .listMarker)
    }
    if let match = taskRE.firstMatch(in: text, range: whole) {
      add(match.range(at: 1), .checkbox(ns.substring(with: match.range(at: 2)) != " "))
    }

    // Mask escapes and inline code without changing UTF-16 offsets. Protected code
    // is never passed through link/emphasis recognition.
    var units = Array(text.utf16)
    func mask(_ range: NSRange) {
      for index in range.location..<NSMaxRange(range) { units[index] = 32 }
    }
    var index = 0
    while index + 1 < units.count {
      if units[index] == 92 {
        let next = units[index + 1]
        if (33...47).contains(next) || (58...64).contains(next)
          || (91...96).contains(next) || (123...126).contains(next)
        {
          mask(NSRange(location: index, length: 2))
          index += 2
          continue
        }
      }
      index += 1
    }
    var masked = String(decoding: units, as: UTF16.self)
    for match in codeRE.matches(in: masked, range: whole) {
      add(match.range, .inlineCode)
      mask(match.range)
    }
    masked = String(decoding: units, as: UTF16.self)
    for match in linkRE.matches(in: masked, range: whole) {
      add(match.range(at: 1), .linkText)
      add(match.range(at: 2), .linkURL)
      mask(match.range)
    }
    masked = String(decoding: units, as: UTF16.self)
    for match in tripleRE.matches(in: masked, range: whole) {
      add(match.range, .bold)
      add(match.range, .italic)
      mask(match.range)
    }
    masked = String(decoding: units, as: UTF16.self)
    for match in boldRE.matches(in: masked, range: whole) { add(match.range, .bold) }
    for match in italicRE.matches(in: masked, range: whole) { add(match.range, .italic) }
    for match in strikeRE.matches(in: masked, range: whole) { add(match.range, .strikethrough) }
    return (spans, nil)
  }
}
