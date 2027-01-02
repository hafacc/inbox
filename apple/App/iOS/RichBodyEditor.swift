import CoreText
import InboxCore
import SwiftUI
import UIKit

/// the composer's body field: rich text that markdown typed into it turns into (``RichBodyText``),
/// handed in and out as this app's markdown, as Android's `RichBodyField` does.
///
/// It grows with its text, shows `placeholder` while empty, and takes and gives up the keyboard
/// with `focused`. With `formatBar` it has Bold, Italic and Link above the keyboard; without, a
/// `controller` lets the screen's own row run them, or with `formatMenu` the text's own menu has
/// Format with Bold and Italic. The text's own menu offers a link's Open, Edit and Remove. VoiceOver has Open link, Edit link and Remove link for each link. With
/// `inlineImages`, an inline image (`![alt](cid:id)`) shows as the image drawn from its file's
/// data, no wider than the field; Delete takes it out like a letter.
struct RichBodyEditor: UIViewRepresentable {
  /// the body as this app's markdown.
  @Binding var markdown: String
  /// whether it has the keyboard.
  @Binding var focused: Bool
  /// what it says while empty, and its accessibility label.
  var placeholder = "Message"
  /// the least height it takes.
  var minHeight: CGFloat = 160
  /// whether it can be changed; read-only while the message's send is under way.
  var editable = true
  /// whether a bare web address in the loaded markdown is a link, as a signature's is.
  var bareLinks = false
  /// whether Bold, Italic and Link sit above the keyboard.
  var formatBar = true
  /// whether the text's own menu has Format with Bold and Italic.
  var formatMenu = false
  /// runs the format actions from outside, when given.
  var controller: RichBodyController?
  /// the draft's inline images' data by Content-ID, to show them as images; nil to show their
  /// markdown.
  var inlineImages: [String: Data]?
  /// shows a notice, as when a link can't be opened.
  var onNotice: (String) -> Void = { _ in }

  /// make the text view with the markdown in it.
  func makeUIView(context: Context) -> RichBodyTextView {
    let view = RichBodyTextView()
    view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    view.apply(paper: context.environment.paper)
    view.body.showsImages = inlineImages != nil
    view.setInlineImages(inlineImages ?? [:])
    view.load(markdown: markdown, bareLinks: bareLinks)
    if !formatBar { view.inputAccessoryView = nil }
    view.formatMenu = formatMenu
    controller?.view = view
    return view
  }

  /// bring the text view up to date: colors, placeholder, markdown changed from outside, focus.
  func updateUIView(_ view: RichBodyTextView, context: Context) {
    view.apply(paper: context.environment.paper)
    view.placeholder = placeholder
    view.isEditable = editable
    view.setInlineImages(inlineImages ?? [:])
    // against what the binding last held, not the view's own markdown, which a load may have
    // rewritten (a bare address made a link), so a redraw doesn't load it again.
    if markdown != view.boundMarkdown { view.load(markdown: markdown, bareLinks: bareLinks) }
    view.onChange = { changed in
      if markdown != changed { markdown = changed }
    }
    view.onFocus = { has in
      if focused != has { focused = has }
    }
    view.onNotice = onNotice
    if focused && !view.isFirstResponder {
      Task { @MainActor in
        if view.window != nil { view.becomeFirstResponder() }
      }
    } else if !focused && view.isFirstResponder {
      view.resignFirstResponder()
    }
  }

  /// the proposed width and the height its text takes there.
  func sizeThatFits(_ proposal: ProposedViewSize, uiView: RichBodyTextView, context: Context)
    -> CGSize?
  {
    let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? uiView.bounds.width
    let fitted = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
    return CGSize(width: width, height: max(fitted.height, minHeight))
  }
}

/// the body field's format actions, for a row outside the keyboard to run (the composer's).
@MainActor
final class RichBodyController {
  /// the field, once made.
  fileprivate weak var view: RichBodyTextView?

  /// a controller for the field it is handed to.
  init() {}

  /// turn bold on or off for the selection, or for what is typed next.
  func toggleBold() { view?.toggle(.bold) }

  /// turn italic on or off for the selection, or for what is typed next.
  func toggleItalic() { view?.toggle(.italic) }

  /// open the link dialog for the selection.
  func requestLink() { view?.requestLink() }

  /// put inline images in at the caret, a line apiece, given as each one's alt text and
  /// Content-ID; the caret goes to the start of what followed it.
  func insertImages(_ images: [(alt: String, contentId: String)]) { view?.insertImages(images) }
}

