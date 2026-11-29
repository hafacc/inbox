import Foundation
import SwiftSoup

/// a color value the cascade can give `color` or `background-color`.
private enum DarkCssValue: Sendable, Hashable {
  case color(Rgba)
  case inherit
  case initial
  case current
}

private enum DarkLonghand: Sendable, Hashable {
  case color
  case backgroundColor
}

private struct DarkDeclaration: Sendable, Hashable {
  let property: DarkLonghand
  let value: DarkCssValue
  let important: Bool
}

/// a selector's specificity as ids, classes and types.
struct CssSpecificity: Sendable, Hashable, Comparable {
  /// id selectors.
  var ids = 0
  /// class, attribute and pseudo-class selectors.
  var classes = 0
  /// type selectors and pseudo-elements.
  var types = 0

  static func < (left: CssSpecificity, right: CssSpecificity) -> Bool {
    (left.ids, left.classes, left.types) < (right.ids, right.classes, right.types)
  }

  static func + (left: CssSpecificity, right: CssSpecificity) -> CssSpecificity {
    CssSpecificity(
      ids: left.ids + right.ids, classes: left.classes + right.classes,
      types: left.types + right.types)
  }
}

private struct DarkRule {
  let selector: String
  let specificity: CssSpecificity
  let order: Int
  let declarations: [DarkDeclaration]
}

private struct DarkCandidate {
  let declaration: DarkDeclaration
  let inline: Bool
  let specificity: CssSpecificity
  let order: Int
}

private enum DarkTextValue {
  case author(Rgba)
  case standard
  case link
}

private struct DarkResolved {
  let text: DarkTextValue
  let ownBackground: Rgba?
  let behindOriginal: Rgba
  let behindFinal: Rgba
}

private struct DarkSheets {
  var rules: [DarkRule] = []
  var media: [String] = []
  var colorSchemes: [String] = []
}

extension DarkMail {
  // pseudo-classes that depend only on the document, so a rule using them can be matched as
  // written.
  private static let structural: Set<String> = [
    "first-child", "last-child", "only-child", "nth-child", "nth-last-child", "first-of-type",
    "last-of-type", "only-of-type", "nth-of-type", "nth-last-of-type", "root", "empty", "not",
  ]
  private static let colorFunctions: Set<String> = ["rgb", "rgba", "hsl", "hsla"]
  private static let angleUnits: Set<String> = ["deg", "turn", "rad", "grad"]
  // elements whose `bgcolor` attribute browsers draw.
  private static let bgcolorTags: Set<String> = [
    "body", "table", "thead", "tbody", "tfoot", "tr", "td", "th",
  ]
  private static let white = Rgba(red: 255, green: 255, blue: 255, alpha: 1)
  // what mail assumes unset text and links look like: browsers' defaults on white.
  private static let defaultText = Rgba(red: 0, green: 0, blue: 0, alpha: 1)
  private static let defaultLink = Rgba(red: 0, green: 0, blue: 238, alpha: 1)
  // elements past which a message isn't resolved element by element: it shows as it is.
  private static let maxDarkenedElements = 20000

  /// the color a CSS component stands for: a hash, a named color or a color function.
  static func componentColor(_ component: CssComponent) -> Rgba? {
    switch component {
    case .token(let token):
      if token.kind == .hash {
        return hexColor(token.text)
      } else if token.kind == .ident {
        return namedColor(token.text)
      } else {
        return nil
      }
    case .function(let name, let arguments, _, _):
      guard colorFunctions.contains(name.lowercased()) else { return nil }
      var values: [ColorArgument] = []
      for argument in arguments {
        guard case .token(let token) = argument else { return nil }
        switch token.kind {
        case .whitespace, .comma: continue
        case .delim where token.text == "/": continue
        case .number: values.append(ColorArgument(value: token.number, unit: .number))
        case .percentage: values.append(ColorArgument(value: token.number, unit: .percent))
        case .dimension where angleUnits.contains(token.text.lowercased()):
          values.append(
            ColorArgument(
              value: token.number, unit: ColorArgumentUnit(rawValue: token.text.lowercased())!))
        default: return nil
        }
      }
      return functionColor(name, values)
    case .block:
      return nil
    }
  }

