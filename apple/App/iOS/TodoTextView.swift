import InboxCore
import SwiftUI
import UIKit

/// how a todo's text is drawn: its size, color and whether it is struck through (done).
struct TodoTextLook: Equatable {
  /// the text style whose Dynamic Type size the text takes.
  var style = UIFont.TextStyle.subheadline
  /// the text's color.
  var color: Color
  /// whether it is struck through.
  var struck = false
}

/// finds what is under window points in a todo's text view: where in the text, which link.
@MainActor
final class TodoTextLocator {
  /// the text view.
  weak var view: UITextView?
  /// the links' ranges (UTF-16) and where they lead.
  var links: [(range: NSRange, url: URL)] = []

  /// where in the text a press at `point` (window points) landed, nil off the text.
  func caret(atWindow point: CGPoint) -> Int? {
    guard let view, view.window != nil else { return nil }
    let local = view.convert(point, from: nil)
    guard view.bounds.insetBy(dx: -8, dy: -8).contains(local),
      let position = view.closestPosition(to: local)
    else { return nil }
    return view.offset(from: view.beginningOfDocument, to: position)
  }

  /// the link under a press at `point` (window points), nil when there is none.
  func link(atWindow point: CGPoint) -> URL? {
    guard let view, view.window != nil, !links.isEmpty else { return nil }
    let local = view.convert(point, from: nil)
    guard view.bounds.contains(local) else { return nil }
    let layout = view.layoutManager
    let container = view.textContainer
    let inContainer = CGPoint(
      x: local.x - view.textContainerInset.left, y: local.y - view.textContainerInset.top)
    var fraction: CGFloat = 0
    let glyph = layout.glyphIndex(
      for: inContainer, in: container, fractionOfDistanceThroughGlyph: &fraction)
    let glyphRect = layout.boundingRect(
      forGlyphRange: NSRange(location: glyph, length: 1), in: container)
    guard glyphRect.insetBy(dx: -4, dy: -4).contains(inContainer) else { return nil }
    let index = layout.characterIndexForGlyph(at: glyph)
    return links.first { NSLocationInRange(index, $0.range) }?.url
  }
}

/// a todo's text, styled at rest and typed into in place while editing.
///
/// as Android's `TodoText` and `TodoEditor`: styled as latr has it (`StyledText`), and while
/// `editing` the same text typed into in place, the cursor at `caret` (else the end). Return (or the keyboard's Next) calls `onEnter` rather than adding a line: true when it moved
/// on to another todo, false puts the keyboard away; a paste keeps its lines. Known `#tags` for
/// the tag at the cursor are offered on a bar above the keyboard (`suggest`). At rest it takes no
/// touches: the row reads them through `probe`.
struct TodoTextView: UIViewRepresentable {
  /// the text, with latr's style markers.
  var text: String
  /// how it is drawn.
  var look: TodoTextLook
  /// whether its web addresses show as links.
  var links = false
  /// whether it is open to type into.
  var editing = false
  /// where the cursor starts when editing begins; nil for the end.
  var caret: Int?
  /// whether Return starts another todo, so the key says Next rather than Done.
  var continues = false
  /// what the row reads presses through.
  var probe: TodoTextProbe
  /// known tags to offer for a prefix, given the text as typed.
  var suggest: (String, String) -> [String] = { _, _ in [] }
  /// takes a tag picked from the suggestions.
  var onPickTag: (String) -> Void = { _ in }
  /// takes the text as typed.
  var onChange: (String) -> Void = { _ in }
  /// return in the text as typed: true when it moved on to another todo.
  var onEnter: (String) -> Bool = { _ in false }
  /// the editor lost the keyboard.
  var onEndEditing: () -> Void = {}

