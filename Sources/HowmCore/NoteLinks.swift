import Foundation

/// A source link. Ranges are UTF-16 offsets in the complete file, including CRLF.
public struct TappableLink: Equatable, Sendable {
  public enum Destination: Equatable, Sendable {
    case web(URL)
    case note(String)
  }
  public let range: NSRange
  public let destination: Destination

  public init(range: NSRange, destination: Destination) {
    self.range = range
    self.destination = destination
  }
}

extension Howm {
  /// Pass a note from `linkNotes` to include declared and implicit howm links.
  /// Markdown links and web URLs take precedence over overlapping howm links.
  public static func tappableLinks(in note: Note) -> [TappableLink] {
    var result: [TappableLink] = []
    var offset = offset(line: note.startLine, in: note.source)
    let sourceLines = note.source.components(separatedBy: "\n")
    let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
    for (relative, active) in note.active.enumerated() {
      let line = note.startLine + relative
      defer { offset += sourceLines[line].utf16.count + 1 }
      guard !active.isEmpty else { continue }
      var units = Array(active.utf16)
      var occupied: [NSRange] = []
      let code = matches(#"(`+).*?\1"#, note.lines[relative]).map(\.range)
      func mask(_ range: NSRange) {
        occupied.append(range)
        for i in range.location..<NSMaxRange(range) { units[i] = 32 }
      }
      func add(_ range: NSRange, _ destination: TappableLink.Destination) {
        var start = range.location
        func append(until end: Int) {
          if start < end {
            result.append(
              TappableLink(
                range: NSRange(location: offset + start, length: end - start),
                destination: destination))
          }
        }
        // A Markdown label can itself contain inline code. Leave that code
        // available for editing without making it an activation region.
        for protected in code where NSIntersectionRange(protected, range).length > 0 {
          append(until: protected.location)
          start = min(NSMaxRange(range), NSMaxRange(protected))
        }
        append(until: NSMaxRange(range))
      }
      // Escaped Markdown punctuation cannot begin a Markdown link.
      var i = 0
      while i + 1 < units.count {
        if units[i] == 92, (33...126).contains(units[i + 1]),
          !CharacterSet.alphanumerics.contains(Unicode.Scalar(units[i + 1])!)
        {
          mask(NSRange(location: i, length: 2))
          i += 2
        } else {
          i += 1
        }
      }
      let masked = String(decoding: units, as: UTF16.self)
      // The same inline subset as the source highlighter; also consume images
      // and unsupported destinations so their contents never become other links.
      for match in matches(#"!?\[([^\]\r\n]*)\]\(([^)\r\n]*)\)"#, masked) {
        let original = active as NSString
        if original.character(at: match.range.location) != 33,
          let destination = linkDestination(original.substring(with: match.range(at: 2)))
        {
          add(match.range(at: 1), destination)
          add(match.range(at: 2), destination)
        }
        mask(match.range)
      }
      let withoutMarkdown = String(decoding: units, as: UTF16.self)
      for match in detector?.matches(
        in: withoutMarkdown, range: NSRange(location: 0, length: units.count)) ?? []
      {
        let target = (active as NSString).substring(with: match.range)
        if let destination = linkDestination(target), case .web = destination {
          add(match.range, destination)
          mask(match.range)
        }
      }
      for link in note.links where link.line == line {
        guard !occupied.contains(where: { NSIntersectionRange($0, link.range).length > 0 }),
          let destination = linkDestination(link.target, isHowm: true)
        else { continue }
        add(link.range, destination)
      }
    }
    return result.sorted { $0.range.location < $1.range.location }
  }

  private static func linkDestination(_ source: String, isHowm: Bool = false)
    -> TappableLink.Destination?
  {
    let target = source.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !target.isEmpty else { return nil }
    if isHowm, !target.contains("://") {
      // Existing howm keywords may contain punctuation such as `C#` or `Project:`.
      return .note(target)
    }
    if let scheme = URLComponents(string: target)?.scheme {
      guard ["http", "https"].contains(scheme.lowercased()),
        let url = URL(string: target), let host = url.host, !host.isEmpty
      else { return nil }
      return .web(url)
    }
    // A malformed URL must not fall back to a note search.
    guard !target.contains("://"), !target.contains("#") else { return nil }
    return .note(target.removingPercentEncoding ?? target)
  }
}