/// the fonts and colors the body draws with: the system font and the theme's paper colors.
struct RichBodyStyle {
  /// body text.
  var text = UIColor.label
  /// list markers.
  var secondary = UIColor.secondaryLabel
  /// links and the caret.
  var accent = UIColor.tintColor
  /// the code background.
  var muted = UIColor.secondarySystemFill
  /// the quote bar.
  var bar = UIColor.separator

  /// how far list items are indented, their marker drawn in that room.
  static let listIndent: CGFloat = 26
  /// how far quoted lines are indented, past the bar.
  static let quoteIndent: CGFloat = 14
  /// how far code lines are indented inside their background.
  static let codeIndent: CGFloat = 10
  /// the quote bar's width.
  static let barWidth: CGFloat = 3

  /// the system font (monospaced for code) at the Dynamic Type size of `style`, slanted for italic.
  static func font(
    _ style: UIFont.TextStyle = .body, weight: UIFont.Weight = .regular, mono: Bool = false,
    italic: Bool = false
  ) -> UIFont {
    let size = UIFontDescriptor.preferredFontDescriptor(withTextStyle: style).pointSize
    let font =
      mono
      ? UIFont.monospacedSystemFont(ofSize: size, weight: weight)
      : UIFont.systemFont(ofSize: size, weight: weight)
    if italic, let slanted = font.fontDescriptor.withSymbolicTraits(.traitItalic) {
      return UIFont(descriptor: slanted, size: size)
    } else {
      return font
    }
  }

  /// the font of a line of `kind` with `marks`.
  func font(_ kind: RichLineKind, _ marks: RichMarks) -> UIFont {
    var style = UIFont.TextStyle.body
    var weight = UIFont.Weight.regular
    if case .heading(let level) = kind {
      style = [.title2, .title3, .headline, .body, .body, .body][min(max(level, 1), 6) - 1]
      weight = .semibold
    }
    if kind == .code || marks.contains(.code) {
      return Self.font(.callout, mono: true)
    }
    if marks.contains(.bold) { weight = .bold }
    return Self.font(style, weight: weight, italic: marks.contains(.italic))
  }

  /// the paragraph style of a line of `kind`.
  func paragraph(_ kind: RichLineKind) -> NSParagraphStyle {
    let style = NSMutableParagraphStyle()
    style.lineSpacing = 2
    switch kind {
    case .bullet, .ordered:
      style.firstLineHeadIndent = Self.listIndent
      style.headIndent = Self.listIndent
    case .quote:
      style.firstLineHeadIndent = Self.quoteIndent
      style.headIndent = Self.quoteIndent
    case .code:
      style.lineSpacing = 0
      style.firstLineHeadIndent = Self.codeIndent
      style.headIndent = Self.codeIndent
      style.tailIndent = -Self.codeIndent
    case .heading:
      style.paragraphSpacingBefore = 4
    case .paragraph:
      break
    }
    return style
  }

  /// the attribute holding an ordered item's number, for its marker.
  static let numberKey = NSAttributedString.Key("inboxRichNumber")

  private static let shownKeys: [NSAttributedString.Key] = [
    .font, .foregroundColor, .paragraphStyle, .strikethroughStyle, .backgroundColor, numberKey,
  ]

  /// how text typed with `semantics` looks.
  func attributes(_ semantics: RichSemantics, number: Int? = nil) -> [NSAttributedString.Key: Any] {
    var attributes: [NSAttributedString.Key: Any] = [
      .font: font(semantics.kind, semantics.marks),
      .foregroundColor: semantics.href != nil && semantics.kind != .code ? accent : text,
      .paragraphStyle: paragraph(semantics.kind),
    ]
    if semantics.marks.contains(.strike) {
      attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
    }
    if semantics.marks.contains(.code) && semantics.kind != .code {
      attributes[.backgroundColor] = muted
    }
    if let number { attributes[Self.numberKey] = number }
    return attributes
  }