  /// make the text view.
  func makeUIView(context: Context) -> UITextView {
    let storage = NSTextStorage()
    let layout = TagChipLayoutManager()
    storage.addLayoutManager(layout)
    let container = NSTextContainer(size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
    container.widthTracksTextView = true
    layout.addTextContainer(container)
    let view = UITextView(frame: .zero, textContainer: container)
    view.isScrollEnabled = false
    view.backgroundColor = .clear
    view.textContainerInset = .zero
    view.textContainer.lineFragmentPadding = 0
    view.autocapitalizationType = .sentences
    view.delegate = context.coordinator
    view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    view.adjustsFontForContentSizeCategory = true
    view.accessibilityLabel = "Todo"
    context.coordinator.view = view
    context.coordinator.locator.view = view
    return view
  }

  /// bring the text view up to date: its text and look, and whether it is being typed into.
  func updateUIView(_ view: UITextView, context: Context) {
    let coordinator = context.coordinator
    coordinator.parent = self
    let locator = coordinator.locator
    probe.caretAt = { [weak locator] point in locator?.caret(atWindow: point) }
    probe.linkAt = { [weak locator] point in locator?.link(atWindow: point) }
    let styler = TodoTextStyler(
      look: look, paper: context.environment.paper, tagTones: context.environment.labelTagTones,
      links: links && !editing, hidesMarkers: !editing)
    coordinator.styler = styler
    view.tintColor = UIColor(context.environment.paper.accent)
    view.returnKeyType = continues ? .next : .done
    if view.text != text && view.markedTextRange == nil {
      view.attributedText = styler.styled(text)
    } else {
      styler.restyle(view)
    }
    locator.links = styler.links(text)
    view.typingAttributes = styler.baseAttributes
    view.isEditable = editing
    view.isSelectable = editing
    view.isUserInteractionEnabled = editing
    if editing && !view.isFirstResponder && !coordinator.focusRequested {
      coordinator.focusRequested = true
      let start = min(caret ?? (text as NSString).length, (text as NSString).length)
      Task { @MainActor in
        if view.window != nil, view.becomeFirstResponder() {
          view.selectedRange = NSRange(location: start, length: 0)
        }
      }
    } else if !editing {
      coordinator.focusRequested = false
      if view.isFirstResponder { view.resignFirstResponder() }
    }
  }

  /// the proposed width and the height its text takes there.
  func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
    let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? uiView.bounds.width
    let fitted = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
    return CGSize(width: width, height: fitted.height)
  }

  /// the text view's delegate: typing, Return, the cursor's tag offers, losing the keyboard.
  func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

  /// hears the text view and keeps its tag bar.
  @MainActor
  final class Coordinator: NSObject, UITextViewDelegate {
    /// the view as last drawn.
    var parent: TodoTextView
    /// the text view.
    weak var view: UITextView?
    /// how the text is styled.
    var styler: TodoTextStyler?
    /// whether the keyboard was asked for since editing began.
    var focusRequested = false
    /// what finds the place and link under a press.
    let locator = TodoTextLocator()
    private var tagBar: TagBarView?

    init(parent: TodoTextView) {
      self.parent = parent
    }

    func textView(
      _ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String
    ) -> Bool {
      // a typed Return moves on; a paste keeps its lines.
      guard text == "\n" else { return true }
      if !parent.onEnter(textView.text) { textView.resignFirstResponder() }
      return false
    }

    func textViewDidChange(_ textView: UITextView) {
      if textView.markedTextRange == nil { styler?.restyle(textView) }
      parent.onChange(textView.text)
      offerTags(textView)
    }

    func textViewDidChangeSelection(_ textView: UITextView) {
      offerTags(textView)
    }

    func textViewDidEndEditing(_ textView: UITextView) {
      setTagBar(nil, on: textView)
      parent.onEndEditing()
    }

    // offers the known tags for the tag being typed at the cursor, on a bar above the keyboard.
    private func offerTags(_ textView: UITextView) {
      let selection = textView.selectedRange
      guard textView.isFirstResponder, selection.length == 0,
        let typed = Tags.typingTag(textView.text, caret: selection.location)
      else { return setTagBar(nil, on: textView) }
      let names = parent.suggest(textView.text, typed.prefix)
      setTagBar(names.isEmpty ? nil : names, on: textView)
    }

    private func setTagBar(_ names: [String]?, on textView: UITextView) {
      guard let names, let styler else {
        if textView.inputAccessoryView != nil {
          textView.inputAccessoryView = nil
          textView.reloadInputViews()
        }
        return
      }
      let bar = tagBar ?? TagBarView()
      tagBar = bar
      bar.show(names, styler: styler) { [weak self, weak textView] name in
        guard let self, let textView else { return }
        self.complete(name, in: textView)
      }
      if textView.inputAccessoryView !== bar {
        textView.inputAccessoryView = bar
        textView.reloadInputViews()
      }
    }

    private func complete(_ name: String, in textView: UITextView) {
      let caret = textView.selectedRange.location
      guard let typed = Tags.typingTag(textView.text, caret: caret) else { return }
      let done = Tags.completeTag(textView.text, typed: typed, caret: caret, name: name)
      UISelectionFeedbackGenerator().selectionChanged()
      textView.attributedText = styler?.styled(done.text) ?? NSAttributedString(string: done.text)
      textView.selectedRange = NSRange(location: done.caret, length: 0)
      parent.onChange(done.text)
      parent.onPickTag(name)
      offerTags(textView)
    }
  }
}

