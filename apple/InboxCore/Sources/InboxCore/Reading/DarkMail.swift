import Foundation

/// the unit of a number in a CSS color function.
public enum ColorArgumentUnit: String, Sendable, Hashable, Codable {
  /// a bare number.
  case number = ""
  /// a percentage.
  case percent = "%"
  /// degrees.
  case deg
  /// turns.
  case turn
  /// radians.
  case rad
  /// gradians.
  case grad
}

/// a number in a CSS color function, as the CSS parser read it.
public struct ColorArgument: Sendable, Hashable, Codable {
  /// the number.
  public let value: Double
  /// its unit: none, `%` or an angle unit.
  public let unit: ColorArgumentUnit

  /// make an argument from a number and its unit.
  public init(value: Double, unit: ColorArgumentUnit) {
    self.value = value
    self.unit = unit
  }
}

/// which way a CSS property's colors are turned in dark mail.
public enum ColorRole: String, Sendable, Hashable, Codable {
  /// text colors, lightened.
  case text
  /// background colors, darkened.
  case background
}

/// one stretch of text in mail, for ``DarkMail/isDarkMail(_:)``: the background behind it and how
/// many characters it has.
public struct TextSample: Sendable, Hashable {
  /// the opaque background behind it, as the mail draws it.
  public let background: Rgba
  /// visible characters.
  public let weight: Int

  /// make a sample from a background and a character count.
  public init(background: Rgba, weight: Int) {
    self.background = background
    self.weight = weight
  }
}

/// what mail says about its own dark design.
public struct ColorSchemeSignals: Sendable, Hashable {
  /// media queries of its `@media` rules.
  public let media: [String]
  /// its `color-scheme` CSS values and `color-scheme`/`supported-color-schemes` meta contents.
  public let colorSchemes: [String]

  /// make signals from media queries and color schemes.
  public init(media: [String], colorSchemes: [String]) {
    self.media = media
    self.colorSchemes = colorSchemes
  }
}

/// dark mode's turning of mail colors (`shared/src/dark-mail.ts`), and the darkening of whole
/// messages built on it (``darkenMessageHtml(_:palette:colorSchemes:plain:)``).
public enum DarkMail {
  /// lowest contrast text may have against what is behind it (WCAG AA for body text).
  public static let minContrast = 4.5

  // luminance below which white text reads better than black: a dark color.
  private static let darkLuminance = 0.179
  // OKLab lightness of a gray at darkLuminance; light colors flip to at most this, dark at least.
  private static let midLightness = cbrt(darkLuminance)
  // steps of halving when searching for a lightness or chroma.
  private static let searchSteps = 24
  // gamut slack for float error.
  private static let gamutEpsilon = 1e-6
  // channels above this read as white (as plain mail's boxes are judged).
  private static let nearWhite = 235.0
  // chroma below which a darkened color still reads as gray.
  private static let grayChroma = 0.02
  // lightness slack when matching a darkened white.
  private static let lightnessSlack = 0.01

  private static let textProperties: Set<String> = [
    "color", "caret-color", "text-decoration", "text-decoration-color", "text-emphasis",
    "text-emphasis-color", "-webkit-text-fill-color", "-webkit-text-stroke",
    "-webkit-text-stroke-color",
  ]
  private static let backgroundProperties: Set<String> = [
    "background", "background-color", "background-image", "box-shadow", "text-shadow",
    "column-rule", "column-rule-color",
  ]
  // whitespace in HTML text, plus the no-break space mail pads with.
  private static let blank: Set<Unicode.Scalar> = [" ", "\t", "\n", "\r", "\u{0C}", "\u{A0}"]

  /// round half up, as JavaScript's `Math.round`.
  static func jsRound(_ value: Double) -> Double {
    (value + 0.5).rounded(.down)
  }

  /// a number as JavaScript writes it: whole numbers without a fraction.
  static func jsNumber(_ value: Double) -> String {
    if let whole = Int64(exactly: value) {
      String(whole)
    } else {
      String(value)
    }
  }

