import Foundation

/// one token of CSS text, with where it sits (scalar offsets into the text).
struct CssToken: Sendable, Hashable {
  /// what a token is.
  enum Kind: Sendable, Hashable {
    case whitespace
    case ident
    /// a name followed by `(`; the token covers both.
    case function
    case atKeyword
    case hash
    case string
    case url
    case number
    case percentage
    case dimension
    case delim
    case comma
    case colon
    case semicolon
    case openParen
    case closeParen
    case openBracket
    case closeBracket
    case openBrace
    case closeBrace
  }

  /// what the token is.
  let kind: Kind
  /// its name (ident, function, at-keyword, hash), unit (dimension) or character (delim).
  let text: String
  /// its number (number, percentage, dimension).
  let number: Double
  /// first scalar of the token.
  let start: Int
  /// scalar just past the token.
  let end: Int
}

/// a CSS component value: a token, a function with its arguments, or a bracketed block.
indirect enum CssComponent: Sendable, Hashable {
  case token(CssToken)
  case function(name: String, arguments: [CssComponent], start: Int, end: Int)
  case block(open: CssToken, items: [CssComponent], end: Int)

  /// first scalar of the component.
  var start: Int {
    switch self {
    case .token(let token): token.start
    case .function(_, _, let start, _): start
    case .block(let open, _, _): open.start
    }
  }

  /// scalar just past the component.
  var end: Int {
    switch self {
    case .token(let token): token.end
    case .function(_, _, _, let end): end
    case .block(_, _, let end): end
    }
  }

  /// whether the component is whitespace.
  var isWhitespace: Bool {
    if case .token(let token) = self { token.kind == .whitespace } else { false }
  }
}

/// one declaration: `property: value [!important]`.
struct CssDeclaration: Sendable, Hashable {
  /// the property name as written.
  let property: String
  /// the value's components, without `!important` or the whitespace around them.
  let value: [CssComponent]
  /// whether it is `!important`.
  let important: Bool
  /// the value's text, as written.
  let valueText: String
}

/// a rule of a style sheet.
indirect enum CssRule: Sendable, Hashable {
  /// a style rule: its selector text and declarations.
  case style(prelude: String, declarations: [CssDeclaration])
  /// an at-rule: its name (lower-case), prelude text, and the rules or declarations in its block.
  case atRule(name: String, prelude: String, rules: [CssRule], declarations: [CssDeclaration])
}

/// a hand-written CSS reader, as much as dark mail needs: tokens, rules, `@media` blocks and
/// declarations, each keeping where it sits so colors can be replaced in the text as written.
struct CssSyntax {
  /// the text's scalars.
  let scalars: [Unicode.Scalar]
  /// the text's tokens, comments left out.
  let tokens: [CssToken]

  /// read CSS text into tokens.
  init(_ text: String) {
    scalars = Array(text.unicodeScalars)
    var tokenizer = CssTokenizer(scalars)
    tokens = tokenizer.run()
  }

  /// the text between two scalar offsets.
  func text(_ start: Int, _ end: Int) -> String {
    String(String.UnicodeScalarView(scalars[max(0, start)..<min(end, scalars.count)]))
  }

  /// the text of components, as written, trimmed.
  func text(of components: [CssComponent]) -> String {
    if let first = components.first, let last = components.last {
      return JavaScriptText.trim(text(first.start, last.end))
    } else {
      return ""
    }
  }

  /// the text with each range replaced, ranges given as (start, end, replacement) not overlapping.
  func replacing(_ replacements: [(start: Int, end: Int, text: String)]) -> String {
    var out = String.UnicodeScalarView()
    var position = 0
    for replacement in replacements.sorted(by: { left, right in left.start < right.start }) {
      out.append(contentsOf: scalars[position..<replacement.start])
      out.append(contentsOf: replacement.text.unicodeScalars)
      position = replacement.end
    }
    out.append(contentsOf: scalars[position...])
    return String(out)
  }