  private static func keyword(_ component: CssComponent) -> DarkCssValue? {
    guard case .token(let token) = component, token.kind == .ident else { return nil }
    switch token.text.lowercased() {
    case "inherit": return .inherit
    case "initial", "unset", "revert", "revert-layer": return .initial
    case "currentcolor": return .current
    default: return nil
    }
  }

  private static func meaningful(_ value: [CssComponent]) -> [CssComponent] {
    value.filter { component in !component.isWhitespace }
  }

  private static func singleValue(_ value: [CssComponent]) -> DarkCssValue? {
    let parts = meaningful(value)
    guard parts.count == 1 else { return nil }
    if let color = componentColor(parts[0]) {
      return .color(color)
    } else {
      return keyword(parts[0])
    }
  }

  /// the background color a `background` shorthand sets: its color, or transparent when it names
  /// none.
  private static func shorthandBackground(_ value: [CssComponent]) -> DarkCssValue? {
    let parts = meaningful(value)
    if parts.count == 1, let only = keyword(parts[0]), only != .current { return only }
    var found = DarkCssValue.color(Rgba(red: 0, green: 0, blue: 0, alpha: 0))
    for part in parts {
      if let color = componentColor(part) {
        found = .color(color)
      } else if keyword(part) == .current {
        found = .current
      }
    }
    return found
  }

  private static func declarationsOf(_ list: [CssDeclaration], _ signals: inout [String])
    -> [DarkDeclaration]
  {
    var found: [DarkDeclaration] = []
    for declaration in list {
      let property = declaration.property.lowercased()
      if property == "color-scheme" { signals.append(declaration.valueText) }
      if property == "color" || property == "background-color",
        let value = singleValue(declaration.value)
      {
        found.append(
          DarkDeclaration(
            property: property == "color" ? .color : .backgroundColor, value: value,
            important: declaration.important))
      } else if property == "background", let value = shorthandBackground(declaration.value) {
        found.append(
          DarkDeclaration(
            property: .backgroundColor, value: value, important: declaration.important))
      }
    }
    return found
  }

  /// a selector's specificity, and whether it can be matched as written.
  ///
  /// no pseudo-elements, nesting or pseudo-classes other than structural ones. Attribute and
  /// pseudo-class selectors count as classes, pseudo-elements as types, and `:not()` as its most
  /// specific argument.
  static func scanSelector(_ selector: String) -> (specificity: CssSpecificity, matchable: Bool) {
    let scalars = Array(selector.unicodeScalars)
    var index = 0
    var total = CssSpecificity()
    var matchable = true
    func isName(_ scalar: Unicode.Scalar) -> Bool {
      ("a"..."z").contains(scalar) || ("A"..."Z").contains(scalar) || ("0"..."9").contains(scalar)
        || scalar == "-" || scalar == "_" || scalar.value >= 0x80
    }
    func readName() -> String {
      var name = String.UnicodeScalarView()
      while index < scalars.count {
        if isName(scalars[index]) {
          name.append(scalars[index])
          index += 1
        } else if scalars[index] == "\\", index + 1 < scalars.count {
          name.append(scalars[index + 1])
          index += 2
        } else {
          break
        }
      }
      return String(name)
    }
    // the text inside the parentheses at `index`, which ends past the closing one.
    func readParenthesized() -> String {
      guard index < scalars.count, scalars[index] == "(" else { return "" }
      index += 1
      let start = index
      var depth = 1
      while index < scalars.count {
        if scalars[index] == "(" {
          depth += 1
        } else if scalars[index] == ")" {
          depth -= 1
          if depth == 0 { break }
        }
        index += 1
      }
      let inner = String(String.UnicodeScalarView(scalars[start..<min(index, scalars.count)]))
      index = min(scalars.count, index + 1)
      return inner
    }
    while index < scalars.count {
      let scalar = scalars[index]
      if scalar == "#" {
        index += 1
        _ = readName()
        total.ids += 1
      } else if scalar == "." {
        index += 1
        _ = readName()
        total.classes += 1
      } else if scalar == "[" {
        var quote: Unicode.Scalar?
        while index < scalars.count {
          let current = scalars[index]
          index += 1
          if let open = quote {
            if current == open { quote = nil }
          } else if current == "\"" || current == "'" {
            quote = current
          } else if current == "]" {
            break
          }
        }
        total.classes += 1
      } else if scalar == ":" && index + 1 < scalars.count && scalars[index + 1] == ":" {
        index += 2
        _ = readName()
        _ = readParenthesized()
        total.types += 1
        matchable = false
      } else if scalar == ":" {
        index += 1
        let name = readName().lowercased()
        let arguments = readParenthesized()
        if !structural.contains(name) { matchable = false }
        if name == "not" {
          var most = CssSpecificity()
          for argument in CssSyntax.splitList(arguments) {
            let part = scanSelector(argument)
            if !part.matchable { matchable = false }
            if most < part.specificity { most = part.specificity }
          }
          total = total + most
        } else {
          total.classes += 1
        }
      } else if scalar == "&" {
        index += 1
        matchable = false
      } else if scalar == "*" {
        index += 1
      } else if isName(scalar) || scalar == "\\" {
        _ = readName()
        total.types += 1
      } else {
        index += 1
      }
    }
    return (total, matchable)
  }