  /// make an opaque color from channels.
  public static func rgb(_ red: Double, _ green: Double, _ blue: Double) -> Rgba {
    Rgba(red: red, green: green, blue: blue, alpha: 1)
  }

  private static func with(_ color: Rgba, alpha: Double) -> Rgba {
    Rgba(red: color.red, green: color.green, blue: color.blue, alpha: alpha)
  }

  /// a CSS named color or `transparent`, or nil for any other word.
  public static func namedColor(_ name: String) -> Rgba? {
    let key = name.lowercased()
    if key == "transparent" { return Rgba(red: 0, green: 0, blue: 0, alpha: 0) }
    if let channels = GeneratedCssColors.channels[key], channels.count == 3 {
      return rgb(Double(channels[0]), Double(channels[1]), Double(channels[2]))
    } else {
      return nil
    }
  }

  /// a hex color from its digits (3, 4, 6 or 8 of them, no `#`), or nil.
  public static func hexColor(_ digits: String) -> Rgba? {
    guard !digits.isEmpty,
      digits.unicodeScalars.allSatisfy({ scalar in scalar.properties.isASCIIHexDigit })
    else {
      return nil
    }
    let characters = Array(digits)
    let full =
      characters.count == 3 || characters.count == 4
      ? characters.flatMap { digit in [digit, digit] } : characters
    if full.count == 6 || full.count == 8 {
      func channel(_ index: Int) -> Double {
        Double(Int(String(full[index * 2..<index * 2 + 2]), radix: 16) ?? 0)
      }
      // alpha to 3 places, as CSS parsers keep it.
      let alpha = full.count == 8 ? jsRound(channel(3) / 255 * 1000) / 1000 : 1
      return Rgba(red: channel(0), green: channel(1), blue: channel(2), alpha: alpha)
    } else {
      return nil
    }
  }

  private static func clamp(_ value: Double, _ low: Double, _ high: Double) -> Double {
    min(high, max(low, value))
  }

  private static func alphaFrom(_ argument: ColorArgument?) -> Double? {
    guard let argument else { return 1 }
    switch argument.unit {
    case .percent: return clamp(argument.value / 100, 0, 1)
    case .number: return clamp(argument.value, 0, 1)
    default: return nil
    }
  }

  private static func degreesFrom(_ argument: ColorArgument) -> Double? {
    switch argument.unit {
    case .number, .deg: argument.value
    case .turn: argument.value * 360
    case .rad: argument.value * 180 / Double.pi
    case .grad: argument.value * 0.9
    case .percent: nil
    }
  }

  private static func hslChannels(_ hue: Double, _ saturation: Double, _ lightness: Double)
    -> [Double]
  {
    let amount = saturation * min(lightness, 1 - lightness)
    func part(_ offset: Double) -> Double {
      let position = fmod(fmod(offset + hue / 30, 12) + 12, 12)
      return lightness - amount * max(-1, min(position - 3, 9 - position, 1))
    }
    return [part(0), part(8), part(4)].map { value in jsRound(clamp(value * 255, 0, 255)) }
  }

  /// a color from a CSS color function (`rgb`, `rgba`, `hsl`, `hsla`) and its numbers in order,
  /// or nil for other functions and arguments that aren't valid.
  public static func functionColor(_ name: String, _ arguments: [ColorArgument]) -> Rgba? {
    let kind = name.lowercased()
    guard arguments.count == 3 || arguments.count == 4 else { return nil }
    let first = arguments[0]
    let second = arguments[1]
    let third = arguments[2]
    guard let alpha = alphaFrom(arguments.count == 4 ? arguments[3] : nil) else { return nil }
    if kind == "rgb" || kind == "rgba" {
      var channels: [Double] = []
      for argument in [first, second, third] {
        switch argument.unit {
        case .percent: channels.append(clamp(argument.value * 2.55, 0, 255))
        case .number: channels.append(clamp(argument.value, 0, 255))
        default: return nil
        }
      }
      let rounded = channels.map(jsRound)
      return Rgba(red: rounded[0], green: rounded[1], blue: rounded[2], alpha: alpha)
    } else if kind == "hsl" || kind == "hsla" {
      if let hue = degreesFrom(first), second.unit == .percent, third.unit == .percent {
        let channels = hslChannels(
          hue, clamp(second.value / 100, 0, 1), clamp(third.value / 100, 0, 1))
        return Rgba(red: channels[0], green: channels[1], blue: channels[2], alpha: alpha)
      } else {
        return nil
      }
    } else {
      return nil
    }
  }