  /// the whole text as component values.
  func components() -> [CssComponent] {
    var index = 0
    return components(&index, until: nil)
  }

  private func components(_ index: inout Int, until closing: CssToken.Kind?) -> [CssComponent] {
    var items: [CssComponent] = []
    while index < tokens.count {
      let token = tokens[index]
      if let closing, token.kind == closing { return items }
      items.append(component(&index))
    }
    return items
  }

  /// one component starting at `index`, which ends past it.
  private func component(_ index: inout Int) -> CssComponent {
    let token = tokens[index]
    index += 1
    let closing: CssToken.Kind? =
      switch token.kind {
      case .function, .openParen: .closeParen
      case .openBracket: .closeBracket
      case .openBrace: .closeBrace
      default: nil
      }
    guard let closing else { return .token(token) }
    let inner = components(&index, until: closing)
    var end = inner.last?.end ?? token.end
    if index < tokens.count {
      end = tokens[index].end
      index += 1
    }
    if token.kind == .function {
      return .function(name: token.text, arguments: inner, start: token.start, end: end)
    } else {
      return .block(open: token, items: inner, end: end)
    }
  }

  /// the text read as a style sheet.
  func styleSheet() -> [CssRule] {
    rules(components())
  }

  /// components read as a list of rules.
  func rules(_ items: [CssComponent]) -> [CssRule] {
    var rules: [CssRule] = []
    var prelude: [CssComponent] = []
    var atName: String?
    for item in items {
      if case .token(let token) = item, token.kind == .atKeyword, prelude.isEmpty, atName == nil {
        atName = token.text.lowercased()
      } else if case .block(let open, let inner, _) = item, open.kind == .openBrace {
        if let name = atName {
          let nested = inner.contains { component in
            if case .block(let open, _, _) = component { open.kind == .openBrace } else { false }
          }
          rules.append(
            .atRule(
              name: name, prelude: text(of: prelude), rules: nested ? self.rules(inner) : [],
              declarations: nested ? [] : declarations(inner)))
        } else {
          rules.append(.style(prelude: text(of: prelude), declarations: declarations(inner)))
        }
        prelude = []
        atName = nil
      } else if case .token(let token) = item, token.kind == .semicolon, atName != nil {
        prelude = []
        atName = nil
      } else if !(prelude.isEmpty && item.isWhitespace) {
        prelude.append(item)
      }
    }
    return rules
  }

  /// the whole text read as a declaration list (a `style` attribute).
  func declarationList() -> [CssDeclaration] {
    declarations(components())
  }

  /// components read as declarations, split at top-level semicolons.
  func declarations(_ items: [CssComponent]) -> [CssDeclaration] {
    var found: [CssDeclaration] = []
    var current: [CssComponent] = []
    func finish() {
      if let declaration = declaration(current) { found.append(declaration) }
      current = []
    }
    for item in items {
      if case .token(let token) = item, token.kind == .semicolon {
        finish()
      } else {
        current.append(item)
      }
    }
    finish()
    return found
  }

  private func declaration(_ items: [CssComponent]) -> CssDeclaration? {
    let meaningful = items.drop { item in item.isWhitespace }
    guard case .token(let name)? = meaningful.first, name.kind == .ident else { return nil }
    var rest = meaningful.dropFirst().drop { item in item.isWhitespace }
    guard case .token(let colon)? = rest.first, colon.kind == .colon else { return nil }
    rest = rest.dropFirst()
    var value = Array(rest)
    // a nested rule isn't a declaration.
    if value.contains(where: { item in
      if case .block(let open, _, _) = item { open.kind == .openBrace } else { false }
    }) {
      return nil
    }
    while value.last?.isWhitespace == true { value.removeLast() }
    var important = false
    if case .token(let word)? = value.last, word.kind == .ident,
      word.text.lowercased() == "important"
    {
      var probe = Array(value.dropLast())
      while probe.last?.isWhitespace == true { probe.removeLast() }
      if case .token(let bang)? = probe.last, bang.kind == .delim, bang.text == "!" {
        important = true
        value = Array(probe.dropLast())
      }
    }
    while value.last?.isWhitespace == true { value.removeLast() }
    while value.first?.isWhitespace == true { value.removeFirst() }
    return CssDeclaration(
      property: name.text, value: value, important: important, valueText: text(of: value))
  }

