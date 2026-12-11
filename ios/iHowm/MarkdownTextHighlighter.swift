import UIKit

#if canImport(HowmCore)
  import HowmCore
#endif

/// Owns presentation attributes only. Character edits, selection and undo remain
/// with UITextView. Never apply attributes during a text-storage edit or IME input.
@MainActor final class MarkdownTextHighlighter: NSObject, @preconcurrency NSTextStorageDelegate {
  static let baseFont = UIFont.monospacedSystemFont(ofSize: 16, weight: .regular)
  var fontSize: CGFloat = 16 {
    didSet {
      guard fontSize != oldValue else { return }
      reset = true
      schedule()
    }
  }
  private var currentBaseFont: UIFont {
    .monospacedSystemFont(ofSize: fontSize, weight: .regular)
  }
  private static let headingColor = UIColor { traits in
    traits.userInterfaceStyle == .dark
      ? .systemOrange : UIColor(red: 0.65, green: 0.28, blue: 0.04, alpha: 1)
  }
  static var baseAttributes: [NSAttributedString.Key: Any] {
    [.font: baseFont, .foregroundColor: UIColor.label]
  }
  private weak var view: UITextView?
  private var parser = MarkdownHighlightParser()
  private var pendingRange: NSRange?
  private var pendingDelta = 0
  private var reset = true
  private var work: Task<Void, Never>?
  private(set) var isApplying = false
  var enabled = true {
    didSet {
      if enabled != oldValue {
        reset = true
        schedule()
      }
    }
  }

  func attach(to view: UITextView) {
    self.view = view
    view.textStorage.delegate = self
    schedule()
  }

  func textStorage(
    _ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorage.EditActions,
    range editedRange: NSRange, changeInLength delta: Int
  ) {
    guard !isApplying, editedMask.contains(.editedCharacters) else { return }
    if let old = pendingRange {
      // Move the previous invalidation into the newest coordinate space, then
      // union it with this edit (including multiple edits during composition).
      let oldEnd = NSMaxRange(editedRange) - delta
      func movedStart(_ offset: Int) -> Int {
        if offset <= editedRange.location { return offset }
        return offset >= oldEnd ? offset + delta : editedRange.location
      }
      func movedEnd(_ offset: Int) -> Int {
        if offset < editedRange.location { return offset }
        return offset > oldEnd ? offset + delta : NSMaxRange(editedRange)
      }
      let start = min(movedStart(old.location), editedRange.location)
      let end = max(movedEnd(NSMaxRange(old)), NSMaxRange(editedRange))
      pendingRange = NSRange(location: start, length: end - start)
    } else {
      pendingRange = editedRange
    }
    pendingDelta += delta
    schedule()
  }

  /// Also called after selection changes so a committed/reconverted IME session
  /// with no further character edit can release its pending decoration.
  func schedule() {
    guard reset || pendingRange != nil else { return }
    work?.cancel()
    work = Task { @MainActor [weak self] in
      do { try await Task.sleep(for: .milliseconds(30)) } catch { return }
      self?.flush()
    }
  }

  func flush() {
    guard let view, !isApplying, view.markedTextRange == nil,
      reset || pendingRange != nil
    else { return }
    work?.cancel()
    work = nil
    let storage = view.textStorage
    let update: MarkdownHighlightUpdate
    if reset {
      parser = MarkdownHighlightParser()
      update = parser.update(storage.string as NSString)
    } else {
      update = parser.update(
        storage.string as NSString, editedRange: pendingRange, changeInLength: pendingDelta)
    }
    pendingRange = nil
    pendingDelta = 0
    reset = false

    let selection = view.selectedRange
    let offset = view.contentOffset
    isApplying = true
    let undo = view.undoManager
    let undoWasEnabled = undo?.isUndoRegistrationEnabled == true
    if undoWasEnabled { undo?.disableUndoRegistration() }
    storage.beginEditing()
    // Only these attributes belong to the highlighter; leave paragraph/input
    // attributes and UIKit's own annotations alone.
    for key: NSAttributedString.Key in [
      .font, .foregroundColor, .backgroundColor, .strikethroughStyle,
    ] {
      storage.removeAttribute(key, range: update.range)
    }
    storage.addAttributes(
      [.font: currentBaseFont, .foregroundColor: UIColor.label], range: update.range)
    if enabled {
      for span in update.spans { apply(span, to: storage) }
      // Code takes precedence even when surrounded by emphasis in source.
      for span in update.spans where span.style == .inlineCode {
        apply(span, to: storage)
        storage.removeAttribute(.strikethroughStyle, range: span.range)
      }
    }
    storage.endEditing()
    view.typingAttributes = [.font: currentBaseFont, .foregroundColor: UIColor.label]
    if view.selectedRange != selection { view.selectedRange = selection }
    // Resolve attribute layout now so it cannot later scroll the caret into view.
    view.layoutIfNeeded()
    if view.contentOffset != offset { view.setContentOffset(offset, animated: false) }
    if undoWasEnabled { undo?.enableUndoRegistration() }
    isApplying = false
  }

  private func apply(_ span: MarkdownSpan, to storage: NSTextStorage) {
    var attributes: [NSAttributedString.Key: Any] = [:]
    switch span.style {
    case .heading(let level):
      // Keep line metrics stable while distinguishing all six levels by weight.
      let weights: [UIFont.Weight] = [.black, .heavy, .bold, .semibold, .medium, .regular]
      attributes[.font] = UIFont.monospacedSystemFont(ofSize: fontSize, weight: weights[level - 1])
      attributes[.foregroundColor] = Self.headingColor
    case .bold, .italic:
      storage.enumerateAttribute(.font, in: span.range) { value, range, _ in
        let font = value as? UIFont ?? currentBaseFont
        var traits = font.fontDescriptor.symbolicTraits
        traits.insert(span.style == .bold ? .traitBold : .traitItalic)
        if let descriptor = font.fontDescriptor.withSymbolicTraits(traits) {
          storage.addAttribute(
            .font, value: UIFont(descriptor: descriptor, size: font.pointSize), range: range)
        }
      }
    case .strikethrough:
      attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
    case .linkText: attributes[.foregroundColor] = UIColor.systemBlue
    case .linkURL: attributes[.foregroundColor] = UIColor.systemTeal
    case .listMarker: attributes[.foregroundColor] = UIColor.systemIndigo
    case .checkbox(let checked):
      attributes[.foregroundColor] = checked ? UIColor.systemGreen : UIColor.systemOrange
    case .inlineCode:
      attributes = [
        .font: currentBaseFont, .foregroundColor: UIColor.systemPurple,
        .backgroundColor: UIColor.tertiarySystemFill,
      ]
    case .codeBlock:
      attributes = [
        .font: currentBaseFont, .foregroundColor: UIColor.secondaryLabel,
        .backgroundColor: UIColor.secondarySystemBackground,
      ]
    case .fence:
      attributes = [.font: currentBaseFont, .foregroundColor: UIColor.secondaryLabel]
    case .quoteMarker: attributes[.foregroundColor] = UIColor.systemGray
    case .quoteText: attributes[.foregroundColor] = UIColor.secondaryLabel
    }
    if !attributes.isEmpty { storage.addAttributes(attributes, range: span.range) }
  }
}