  /// give every line of `body` its look, touching only what changed.
  func restyle(_ body: RichBodyText) {
    let storage = body.storage
    var previousNumber: Int?
    storage.beginEditing()
    for line in body.lines() {
      let kind = body.kind(of: line)
      var number: Int?
      if case .ordered(let start) = kind {
        number = start ?? ((previousNumber ?? 0) + 1)
      }
      previousNumber = number
      let full = line.fullRange
      guard full.length > 0 else { continue }
      storage.enumerateAttributes(in: full) { current, range, _ in
        let semantics = RichSemantics(
          kind: kind, marks: RichMarks(rawValue: current[RichBodyText.marksKey] as? Int ?? 0),
          href: current[RichBodyText.hrefKey] as? String)
        let wanted = attributes(semantics, number: number)
        let same = Self.shownKeys.allSatisfy { key in
          switch (current[key], wanted[key]) {
          case (nil, nil): true
          case (let shown as NSObject, let goal as NSObject): shown.isEqual(goal)
          default: false
          }
        }
        if !same {
          for key in Self.shownKeys where wanted[key] == nil {
            storage.removeAttribute(key, range: range)
          }
          storage.addAttributes(wanted, range: range)
        }
      }
    }
    storage.endEditing()
  }
}

/// the body's text view: TextKit 2, its own markdown shortcuts, list markers, quote bars and code
/// backgrounds drawn behind its lines.
final class RichBodyTextView: UITextView {
  /// the rich text in the view's storage.
  private(set) var body: RichBodyText!
  /// the body's markdown as last loaded or changed.
  private(set) var markdown = ""
  /// the markdown last handed in or given out: as loaded, before the editor's own rewriting,
  /// then each change.
  private(set) var boundMarkdown = ""
  /// called with the markdown after each change.
  var onChange: (String) -> Void = { _ in }
  /// called when it gains or loses the keyboard.
  var onFocus: (Bool) -> Void = { _ in }
  /// called with a notice to show, as when a link can't be opened.
  var onNotice: (String) -> Void = { _ in }
  /// whether the text's own menu has Format with Bold and Italic.
  var formatMenu = false
  /// what it says while empty.
  var placeholder = "Message" {
    didSet {
      placeholderLabel.text = placeholder
      accessibilityLabel = placeholder
    }
  }

  private var style = RichBodyStyle()
  private var shownPaper: Paper?
  private let placeholderLabel = UILabel()
  private let fragments = RichFragmentProvider()
  private let watcher = RichBodyTextWatcher()
  private var imageData: [String: Data] = [:]
  // each inline image's picture, made once from its data; nil while its data isn't in.
  private var pictures: [String: UIImage] = [:]