  /// text split at top-level commas (outside brackets and strings), each piece trimmed.
  static func splitList(_ text: String) -> [String] {
    var pieces: [String] = []
    var current = String.UnicodeScalarView()
    var depth = 0
    var quote: Unicode.Scalar?
    var escaped = false
    for scalar in text.unicodeScalars {
      if escaped {
        escaped = false
      } else if scalar == "\\" {
        escaped = true
      } else if let open = quote {
        if scalar == open { quote = nil }
      } else if scalar == "\"" || scalar == "'" {
        quote = scalar
      } else if scalar == "(" || scalar == "[" {
        depth += 1
      } else if scalar == ")" || scalar == "]" {
        depth = max(0, depth - 1)
      } else if scalar == "," && depth == 0 {
        pieces.append(JavaScriptText.trim(String(current)))
        current = String.UnicodeScalarView()
        continue
      }
      current.append(scalar)
    }
    pieces.append(JavaScriptText.trim(String(current)))
    return pieces.filter { piece in !piece.isEmpty }
  }
}

/// CSS Syntax tokenizing, simplified: comments dropped, escapes kept as written.
private struct CssTokenizer {
  let scalars: [Unicode.Scalar]
  var position = 0
  var tokens: [CssToken] = []

  init(_ scalars: [Unicode.Scalar]) {
    self.scalars = scalars
  }

  private func peek(_ offset: Int = 0) -> Unicode.Scalar? {
    let index = position + offset
    return index < scalars.count ? scalars[index] : nil
  }

  private static func isNameStart(_ scalar: Unicode.Scalar?) -> Bool {
    if let scalar {
      return ("a"..."z").contains(scalar) || ("A"..."Z").contains(scalar) || scalar == "_"
        || scalar.value >= 0x80
    } else {
      return false
    }
  }

  private static func isName(_ scalar: Unicode.Scalar?) -> Bool {
    if let scalar {
      return isNameStart(scalar) || ("0"..."9").contains(scalar) || scalar == "-"
    } else {
      return false
    }
  }

  private static func isDigit(_ scalar: Unicode.Scalar?) -> Bool {
    if let scalar {
      return ("0"..."9").contains(scalar)
    } else {
      return false
    }
  }

  private static func isSpace(_ scalar: Unicode.Scalar?) -> Bool {
    if let scalar {
      return scalar == " " || scalar == "\t" || scalar == "\n" || scalar == "\r"
        || scalar == "\u{0C}"
    } else {
      return false
    }
  }

  private func startsIdent(_ offset: Int = 0) -> Bool {
    let first = peek(offset)
    if first == "-" {
      return Self.isNameStart(peek(offset + 1)) || peek(offset + 1) == "-"
        || (peek(offset + 1) == "\\" && peek(offset + 2) != "\n")
    } else if first == "\\" {
      return peek(offset + 1) != "\n" && peek(offset + 1) != nil
    } else {
      return Self.isNameStart(first)
    }
  }

  private func startsNumber() -> Bool {
    let first = peek()
    if first == "+" || first == "-" {
      return Self.isDigit(peek(1)) || (peek(1) == "." && Self.isDigit(peek(2)))
    } else if first == "." {
      return Self.isDigit(peek(1))
    } else {
      return Self.isDigit(first)
    }
  }

  private mutating func readName() -> String {
    var name = String.UnicodeScalarView()
    while let scalar = peek() {
      if Self.isName(scalar) {
        name.append(scalar)
        position += 1
      } else if scalar == "\\", let next = peek(1), next != "\n" {
        name.append(next)
        position += 2
      } else {
        break
      }
    }
    return String(name)
  }