  private static func collectRules(_ rules: [CssRule], applies: Bool, _ sheets: inout DarkSheets) {
    for rule in rules {
      switch rule {
      case .style(let prelude, let declarations):
        let found = declarationsOf(declarations, &sheets.colorSchemes)
        guard applies else { continue }
        for selector in CssSyntax.splitList(prelude) {
          let scanned = scanSelector(selector)
          guard scanned.matchable else { continue }
          sheets.rules.append(
            DarkRule(
              selector: selector, specificity: scanned.specificity, order: sheets.rules.count,
              declarations: found))
        }
      case .atRule(let name, let prelude, let nested, _):
        guard name == "media" else { continue }
        let queries = CssSyntax.splitList(prelude)
        sheets.media += queries
        collectRules(nested, applies: applies && queries.contains(where: mediaApplies), &sheets)
      }
    }
  }

  /// the candidate the cascade picks: important first, then inline, then specificity, then order.
  private static func winner(_ candidates: [DarkCandidate]) -> DarkCssValue? {
    var best: DarkCandidate?
    for candidate in candidates {
      guard let current = best else {
        best = candidate
        continue
      }
      let byImportance =
        (candidate.declaration.important ? 1 : 0) - (current.declaration.important ? 1 : 0)
      let byInline = (candidate.inline ? 1 : 0) - (current.inline ? 1 : 0)
      let bySpecificity =
        candidate.inline
        ? 0
        : (candidate.specificity == current.specificity
          ? 0 : (current.specificity < candidate.specificity ? 1 : -1))
      let later =
        byImportance > 0
        || (byImportance == 0
          && (byInline > 0
            || (byInline == 0
              && (bySpecificity > 0 || (bySpecificity == 0 && candidate.order >= current.order)))))
      if later { best = candidate }
    }
    return best?.declaration.value
  }

  private static func textOriginal(_ text: DarkTextValue) -> Rgba {
    switch text {
    case .author(let color): color
    case .link: defaultLink
    case .standard: defaultText
    }
  }

  private static func ownTextLength(_ element: Element) -> Int {
    element.getChildNodes().reduce(0) { total, child in
      if let text = child as? TextNode {
        total + visibleLength(text.getWholeText())
      } else {
        total
      }
    }
  }

  /// replacements that turn every color a role covers in some components, without looking
  /// inside a color function.
  private static func turnedColors(
    _ components: [CssComponent], _ role: ColorRole, _ palette: DarkPalette
  ) -> [(start: Int, end: Int, text: String)] {
    var replacements: [(start: Int, end: Int, text: String)] = []
    for component in components {
      if let color = componentColor(component) {
        let turned = darkColor(color, role, palette)
        if cssColor(turned) != cssColor(color) {
          replacements.append((component.start, component.end, cssColor(turned)))
        }
      } else if case .function(_, let arguments, _, _) = component {
        replacements += turnedColors(arguments, role, palette)
      } else if case .block(_, let items, _) = component {
        replacements += turnedColors(items, role, palette)
      }
    }
    return replacements
  }