/// latr's todo styling in UIKit, as Android's `styledTodoText`.
///
/// the first line in semibold, `*bold*` and `_italic_` spans styled with their markers faded
/// while typing and hidden at rest, `#tags` in their label's tone on a soft tint, and web
/// addresses as links when asked. The text itself is never changed, so a
/// place in it is a place in what is drawn.
@MainActor
struct TodoTextStyler {
  /// how the text is drawn.
  var look: TodoTextLook
  /// the theme.
  var paper: Paper
  /// the tone of the label each tag names, by the tag's key.
  var tagTones: [String: String]
  /// whether web addresses show as links.
  var links: Bool
  /// whether style markers are drawn at no width, as at rest; faded otherwise.
  var hidesMarkers = false

  private static let markerOpacity: CGFloat = 0.45
  private static let chipOpacity: CGFloat = 0.12
  private static let thinSpace = "\u{2009}" as NSString

  /// what text typed anywhere takes on.
  var baseAttributes: [NSAttributedString.Key: Any] {
    [.font: font(weight: .regular), .foregroundColor: UIColor(look.color)]
      .merging(struck, uniquingKeysWith: { first, _ in first })
  }

  private var struck: [NSAttributedString.Key: Any] {
    look.struck ? [.strikethroughStyle: NSUnderlineStyle.single.rawValue] : [:]
  }

  /// the color a tag (without `#`) is drawn in.
  func tagColor(_ name: String) -> UIColor {
    UIColor(tagTones[Tags.tagKey(name)].map(paper.tone) ?? paper.accentStrong)
  }

  /// `text` styled.
  func styled(_ text: String) -> NSAttributedString {
    let result = NSMutableAttributedString(string: text, attributes: baseAttributes)
    apply(text, to: result)
    return result
  }

  /// give the text view's text its look again, keeping its selection.
  func restyle(_ view: UITextView) {
    let storage = view.textStorage
    let selection = view.selectedRange
    storage.beginEditing()
    storage.setAttributes(baseAttributes, range: NSRange(location: 0, length: storage.length))
    apply(storage.string, to: storage)
    storage.endEditing()
    view.selectedRange = selection
  }

  /// the links in `text` and where they lead, when links show.
  func links(_ text: String) -> [(range: NSRange, url: URL)] {
    guard links else { return [] }
    var found: [(range: NSRange, url: URL)] = []
    var offset = 0
    walk(StyledText.styledTree(text), offset: &offset) { node, range, _, _ in
      if case .link(_, let href) = node, let url = URL(string: href) {
        found.append((range, url))
      }
    }
    return found
  }

  private func font(weight: UIFont.Weight, italic: Bool = false) -> UIFont {
    RichBodyStyle.font(look.style, weight: weight, italic: italic)
  }

  private func apply(_ text: String, to result: NSMutableAttributedString) {
    let firstLineEnd = (text as NSString).range(of: "\n").location
    let color = UIColor(look.color)
    var offset = 0
    walk(StyledText.styledTree(text), offset: &offset) { node, range, bold, italic in
      switch node {
      case .marker:
        result.addAttributes(
          hidesMarkers
            ? [.font: UIFont.systemFont(ofSize: 0.01), .foregroundColor: UIColor.clear]
            : [
              .font: font(weight: .regular),
              .foregroundColor: color.withAlphaComponent(Self.markerOpacity),
            ], range: range)
        return
      case .tag(let tag):
        let tagColor = tagColor(String(tag.dropFirst()))
        let pad = Self.thinSpace.size(withAttributes: [.font: font(weight: .semibold)]).width
        result.addAttributes(
          [
            .foregroundColor: tagColor,
            .backgroundColor: tagColor.withAlphaComponent(Self.chipOpacity),
            .tagChipPad: pad,
          ], range: range)
        // a thin space each side of the chip, as Android pads a tag, drawn as kerning so the text
        // stays as typed: after the character before it (or the line's indent when it starts
        // one), and after its last character.
        if range.location > 0, (text as NSString).character(at: range.location - 1) != 10 {
          result.addAttribute(
            .kern, value: pad, range: NSRange(location: range.location - 1, length: 1))
        } else {
          let indent = NSMutableParagraphStyle()
          indent.firstLineHeadIndent = pad
          result.addAttribute(
            .paragraphStyle, value: indent,
            range: (text as NSString).paragraphRange(
              for: NSRange(location: range.location, length: 0)))
        }
        result.addAttribute(
          .kern, value: pad, range: NSRange(location: NSMaxRange(range) - 1, length: 1))
      case .link where links:
        result.addAttributes(
          [
            .foregroundColor: UIColor(paper.accentStrong),
            .underlineStyle: NSUnderlineStyle.single.rawValue,
          ], range: range)
      default:
        break
      }
      // bold in a bold span, else semibold while on the first line.
      let firstCount = max(0, min(range.length, firstLineEnd - range.location))
      let pieces = [
        (NSRange(location: range.location, length: firstCount), true),
        (NSRange(location: range.location + firstCount, length: range.length - firstCount), false),
      ]
      for (piece, onFirstLine) in pieces where piece.length > 0 {
        let weight: UIFont.Weight = bold ? .bold : onFirstLine ? .semibold : .regular
        result.addAttribute(.font, value: font(weight: weight, italic: italic), range: piece)
      }
    }
  }