  private mutating func readNumber() -> Double {
    let start = position
    if peek() == "+" || peek() == "-" { position += 1 }
    while Self.isDigit(peek()) { position += 1 }
    if peek() == ".", Self.isDigit(peek(1)) {
      position += 1
      while Self.isDigit(peek()) { position += 1 }
    }
    if peek() == "e" || peek() == "E" {
      let signed = peek(1) == "+" || peek(1) == "-"
      if Self.isDigit(peek(signed ? 2 : 1)) {
        position += signed ? 2 : 1
        while Self.isDigit(peek()) { position += 1 }
      }
    }
    return Double(String(String.UnicodeScalarView(scalars[start..<position]))) ?? 0
  }

  private mutating func add(
    _ kind: CssToken.Kind, from start: Int, text: String = "", number: Double = 0
  ) {
    tokens.append(CssToken(kind: kind, text: text, number: number, start: start, end: position))
  }

  mutating func run() -> [CssToken] {
    while let scalar = peek() {
      let start = position
      if scalar == "/" && peek(1) == "*" {
        position += 2
        while position < scalars.count && !(peek() == "*" && peek(1) == "/") { position += 1 }
        position = min(scalars.count, position + 2)
      } else if Self.isSpace(scalar) {
        while Self.isSpace(peek()) { position += 1 }
        add(.whitespace, from: start)
      } else if scalar == "<" && peek(1) == "!" && peek(2) == "-" && peek(3) == "-" {
        // `<!--` and `-->` around a sheet read as nothing.
        position += 4
        add(.whitespace, from: start)
      } else if scalar == "-" && peek(1) == "-" && peek(2) == ">" {
        position += 3
        add(.whitespace, from: start)
      } else if scalar == "\"" || scalar == "'" {
        position += 1
        var value = String.UnicodeScalarView()
        while let next = peek(), next != scalar, next != "\n" {
          if next == "\\", let escaped = peek(1) {
            value.append(escaped)
            position += 2
          } else {
            value.append(next)
            position += 1
          }
        }
        if peek() == scalar { position += 1 }
        add(.string, from: start, text: String(value))
      } else if scalar == "#" && (Self.isName(peek(1)) || peek(1) == "\\") {
        position += 1
        add(.hash, from: start, text: readName())
      } else if startsNumber() {
        let number = readNumber()
        if peek() == "%" {
          position += 1
          add(.percentage, from: start, number: number)
        } else if startsIdent() {
          add(.dimension, from: start, text: readName(), number: number)
        } else {
          add(.number, from: start, number: number)
        }
      } else if startsIdent() {
        let name = readName()
        if peek() == "(" {
          position += 1
          if name.lowercased() == "url" {
            readUrl(from: start)
          } else {
            add(.function, from: start, text: name)
          }
        } else {
          add(.ident, from: start, text: name)
        }
      } else if scalar == "@" && startsIdent(1) {
        position += 1
        add(.atKeyword, from: start, text: readName())
      } else {
        position += 1
        let kind: CssToken.Kind =
          switch scalar {
          case ",": .comma
          case ":": .colon
          case ";": .semicolon
          case "(": .openParen
          case ")": .closeParen
          case "[": .openBracket
          case "]": .closeBracket
          case "{": .openBrace
          case "}": .closeBrace
          default: .delim
          }
        add(kind, from: start, text: String(scalar))
      }
    }
    return tokens
  }

  /// `url(` was read: a quoted URL is a function with a string, an unquoted one a URL token.
  private mutating func readUrl(from start: Int) {
    var probe = position
    while probe < scalars.count && Self.isSpace(scalars[probe]) { probe += 1 }
    if probe < scalars.count && (scalars[probe] == "\"" || scalars[probe] == "'") {
      add(.function, from: start, text: "url")
      return
    }
    var value = String.UnicodeScalarView()
    while let next = peek(), next != ")" {
      if !Self.isSpace(next) { value.append(next) }
      position += 1
    }
    if peek() == ")" { position += 1 }
    add(.url, from: start, text: String(value))
  }
}