  private static func turnedDeclarations(
    _ declarations: [CssDeclaration], _ palette: DarkPalette
  ) -> [(start: Int, end: Int, text: String)] {
    declarations.flatMap { declaration in
      colorRole(declaration.property).map { role in
        turnedColors(declaration.value, role, palette)
      } ?? []
    }
  }

  private static func turnedRules(_ rules: [CssRule], _ palette: DarkPalette)
    -> [(start: Int, end: Int, text: String)]
  {
    rules.flatMap { rule in
      switch rule {
      case .style(_, let declarations): turnedDeclarations(declarations, palette)
      case .atRule(_, _, let nested, let declarations):
        turnedRules(nested, palette) + turnedDeclarations(declarations, palette)
      }
    }
  }

  /// sanitized message HTML with its colors turned for dark mode, or as it is when it is already
  /// dark or ships its own dark design (see ``hasOwnDarkDesign(_:)``, ``isDarkMail(_:)``).
  ///
  /// Every color the mail sets (`bgcolor` and `<font color>` attributes, inline styles, `<style>`
  /// rules, `background` shorthands) is worked out per element as the cascade and inheritance
  /// give it. Light backgrounds turn dark and dark text light, keeping hue
  /// (``darkBackground(_:_:)``, ``lightText(_:_:)``), and text is then made to reach
  /// ``minContrast`` on the background actually behind it (``readableText(_:_:)``); both are
  /// written on the element as `!important` inline styles. Colors the mail sets that this can't
  /// place (borders, shadows, gradients, `:hover` rules) are turned by their role alone.
  /// `colorSchemes` are the mail's `color-scheme` meta contents from
  /// ``EmailHtml/cleanMessageHtml(_:cidUrls:cidMissing:)``; when `plain`, the mail's backgrounds
  /// give way to the page, so text is judged on the page.
  ///
  /// ```swift
  /// let shown = DarkMail.darkenMessageHtml(
  ///   clean.html, palette: Themes.darkPalette(theme), colorSchemes: clean.colorSchemes)
  /// ```
  public static func darkenMessageHtml(
    _ cleanHtml: String, palette: DarkPalette, colorSchemes: [String] = [], plain: Bool = false
  ) -> String {
    (try? darken(cleanHtml, palette: palette, colorSchemes: colorSchemes, plain: plain))
      ?? cleanHtml
  }