  /// an HTML color attribute (`bgcolor`, `<font color>`).
  ///
  /// a named color, or 6 hex digits with or without `#`, or 3 with it. Nil for anything else, which
  /// browsers' own odd guesses don't make worth following.
  public static func attributeColor(_ value: String) -> Rgba? {
    let trimmed = JavaScriptText.trim(value)
    if trimmed.isEmpty || trimmed.lowercased() == "transparent" { return nil }
    if let named = namedColor(trimmed) { return named }
    let hashed = trimmed.hasPrefix("#")
    let digits = hashed ? String(trimmed.dropFirst()) : trimmed
    if digits.utf16.count == 6 || (hashed && digits.utf16.count == 3) {
      return hexColor(digits)
    } else {
      return nil
    }
  }

  private static func hex2(_ value: Double) -> String {
    String(format: "%02x", Int(jsRound(clamp(value, 0, 255))))
  }

  /// write a color as CSS: `#rrggbb` when opaque, else `rgba(…)`.
  public static func cssColor(_ color: Rgba) -> String {
    if color.alpha >= 1 {
      return "#\(hex2(color.red))\(hex2(color.green))\(hex2(color.blue))"
    } else {
      let alpha = jsRound(color.alpha * 1000) / 1000
      let channels = [color.red, color.green, color.blue].map { channel in
        jsNumber(jsRound(channel))
      }
      return "rgba(\(channels.joined(separator: ", ")), \(jsNumber(alpha)))"
    }
  }

  /// a color drawn over an opaque one: the opaque color that shows.
  public static func composite(_ top: Rgba, _ bottom: Rgba) -> Rgba {
    if top.alpha >= 1 {
      return top
    } else {
      func mix(_ over: Double, _ under: Double) -> Double {
        jsRound(over * top.alpha + under * (1 - top.alpha))
      }
      return rgb(mix(top.red, bottom.red), mix(top.green, bottom.green), mix(top.blue, bottom.blue))
    }
  }

  private static func linear(_ channel: Double) -> Double {
    let value = channel / 255
    return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
  }

  private static func encoded(_ value: Double) -> Double {
    value <= 0.0031308 ? value * 12.92 : 1.055 * pow(value, 1 / 2.4) - 0.055
  }

  /// WCAG relative luminance.
  public static func relativeLuminance(_ color: Rgba) -> Double {
    0.2126 * linear(color.red) + 0.7152 * linear(color.green) + 0.0722 * linear(color.blue)
  }

  /// WCAG contrast ratio between two opaque colors.
  public static func contrast(_ first: Rgba, _ second: Rgba) -> Double {
    let one = relativeLuminance(first)
    let two = relativeLuminance(second)
    return (max(one, two) + 0.05) / (min(one, two) + 0.05)
  }

  private static func isDark(_ color: Rgba) -> Bool {
    relativeLuminance(color) < darkLuminance
  }

  private static func toOklab(_ color: Rgba) -> (Double, Double, Double) {
    let red = linear(color.red)
    let green = linear(color.green)
    let blue = linear(color.blue)
    let long = cbrt(0.4122214708 * red + 0.5363325363 * green + 0.0514459929 * blue)
    let medium = cbrt(0.2119034982 * red + 0.6806995451 * green + 0.1073969566 * blue)
    let short = cbrt(0.0883024619 * red + 0.2817188376 * green + 0.6299787005 * blue)
    return (
      0.2104542553 * long + 0.793617785 * medium - 0.0040720468 * short,
      1.9779984951 * long - 2.428592205 * medium + 0.4505937099 * short,
      0.0259040371 * long + 0.7827717662 * medium - 0.808675766 * short
    )
  }