  /// a TextKit 2 text view with no padding of its own.
  init() {
    super.init(frame: .zero, textContainer: nil)
    body = RichBodyText(storage: textStorage)
    isScrollEnabled = false
    backgroundColor = .clear
    textContainerInset = .zero
    textContainer.lineFragmentPadding = 0
    keyboardDismissMode = .interactive
    watcher.view = self
    delegate = watcher
    textLayoutManager?.delegate = fragments
    accessibilityLabel = placeholder
    placeholderLabel.text = placeholder
    placeholderLabel.isAccessibilityElement = false
    placeholderLabel.translatesAutoresizingMaskIntoConstraints = false
    addSubview(placeholderLabel)
    NSLayoutConstraint.activate([
      placeholderLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
      placeholderLabel.topAnchor.constraint(equalTo: topAnchor),
    ])
    inputAccessoryView = makeFormatBar()
    applyStyle()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) is not used")
  }

  /// draws with the colors of `paper`.
  func apply(paper: Paper) {
    guard paper != shownPaper else { return }
    shownPaper = paper
    style.text = UIColor(paper.text)
    style.secondary = UIColor(paper.textSecondary)
    style.accent = UIColor(paper.accent)
    style.muted = UIColor(paper.muted)
    style.bar = UIColor(paper.borderStrong)
    applyStyle()
  }

  private func applyStyle() {
    tintColor = style.accent
    placeholderLabel.font = style.font(.paragraph, [])
    placeholderLabel.textColor = .placeholderText
    fragments.style = style
    inputAccessoryView?.tintColor = style.secondary
    restyle()
  }

  /// replace the text with the composer's `markdown`, the caret at its start.
  func load(markdown: String, bareLinks: Bool = false) {
    body.load(markdown: markdown, bareLinks: bareLinks)
    self.markdown = body.markdown
    boundMarkdown = markdown
    restyle()
    selectedRange = NSRange(location: 0, length: 0)
    refreshTyping()
  }

  private func restyle() {
    style.restyle(body)
    attachImages()
    placeholderLabel.isHidden = textStorage.length > 0
    invalidateIntrinsicContentSize()
  }

  /// draw inline images from `images`, their data by Content-ID.
  func setInlineImages(_ images: [String: Data]) {
    guard Set(images.keys) != Set(imageData.keys) else { return }
    imageData = images
    pictures = pictures.filter { images[$0.key] != nil }
    attachImages()
  }

  // give each image character the attachment that draws its picture (a gray box while its data
  // isn't in), and take attachments off anything else.
  private func attachImages() {
    let whole = NSRange(location: 0, length: textStorage.length)
    var changes: [(NSRange, RichImageAttachment?)] = []
    textStorage.enumerateAttributes(in: whole) { attributes, range, _ in
      let shown = attributes[.attachment] as? RichImageAttachment
      guard let contentId = attributes[RichBodyText.imageKey] as? String else {
        if attributes[.attachment] != nil { changes.append((range, nil)) }
        return
      }
      let picture = picture(contentId)
      guard shown?.contentId != contentId || shown?.picture !== picture else { return }
      for offset in 0..<range.length {
        let attachment = RichImageAttachment(
          contentId: contentId, picture: picture, placeholder: style.muted)
        changes.append((NSRange(location: range.location + offset, length: 1), attachment))
      }
    }
    guard !changes.isEmpty else { return }
    textStorage.beginEditing()
    for (range, attachment) in changes {
      if let attachment {
        textStorage.addAttribute(.attachment, value: attachment, range: range)
      } else {
        textStorage.removeAttribute(.attachment, range: range)
      }
    }
    textStorage.endEditing()
  }

  // the picture of the inline image `contentId`, at most 2048 pixels on its longer side.
  private func picture(_ contentId: String) -> UIImage? {
    if let made = pictures[contentId] { return made }
    guard let data = imageData[contentId], let image = UIImage(data: data) else { return nil }
    let longest = max(image.size.width * image.scale, image.size.height * image.scale)
    let limit: CGFloat = 2048
    var made = image
    if longest > limit {
      let scale = limit / longest
      made =
        image.preparingThumbnail(
          of: CGSize(
            width: image.size.width * image.scale * scale,
            height: image.size.height * image.scale * scale)) ?? image
    }
    pictures[contentId] = made
    return made
  }

  /// VoiceOver's Open link, Edit link and Remove link for each link while it can be changed.
  override var accessibilityCustomActions: [UIAccessibilityCustomAction]? {
    get { isEditable ? linkAccessibilityActions() : [] }
    set {}
  }

  // each link in the text, in order.
  private func links() -> [RichLinkEdit] {
    var found: [RichLinkEdit] = []
    textStorage.enumerateAttribute(
      RichBodyText.hrefKey, in: NSRange(location: 0, length: textStorage.length)
    ) { value, range, _ in
      guard value != nil, let link = body.linkAround(range.location),
        found.last != link
      else { return }
      found.append(link)
    }
    return found
  }

  // VoiceOver's Open link, Edit link and Remove link for each link, naming the link when there
  // are several, as Android's.
  private func linkAccessibilityActions() -> [UIAccessibilityCustomAction] {
    let links = links()
    return links.flatMap { link in
      let name = links.count > 1 ? " \(LinkActions.shownAddress(link.request.href))" : ""
      return linkItems(link).map { item in
        UIAccessibilityCustomAction(name: "\(item.label) link\(name)") { _ in
          item.run()
          return true
        }
      }
    }
  }

  // a link's Open, Edit and Remove, as Android's composer offers them.
  private func linkItems(_ link: RichLinkEdit) -> [ItemAction] {
    [
      ItemAction(id: "open", label: "Open", symbol: "arrow.up.forward.square") {
        [weak self] in self?.openLink(link.request.href)
      },
      ItemAction(id: "edit", label: "Edit", symbol: "pencil") { [weak self] in
        guard let self, self.stillThere(link) else { return }
        self.showLinkDialog(link)
      },
      ItemAction(id: "remove", label: "Remove", symbol: "minus.circle") { [weak self] in
        guard let self, self.stillThere(link) else { return }
        self.removeLink(link)
      },
    ]
  }

  // whether `link` is still where it was: typing since VoiceOver listed it may have moved or
  // changed it.
  private func stillThere(_ link: RichLinkEdit) -> Bool {
    body.linkAround(link.lineStart + link.request.start) == link
  }

  private func refreshTyping() {
    typingAttributes = typing(at: selectedRange.location)
  }

  private func typing(at location: Int) -> [NSAttributedString.Key: Any] {
    let semantics = body.semantics(at: location)
    var attributes = style.attributes(semantics)
    attributes[RichBodyText.lineKey] = semantics.kind.encoded
    if !semantics.marks.isEmpty { attributes[RichBodyText.marksKey] = semantics.marks.rawValue }
    if let href = semantics.href { attributes[RichBodyText.hrefKey] = href }
    return attributes
  }

  fileprivate func willChange(_ range: NSRange, replacement: String) -> Bool {
    body.willChange(range, replacement: replacement)
    return true
  }

  fileprivate func didChange() {
    guard markedTextRange == nil else { return }
    let selection = body.didChange(selection: selectedRange)
    restyle()
    if selection != selectedRange { selectedRange = selection }
    refreshTyping()
    changed()
  }

  private func changed() {
    let now = body.markdown
    if now != markdown {
      markdown = now
      boundMarkdown = now
      onChange(now)
    }
  }

  fileprivate func didChangeSelection() {
    refreshTyping()
  }

  fileprivate func focusChanged(_ has: Bool) {
    onFocus(has)
  }

  /// insert `text` at the selection as a key does, noting the change first: a call from code
  /// doesn't ask the delegate.
  override func insertText(_ text: String) {
    body.willChange(selectedRange, replacement: text)
    super.insertText(text)
  }

  /// delete backward, turning a list item, heading, quote line or code block back into a paragraph
  /// when the caret is at its start.
  override func deleteBackward() {
    if markedTextRange == nil && body.liftLine(selection: selectedRange) {
      restyle()
      refreshTyping()
      changed()
    } else {
      super.deleteBackward()
    }
  }

  private func makeFormatBar() -> UIToolbar {
    let bar = UIToolbar(frame: CGRect(x: 0, y: 0, width: 320, height: 44))
    func button(_ symbol: String, _ label: String, _ action: @escaping () -> Void)
      -> UIBarButtonItem
    {
      let item = UIBarButtonItem(
        image: UIImage(systemName: symbol), primaryAction: UIAction { _ in action() })
      item.accessibilityLabel = label
      return item
    }
    bar.items = [
      button("bold", "Bold") { [weak self] in self?.toggle(.bold) },
      button("italic", "Italic") { [weak self] in self?.toggle(.italic) },
      button("link", "Link") { [weak self] in self?.requestLink() },
      UIBarButtonItem(systemItem: .flexibleSpace),
    ]
    return bar
  }

  /// turn `mark` on or off for the selection, or for what is typed next.
  func toggle(_ mark: RichMarks) {
    body.toggle(mark, selection: selectedRange)
    restyle()
    refreshTyping()
    changed()
  }

  /// open the link dialog as the Link button does.
  func requestLink() {
    if let edit = body.linkEdit(selection: selectedRange) { showLinkDialog(edit) }
  }

  /// put inline images in at the caret, a line apiece, given as each one's alt text and
  /// Content-ID; the caret goes to the start of what followed it.
  func insertImages(_ images: [(alt: String, contentId: String)]) {
    guard !images.isEmpty else { return }
    let caret = body.insertImages(images, at: selectedRange.location)
    restyle()
    selectedRange = NSRange(location: min(caret, textStorage.length), length: 0)
    refreshTyping()
    changed()
  }

  /// turn the link `edit` is for back into plain text.
  func removeLink(_ edit: RichLinkEdit) {
    body.removeLink(edit)
    restyle()
    refreshTyping()
    changed()
  }

  /// save the link dialog for `edit` with `words` and `href`, the caret after the link.
  func saveLink(_ edit: RichLinkEdit, words: String, href: String) {
    let caret = body.saveLink(edit, words: words, href: href)
    restyle()
    selectedRange = NSRange(location: min(caret, textStorage.length), length: 0)
    refreshTyping()
    changed()
  }

  private static let notALink =
    "A link can lead only to a web page (http or https) or an email address (mailto)"

  private func showLinkDialog(_ edit: RichLinkEdit) {
    let request = edit.request
    let asksText = request.mode != .selection
    let alert = UIAlertController(
      title: request.mode == .edit ? "Edit link" : "Add link", message: nil,
      preferredStyle: .alert)
    if asksText {
      alert.addTextField { field in
        field.placeholder = "Text"
        field.text = request.text
        field.accessibilityLabel = "Text"
      }
    }
    alert.addTextField { field in
      field.placeholder = "Address"
      field.text = request.href
      field.keyboardType = .URL
      field.autocapitalizationType = .none
      field.autocorrectionType = .no
      field.accessibilityLabel = "Address"
    }
    let fields = alert.textFields ?? []
    let save = UIAlertAction(title: "Save", style: .default) { [weak self] _ in
      let address = fields.last?.text ?? ""
      guard let self, let href = WebLinks.linkAddress(address) else { return }
      let typed = asksText ? fields.first?.text ?? "" : request.text
      let words = typed.trimmingCharacters(in: .whitespaces).isEmpty ? href : typed
      saveLink(edit, words: words, href: href)
      becomeFirstResponder()
    }
    func check() {
      let address = fields.last?.text ?? ""
      let blank = address.trimmingCharacters(in: .whitespaces).isEmpty
      let valid = WebLinks.linkAddress(address) != nil
      save.isEnabled = !blank && valid
      alert.message = !blank && !valid ? Self.notALink : nil
    }
    for field in fields {
      field.addAction(UIAction { _ in check() }, for: .editingChanged)
    }
    check()
    alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
    alert.addAction(save)
    // return saves, as Android's dialog's Done does.
    alert.preferredAction = save
    var presenter = window?.rootViewController
    while let shown = presenter?.presentedViewController { presenter = shown }
    presenter?.present(alert, animated: true)
  }

  // opens a link that leads to a web or mail address (`WebLinks.safeHref`), as Android's
  // `openWebLink`, with a notice when it can't be opened.
  private func openLink(_ href: String) {
    guard let url = WebLinks.safeHref(href).flatMap(URL.init(string:)) else {
      onNotice("This link can't be opened")
      return
    }
    let notice = onNotice
    Task {
      if await !UIApplication.shared.open(url) { notice("No app opens this link") }
    }
  }

  fileprivate func editMenu(for range: NSRange, suggested: [UIMenuElement]) -> UIMenu {
    var actions: [UIMenuElement] = []
    if let link = body.linkAround(range.location) {
      actions.append(
        UIAction(title: "Open link", image: UIImage(systemName: "arrow.up.forward.square")) {
          [weak self] _ in self?.openLink(link.request.href)
        })
      actions.append(
        UIAction(title: "Edit link", image: UIImage(systemName: "pencil")) { [weak self] _ in
          self?.showLinkDialog(link)
        })
      actions.append(
        UIAction(title: "Remove link", image: UIImage(systemName: "minus.circle")) {
          [weak self] _ in self?.removeLink(link)
        })
    } else if body.linkEdit(selection: range) != nil, range.length > 0 {
      actions.append(
        UIAction(title: "Add link", image: UIImage(systemName: "link")) { [weak self] _ in
          self?.requestLink()
        })
    }
    var children = actions + suggested
    if formatMenu {
      let format = UIMenu(
        title: "Format", image: UIImage(systemName: "bold.italic.underline"),
        children: [
          UIAction(title: "Bold", image: UIImage(systemName: "bold")) { [weak self] _ in
            self?.toggle(.bold)
          },
          UIAction(title: "Italic", image: UIImage(systemName: "italic")) { [weak self] _ in
            self?.toggle(.italic)
          },
        ])
      // where the system puts its own Format: after Cut, Copy and Paste.
      let edit = children.firstIndex { ($0 as? UIMenu)?.identifier == .standardEdit }
      children.insert(format, at: edit.map { $0 + 1 } ?? children.endIndex)
    }
    return UIMenu(children: children)
  }
}