  // each leaf of `nodes` with its range in the text and whether a bold or italic span holds it.
  private func walk(
    _ nodes: [StyledNode], offset: inout Int, bold: Bool = false, italic: Bool = false,
    _ visit: (StyledNode, NSRange, Bool, Bool) -> Void
  ) {
    for node in nodes {
      switch node {
      case .text(let text), .marker(let text), .tag(let text), .link(let text, _):
        let length = (text as NSString).length
        visit(node, NSRange(location: offset, length: length), bold, italic)
        offset += length
      case .span(let style, let children):
        walk(
          children, offset: &offset, bold: bold || style == .bold,
          italic: italic || style == .italic, visit)
      }
    }
  }
}

extension NSAttributedString.Key {
  /// how far a tag's chip reaches past its text on each side, in points.
  static let tagChipPad = NSAttributedString.Key("cc.hafa.inbox.tagChipPad")
}

/// draws the text's background color (only tags have one) as a rounded chip per line, reaching
/// `tagChipPad` past the text on each side, as Android's `tagChips`.
final class TagChipLayoutManager: NSLayoutManager {
  private static let cornerRadius: CGFloat = 6

  override func fillBackgroundRectArray(
    _ rectArray: UnsafePointer<CGRect>, count rectCount: Int, forCharacterRange charRange: NSRange,
    color: UIColor
  ) {
    let pad =
      charRange.length > 0
      ? textStorage?.attribute(.tagChipPad, at: charRange.location, effectiveRange: nil)
        as? CGFloat : nil
    guard let pad else {
      return super.fillBackgroundRectArray(
        rectArray, count: rectCount, forCharacterRange: charRange, color: color)
    }
    color.setFill()
    for index in 0..<rectCount {
      let rect = rectArray[index]
      UIBezierPath(
        roundedRect: CGRect(
          x: rect.minX - pad, y: rect.minY, width: rect.width + 2 * pad, height: rect.height),
        cornerRadius: Self.cornerRadius
      ).fill()
    }
  }
}

/// a bar on top of the keyboard offering known tags, as latr has it, each in its label's color on
/// a soft tint; a tap completes the tag being typed and keeps the keyboard up.
final class TagBarView: UIInputView {
  private let scroll = UIScrollView()
  private let stack = UIStackView()
  private var pick: (String) -> Void = { _ in }

  /// a bar 48 points tall.
  init() {
    super.init(frame: CGRect(x: 0, y: 0, width: 0, height: 48), inputViewStyle: .default)
    allowsSelfSizing = true
    scroll.showsHorizontalScrollIndicator = false
    scroll.translatesAutoresizingMaskIntoConstraints = false
    stack.axis = .horizontal
    stack.spacing = 4
    stack.alignment = .center
    stack.translatesAutoresizingMaskIntoConstraints = false
    addSubview(scroll)
    scroll.addSubview(stack)
    NSLayoutConstraint.activate([
      heightAnchor.constraint(equalToConstant: 48),
      scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
      scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
      scroll.topAnchor.constraint(equalTo: topAnchor),
      scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
      stack.leadingAnchor.constraint(
        equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 12),
      stack.trailingAnchor.constraint(
        equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -12),
      stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
      stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
      stack.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor),
    ])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { nil }

  /// offer `names`, drawn by `styler`; `onPick` gets the one tapped.
  func show(_ names: [String], styler: TodoTextStyler, onPick: @escaping (String) -> Void) {
    pick = onPick
    backgroundColor = UIColor(styler.paper.raised)
    for view in stack.arrangedSubviews { view.removeFromSuperview() }
    for name in names {
      let color = styler.tagColor(name)
      var config = UIButton.Configuration.plain()
      var title = AttributedString("#\(name)")
      title.font = RichBodyStyle.font(.body)
      title.foregroundColor = color
      config.attributedTitle = title
      config.background.backgroundColor = color.withAlphaComponent(0.12)
      config.background.cornerRadius = 6
      config.contentInsets = NSDirectionalEdgeInsets(top: 2, leading: 6, bottom: 2, trailing: 6)
      let button = UIButton(
        configuration: config,
        primaryAction: UIAction { [weak self] _ in self?.pick(name) })
      button.accessibilityLabel = "Add #\(name)"
      stack.addArrangedSubview(button)
    }
  }
}