  private static func darken(
    _ cleanHtml: String, palette: DarkPalette, colorSchemes: [String], plain: Bool
  ) throws -> String {
    let document = try SwiftSoup.parseBodyFragment(cleanHtml)
    document.outputSettings().prettyPrint(pretty: false)
    guard let body = document.body() else { return cleanHtml }
    var sheets = DarkSheets(colorSchemes: colorSchemes)
    var styleSheets: [(Element, CssSyntax, [CssRule])] = []
    for style in try body.getElementsByTag("style") {
      let syntax = CssSyntax(style.data())
      let rules = syntax.styleSheet()
      collectRules(rules, applies: true, &sheets)
      styleSheets.append((style, syntax, rules))
    }
    // a style sheet's text isn't text the mail shows.
    let elements = try body.getAllElements().filter { element in
      element.tagNameNormal() != "style"
    }
    if elements.count > maxDarkenedElements { return cleanHtml }
    var candidates: [ObjectIdentifier: [DarkCandidate]] = [:]
    for element in elements { candidates[ObjectIdentifier(element)] = [] }
    // one query per rule, rather than every element against every rule.
    for rule in sheets.rules {
      guard let matched = try? document.select(rule.selector) else { continue }
      for element in matched {
        let key = ObjectIdentifier(element)
        guard candidates[key] != nil else { continue }
        for declaration in rule.declarations {
          candidates[key]?.append(
            DarkCandidate(
              declaration: declaration, inline: false, specificity: rule.specificity,
              order: rule.order))
        }
      }
    }
    var inlineStyles: [ObjectIdentifier: (CssSyntax, [CssDeclaration])] = [:]
    for element in elements {
      let style = try element.attr("style")
      guard !style.isEmpty else { continue }
      let syntax = CssSyntax(style)
      let declarations = syntax.declarationList()
      let key = ObjectIdentifier(element)
      inlineStyles[key] = (syntax, declarations)
      for (index, declaration) in declarationsOf(declarations, &sheets.colorSchemes).enumerated() {
        candidates[key]?.append(
          DarkCandidate(
            declaration: declaration, inline: true, specificity: CssSpecificity(), order: index))
      }
    }
    if hasOwnDarkDesign(ColorSchemeSignals(media: sheets.media, colorSchemes: sheets.colorSchemes))
    {
      return cleanHtml
    }

    let page = DarkResolved(
      text: .standard, ownBackground: nil, behindOriginal: white, behindFinal: palette.page)
    var resolved: [ObjectIdentifier: DarkResolved] = [:]
    var samples: [TextSample] = []
    var writes: [ObjectIdentifier: (background: Rgba?, text: Rgba?)] = [:]
    for element in elements {
      let key = ObjectIdentifier(element)
      let parent =
        element === body
        ? page : (element.parent().flatMap { node in resolved[ObjectIdentifier(node)] } ?? page)
      let list = candidates[key] ?? []
      let text: DarkTextValue
      switch winner(list.filter { candidate in candidate.declaration.property == .color }) {
      case .color(let color): text = .author(color)
      case .initial: text = .standard
      case .inherit, .current: text = parent.text
      case nil:
        let fontColor =
          element.tagNameNormal() == "font" ? attributeColor(try element.attr("color")) : nil
        if let fontColor {
          text = .author(fontColor)
        } else if element.tagNameNormal() == "a" && element.hasAttr("href") {
          text = .link
        } else {
          text = parent.text
        }
      }
      let background: Rgba?
      switch winner(list.filter { candidate in candidate.declaration.property == .backgroundColor })
      {
      case .color(let color): background = color
      case .current: background = textOriginal(text)
      case .inherit: background = parent.ownBackground
      case .initial: background = nil
      case nil:
        background =
          bgcolorTags.contains(element.tagNameNormal())
          ? attributeColor(try element.attr("bgcolor")) : nil
      }
      let own = background.flatMap { color in color.alpha > 0 ? color : nil }
      let behindOriginal =
        own.map { color in composite(color, parent.behindOriginal) }
        ?? parent.behindOriginal
      let behindFinal =
        own != nil && !plain ? darkBackground(behindOriginal, palette) : parent.behindFinal
      resolved[key] = DarkResolved(
        text: text, ownBackground: own, behindOriginal: behindOriginal, behindFinal: behindFinal)
      let weight = ownTextLength(element)
      var textFinal: Rgba?
      if weight > 0 {
        samples.append(TextSample(background: behindOriginal, weight: weight))
        let base =
          switch text {
          case .standard: palette.text
          case .link: palette.link
          case .author(let color): lightText(composite(color, behindOriginal), palette)
          }
        textFinal = readableText(base, behindFinal)
      }
      let backgroundFinal = own != nil && !plain ? behindFinal : nil
      if backgroundFinal != nil || textFinal != nil {
        writes[key] = (backgroundFinal, textFinal)
      }
    }
    if isDarkMail(samples) { return cleanHtml }

    for (style, syntax, rules) in styleSheets {
      let css = syntax.replacing(turnedRules(rules, palette))
      style.empty()
      try style.appendChild(DataNode(Array(css.utf8), []))
    }
    for element in elements {
      let key = ObjectIdentifier(element)
      var parts: [String] = []
      if let (syntax, declarations) = inlineStyles[key] {
        var turned = syntax.replacing(turnedDeclarations(declarations, palette)).unicodeScalars
        while let last = turned.last, last == ";" || JavaScriptText.isWhitespace(last) {
          turned.removeLast()
        }
        parts.append(JavaScriptText.trim(String(turned)))
      }
      if let background = writes[key]?.background {
        parts.append("background-color:\(cssColor(background))!important")
      }
      if let text = writes[key]?.text { parts.append("color:\(cssColor(text))!important") }
      let style = parts.filter { part in !part.isEmpty }.joined(separator: ";")
      if !style.isEmpty { try element.attr("style", style) }
    }
    return try body.html()
  }
}