// the text view's delegate, kept apart so the view isn't its own.
private final class RichBodyTextWatcher: NSObject, UITextViewDelegate {
  weak var view: RichBodyTextView?

  func textView(
    _ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String
  ) -> Bool {
    view?.willChange(range, replacement: text) ?? true
  }

  func textViewDidChange(_ textView: UITextView) {
    view?.didChange()
  }

  func textViewDidChangeSelection(_ textView: UITextView) {
    view?.didChangeSelection()
  }

  func textViewDidBeginEditing(_ textView: UITextView) {
    view?.focusChanged(true)
  }

  func textViewDidEndEditing(_ textView: UITextView) {
    view?.focusChanged(false)
  }

  func textView(
    _ textView: UITextView, editMenuForTextIn range: NSRange,
    suggestedActions: [UIMenuElement]
  ) -> UIMenu? {
    view?.editMenu(for: range, suggested: suggestedActions)
  }
}

// an inline image in the body: its picture (a gray box while its data isn't in), scaled down to
// fit the line it sits on.
private final class RichImageAttachment: NSTextAttachment {
  let contentId: String
  let picture: UIImage?

  // the size a gray box takes, as Android's.
  private static let placeholderSize = CGSize(width: 120, height: 90)

  init(contentId: String, picture: UIImage?, placeholder: UIColor) {
    self.contentId = contentId
    self.picture = picture
    super.init(data: nil, ofType: nil)
    image =
      picture
      ?? UIGraphicsImageRenderer(size: Self.placeholderSize).image { context in
        placeholder.setFill()
        UIBezierPath(roundedRect: context.format.bounds, cornerRadius: 8).fill()
      }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) is not used")
  }

  override func attachmentBounds(
    for attributes: [NSAttributedString.Key: Any], location: any NSTextLocation,
    textContainer: NSTextContainer?, proposedLineFragment: CGRect, position: CGPoint
  ) -> CGRect {
    let size = image?.size ?? Self.placeholderSize
    let room = proposedLineFragment.width > 0 ? proposedLineFragment.width : size.width
    let scale = size.width > room ? room / size.width : 1
    return CGRect(x: 0, y: 0, width: size.width * scale, height: size.height * scale)
  }
}