  private static func linearFromOklab(_ lightness: Double, _ greenRed: Double, _ blueYellow: Double)
    -> [Double]
  {
    let long = pow(lightness + 0.3963377774 * greenRed + 0.2158037573 * blueYellow, 3)
    let medium = pow(lightness - 0.1055613458 * greenRed - 0.0638541728 * blueYellow, 3)
    let short = pow(lightness - 0.0894841775 * greenRed - 1.291485548 * blueYellow, 3)
    return [
      4.0767416621 * long - 3.3077115913 * medium + 0.2309699292 * short,
      -1.2684380046 * long + 2.6097574011 * medium - 0.3413193965 * short,
      -0.0041960863 * long - 0.7034186147 * medium + 1.707614701 * short,
    ]
  }

  private static func inGamut(_ channels: [Double]) -> Bool {
    channels.allSatisfy { channel in channel >= -gamutEpsilon && channel <= 1 + gamutEpsilon }
  }

  /// the sRGB color at an OKLab lightness and hue, with as much of the chroma as fits.
  private static func fit(_ lightness: Double, _ greenRed: Double, _ blueYellow: Double) -> Rgba {
    var scale = 1.0
    if !inGamut(linearFromOklab(lightness, greenRed, blueYellow)) {
      var low = 0.0
      var high = 1.0
      for _ in 0..<searchSteps {
        let middle = (low + high) / 2
        if inGamut(linearFromOklab(lightness, greenRed * middle, blueYellow * middle)) {
          low = middle
        } else {
          high = middle
        }
      }
      scale = low
    }
    let channels = linearFromOklab(lightness, greenRed * scale, blueYellow * scale).map {
      channel in jsRound(encoded(clamp(channel, 0, 1)) * 255)
    }
    return rgb(channels[0], channels[1], channels[2])
  }

  /// a background color for dark mail: a light one flipped to dark, keeping its hue (white
  /// becomes the palette's page color, the lightest grays stay just above it); a dark one as it is.
  public static func darkBackground(_ color: Rgba, _ palette: DarkPalette) -> Rgba {
    if color.alpha == 0 || isDark(color) {
      return color
    } else {
      let (lightness, greenRed, blueYellow) = toOklab(color)
      let floor = toOklab(palette.page).0
      let flipped = min(
        lightness, floor + (1 - lightness) * (midLightness - floor) / (1 - midLightness))
      let scale = lightness > 0 ? flipped / lightness : 0
      return with(fit(flipped, greenRed * scale, blueYellow * scale), alpha: color.alpha)
    }
  }

  /// a text color for dark mail: a dark one flipped to light, keeping its hue (black becomes as
  /// light as the palette's text); a light one as it is.
  public static func lightText(_ color: Rgba, _ palette: DarkPalette) -> Rgba {
    if color.alpha == 0 || !isDark(color) {
      return color
    } else {
      let (lightness, greenRed, blueYellow) = toOklab(color)
      let ceiling = toOklab(palette.text).0
      let flipped = max(lightness, ceiling - lightness * (ceiling - midLightness) / midLightness)
      return with(fit(flipped, greenRed, blueYellow), alpha: color.alpha)
    }
  }

  /// opaque text made readable on an opaque background: as it is when it has ``minContrast``,
  /// else the least lightness change, keeping its hue, that reaches it (lighter on a dark
  /// background, darker on a light one).
  public static func readableText(_ text: Rgba, _ background: Rgba) -> Rgba {
    if contrast(text, background) >= minContrast { return text }
    let (lightness, greenRed, blueYellow) = toOklab(text)
    var near = lightness
    var far = isDark(background) ? 1.0 : 0.0
    for _ in 0..<searchSteps {
      let middle = (near + far) / 2
      if contrast(fit(middle, greenRed, blueYellow), background) >= minContrast {
        far = middle
      } else {
        near = middle
      }
    }
    return fit(far, greenRed, blueYellow)
  }