// hands TextKit a layout fragment per line that draws its list marker, quote bar or code
// background.
private final class RichFragmentProvider: NSObject, NSTextLayoutManagerDelegate {
  var style = RichBodyStyle()

  func textLayoutManager(
    _ textLayoutManager: NSTextLayoutManager, textLayoutFragmentFor location: any NSTextLocation,
    in textElement: NSTextElement
  ) -> NSTextLayoutFragment {
    let fragment = RichLayoutFragment(textElement: textElement, range: textElement.elementRange)
    fragment.style = style
    return fragment
  }
}

// one line's layout, drawing what marks its kind behind its text.
private final class RichLayoutFragment: NSTextLayoutFragment {
  var style = RichBodyStyle()

  private var kind: RichLineKind {
    guard let paragraph = textElement as? NSTextParagraph,
      paragraph.attributedString.length > 0
    else { return .paragraph }
    return RichLineKind(
      encoded: paragraph.attributedString.attribute(
        RichBodyText.lineKey, at: 0, effectiveRange: nil) as? String)
  }

  private var number: Int? {
    guard let paragraph = textElement as? NSTextParagraph,
      paragraph.attributedString.length > 0
    else { return nil }
    return paragraph.attributedString.attribute(
      RichBodyStyle.numberKey, at: 0, effectiveRange: nil) as? Int
  }

  private var width: CGFloat {
    textLayoutManager?.textContainer?.size.width ?? layoutFragmentFrame.width
  }

  override var renderingSurfaceBounds: CGRect {
    super.renderingSurfaceBounds.union(
      CGRect(x: -layoutFragmentFrame.minX, y: 0, width: width, height: layoutFragmentFrame.height))
  }

  override func draw(at point: CGPoint, in context: CGContext) {
    let kind = kind
    let height = layoutFragmentFrame.height
    let left = point.x - layoutFragmentFrame.minX
    switch kind {
    case .code:
      context.setFillColor(style.muted.cgColor)
      context.fill(CGRect(x: left, y: point.y, width: width, height: height))
    case .quote:
      context.setFillColor(style.bar.cgColor)
      context.fill(
        CGRect(x: left, y: point.y, width: RichBodyStyle.barWidth, height: height))
    case .bullet, .ordered:
      drawMarker(kind, at: point, left: left, in: context)
    default:
      break
    }
    super.draw(at: point, in: context)
  }

  private func drawMarker(
    _ kind: RichLineKind, at point: CGPoint, left: CGFloat, in context: CGContext
  ) {
    guard let line = textLineFragments.first else { return }
    let marker = kind == .bullet ? "•" : "\(number ?? 1)."
    let shown = NSAttributedString(
      string: marker,
      attributes: [.font: style.font(.paragraph, []), .foregroundColor: style.secondary])
    // right-aligned a gap before the text, as a list's markers are.
    let left = left + RichBodyStyle.listIndent - 8 - shown.size().width
    UIGraphicsPushContext(context)
    shown.draw(at: CGPoint(x: left, y: point.y + line.typographicBounds.minY))
    UIGraphicsPopContext()
  }
}