  /// whether a CSS property's colors are text (lightened) or background (darkened), or neither.
  public static func colorRole(_ property: String) -> ColorRole? {
    let name = property.lowercased()
    if textProperties.contains(name) {
      return .text
    } else if backgroundProperties.contains(name) || name.hasPrefix("border")
      || name.hasPrefix("outline")
    {
      return .background
    } else {
      return nil
    }
  }

  /// a color turned for dark mail by its role, without looking at what is behind it.
  public static func darkColor(_ color: Rgba, _ role: ColorRole, _ palette: DarkPalette) -> Rgba {
    role == .text ? lightText(color, palette) : darkBackground(color, palette)
  }

  private static func squashed(_ text: String) -> String {
    String(
      String.UnicodeScalarView(
        text.lowercased().unicodeScalars.filter { scalar in !JavaScriptText.isWhitespace(scalar) }))
  }

  /// whether a media query (one of a rule's comma-separated list) counts when working out mail's
  /// colors: screen and size queries do, so mobile layouts' colors are covered; print, speech,
  /// negated and color-scheme queries don't.
  public static func mediaApplies(_ query: String) -> Bool {
    let words = JavaScriptText.trim(query).lowercased()
    if words.hasPrefix("not ") || words.hasPrefix("not(") { return false }
    let flat = squashed(words)
    return
      !(flat.contains("print") || flat.contains("speech")
      || flat.contains("prefers-color-scheme"))
  }

  /// whether mail ships its own dark design.
  ///
  /// a `(prefers-color-scheme: dark)` media query, or a color scheme that names `dark`. Such mail
  /// is drawn as its sender designed it.
  public static func hasOwnDarkDesign(_ signals: ColorSchemeSignals) -> Bool {
    func namesDark(_ value: String) -> Bool {
      value.lowercased()
        .split { character in
          character == "," || character.unicodeScalars.allSatisfy(JavaScriptText.isWhitespace)
        }
        .contains("dark")
    }
    return signals.colorSchemes.contains(where: namesDark)
      || signals.media.contains { query in squashed(query).contains("(prefers-color-scheme:dark)") }
  }

  /// whether mail is already dark: more of its text sits on dark backgrounds than on light ones.
  ///
  /// Such mail is drawn as sent.
  public static func isDarkMail(_ samples: [TextSample]) -> Bool {
    var dark = 0
    var light = 0
    for sample in samples {
      if isDark(sample.background) {
        dark += sample.weight
      } else {
        light += sample.weight
      }
    }
    return dark > light
  }

  /// count the characters of a text node that show: all but whitespace.
  public static func visibleLength(_ text: String) -> Int {
    text.unicodeScalars.count { scalar in !blank.contains(scalar) }
  }

  /// whether a background is white or nearly (channels over 235), as plain mail's are.
  public static func isNearWhite(_ color: Rgba) -> Bool {
    color.alpha == 0
      || (color.red > nearWhite && color.green > nearWhite && color.blue > nearWhite)
  }

  /// whether a background is what ``darkBackground(_:_:)`` makes of a near-white one.
  public static func isDarkenedWhite(_ color: Rgba, _ palette: DarkPalette) -> Bool {
    if color.alpha == 0 {
      return true
    } else {
      let (lightness, greenRed, blueYellow) = toOklab(color)
      let lowest = toOklab(darkBackground(rgb(255, 255, 255), palette)).0
      let edge = nearWhite + 1
      let highest = toOklab(darkBackground(rgb(edge, edge, edge), palette)).0
      return hypot(greenRed, blueYellow) < grayChroma && lightness >= lowest - lightnessSlack
        && lightness <= highest + lightnessSlack
    }
  }
}
