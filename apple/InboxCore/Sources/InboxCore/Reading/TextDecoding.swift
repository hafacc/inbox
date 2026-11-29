import CoreFoundation
import Foundation

/// bytes decoded by the WHATWG Encoding Standard's labels, as web's `TextDecoder` reads them.
enum TextDecoding {
  /// what a label decodes as.
  private enum Decoder {
    case utf8
    case utf16LittleEndian
    case utf16BigEndian
    case windows1252
    case userDefined
    /// a single-byte encoding Core Foundation knows.
    case singleByte(CFStringEncodings)
    /// a multi-byte encoding Core Foundation knows.
    case multiByte(CFStringEncodings)
  }

  private static let labels: [(Decoder, [String])] = [
    (
      .utf8,
      [
        "unicode-1-1-utf-8", "unicode11utf8", "unicode20utf8", "utf-8", "utf8", "x-unicode20utf8",
        // WHATWG's "replacement" labels, which TextDecoder refuses, so web reads them as UTF-8.
        "csiso2022kr", "hz-gb-2312", "iso-2022-cn", "iso-2022-cn-ext", "iso-2022-kr", "replacement",
      ]
    ),
    (.singleByte(.dosRussian), ["866", "cp866", "csibm866", "ibm866"]),
    (
      .singleByte(.isoLatin2),
      [
        "csisolatin2", "iso-8859-2", "iso-ir-101", "iso8859-2", "iso88592", "iso_8859-2",
        "iso_8859-2:1987", "l2", "latin2",
      ]
    ),
    (
      .singleByte(.isoLatin3),
      [
        "csisolatin3", "iso-8859-3", "iso-ir-109", "iso8859-3", "iso88593", "iso_8859-3",
        "iso_8859-3:1988", "l3", "latin3",
      ]
    ),
    (
      .singleByte(.isoLatin4),
      [
        "csisolatin4", "iso-8859-4", "iso-ir-110", "iso8859-4", "iso88594", "iso_8859-4",
        "iso_8859-4:1988", "l4", "latin4",
      ]
    ),
    (
      .singleByte(.isoLatinCyrillic),
      [
        "csisolatincyrillic", "cyrillic", "iso-8859-5", "iso-ir-144", "iso8859-5", "iso88595",
        "iso_8859-5", "iso_8859-5:1988",
      ]
    ),
    (
      .singleByte(.isoLatinArabic),
      [
        "arabic", "asmo-708", "csiso88596e", "csiso88596i", "csisolatinarabic", "ecma-114",
        "iso-8859-6", "iso-8859-6-e", "iso-8859-6-i", "iso-ir-127", "iso8859-6", "iso88596",
        "iso_8859-6", "iso_8859-6:1987",
      ]
    ),
    (
      .singleByte(.isoLatinGreek),
      [
        "csisolatingreek", "ecma-118", "elot_928", "greek", "greek8", "iso-8859-7", "iso-ir-126",
        "iso8859-7", "iso88597", "iso_8859-7", "iso_8859-7:1987", "sun_eu_greek",
      ]
    ),
    (
      .singleByte(.isoLatinHebrew),
      [
        "csiso88598e", "csisolatinhebrew", "hebrew", "iso-8859-8", "iso-8859-8-e", "iso-ir-138",
        "iso8859-8", "iso88598", "iso_8859-8", "iso_8859-8:1988", "visual", "csiso88598i",
        "iso-8859-8-i", "logical",
      ]
    ),
    (
      .singleByte(.isoLatin6),
      ["csisolatin6", "iso-8859-10", "iso-ir-157", "iso8859-10", "iso885910", "l6", "latin6"]
    ),
    (.singleByte(.isoLatin7), ["iso-8859-13", "iso8859-13", "iso885913"]),
    (.singleByte(.isoLatin8), ["iso-8859-14", "iso8859-14", "iso885914"]),
    (
      .singleByte(.isoLatin9),
      ["csisolatin9", "iso-8859-15", "iso8859-15", "iso885915", "iso_8859-15", "l9"]
    ),
    (.singleByte(.isoLatin10), ["iso-8859-16"]),
    (.singleByte(.KOI8_R), ["cskoi8r", "koi", "koi8", "koi8-r", "koi8_r"]),
    (.singleByte(.KOI8_U), ["koi8-ru", "koi8-u"]),
    (
      .singleByte(.dosThai),
      [
        "dos-874", "iso-8859-11", "iso8859-11", "iso885911", "tis-620",
        "windows-874",
      ]
    ),
    (.singleByte(.windowsLatin2), ["cp1250", "windows-1250", "x-cp1250"]),
    (.singleByte(.windowsCyrillic), ["cp1251", "windows-1251", "x-cp1251"]),
    (
      .windows1252,
      [
        "ansi_x3.4-1968", "ascii", "cp1252", "cp819", "csisolatin1", "ibm819", "iso-8859-1",
        "iso-ir-100", "iso8859-1", "iso88591", "iso_8859-1", "iso_8859-1:1987", "l1", "latin1",
        "us-ascii", "windows-1252", "x-cp1252",
      ]
    ),
    (.singleByte(.windowsGreek), ["cp1253", "windows-1253", "x-cp1253"]),
    (
      .singleByte(.windowsLatin5),
      [
        "cp1254", "csisolatin5", "iso-8859-9", "iso-ir-148", "iso8859-9", "iso88599", "iso_8859-9",
        "iso_8859-9:1989", "l5", "latin5", "windows-1254", "x-cp1254",
      ]
    ),
    (.singleByte(.windowsHebrew), ["cp1255", "windows-1255", "x-cp1255"]),
    (.singleByte(.windowsArabic), ["cp1256", "windows-1256", "x-cp1256"]),
    (.singleByte(.windowsBalticRim), ["cp1257", "windows-1257", "x-cp1257"]),
    (.singleByte(.windowsVietnamese), ["cp1258", "windows-1258", "x-cp1258"]),
    (.singleByte(.macCyrillic), ["x-mac-cyrillic", "x-mac-ukrainian"]),
    // WHATWG's GBK decoder is its gb18030 decoder.
    (
      .multiByte(.GB_18030_2000),
      [
        "chinese", "csgb2312", "csiso58gb231280", "gb2312", "gb_2312", "gb_2312-80", "gbk",
        "iso-ir-58", "x-gbk", "gb18030",
      ]
    ),
    (.multiByte(.big5_HKSCS_1999), ["big5", "big5-hkscs", "cn-big5", "csbig5", "x-x-big5"]),
    (.multiByte(.EUC_JP), ["cseucpkdfmtjapanese", "euc-jp", "x-euc-jp"]),
    (.multiByte(.ISO_2022_JP), ["csiso2022jp", "iso-2022-jp"]),
    (
      .multiByte(.dosJapanese),
      [
        "csshiftjis", "ms932", "ms_kanji", "shift-jis", "shift_jis", "sjis", "windows-31j",
        "x-sjis",
      ]
    ),
    (
      .multiByte(.dosKorean),
      [
        "cseuckr", "csksc56011987", "euc-kr", "iso-ir-149", "korean", "ks_c_5601-1987",
        "ks_c_5601-1989", "ksc5601", "ksc_5601", "windows-949",
      ]
    ),
    (.utf16BigEndian, ["unicodefffe", "utf-16be"]),
    (
      .utf16LittleEndian,
      ["csunicode", "iso-10646-ucs-2", "ucs-2", "unicode", "unicodefeff", "utf-16", "utf-16le"]
    ),
    (.userDefined, ["x-user-defined"]),
  ]

  private static let decoderByLabel: [String: Decoder] = {
    var byLabel: [String: Decoder] = [:]
    for (decoder, names) in labels {
      for name in names { byLabel[name] = decoder }
    }
    return byLabel
  }()

  // where windows-1252 differs from Latin-1: bytes 0x80–0x9F. Those it leaves undefined read as
  // the C1 control.
  private static let windows1252HighScalars: [Unicode.Scalar] = Array(
    ("€\u{81}‚ƒ„…†‡ˆ‰Š‹Œ\u{8D}Ž\u{8F}" + "\u{90}‘’“”•–—˜™š›œ\u{9D}žŸ").unicodeScalars)

  /// the character windows-1252 reads for a byte from 0x80 to 0x9F, as WHATWG defines it.
  static func windows1252High(_ byte: UInt8) -> Unicode.Scalar {
    windows1252HighScalars[Int(byte) - 0x80]
  }

  /// decode bytes in the encoding a label names; UTF-8 for a label WHATWG doesn't know.
  static func decode(_ bytes: [UInt8], label: String) -> String {
    let key = label.trimmingCharacters(in: CharacterSet(charactersIn: " \t\n\r\u{0C}")).lowercased()
    switch decoderByLabel[key] ?? .utf8 {
    case .utf8:
      return withoutByteOrderMark(String(decoding: bytes, as: UTF8.self))
    case .utf16LittleEndian:
      return utf16(bytes, bigEndian: false)
    case .utf16BigEndian:
      return utf16(bytes, bigEndian: true)
    case .windows1252:
      return String(
        String.UnicodeScalarView(
          bytes.map { byte in
            (0x80...0x9F).contains(byte) ? windows1252High(byte) : Unicode.Scalar(byte)
          }))
    case .userDefined:
      return String(
        String.UnicodeScalarView(
          bytes.map { byte in
            byte < 0x80 ? Unicode.Scalar(byte) : Unicode.Scalar(0xF780 + UInt32(byte) - 0x80)!
          }))
    case .singleByte(let encoding):
      return singleByte(bytes, encoding)
    case .multiByte(let encoding):
      return foundationString(bytes, encoding) ?? multiByteLossy(bytes, encoding)
    }
  }

  /// whether a byte starts a character of two bytes or more in a multi-byte encoding, as WHATWG's
  /// decoders read it; nil for an encoding read whole or not at all.
  private static func isLeadByte(_ byte: UInt8, _ encoding: CFStringEncodings) -> Bool? {
    switch encoding {
    case .dosJapanese: (0x81...0x9F).contains(byte) || (0xE0...0xFC).contains(byte)
    case .EUC_JP: byte == 0x8E || byte == 0x8F || (0xA1...0xFE).contains(byte)
    case .dosKorean, .big5_HKSCS_1999, .GB_18030_2000: (0x81...0xFE).contains(byte)
    default: nil
    }
  }

  /// multi-byte text with malformed bytes, as WHATWG decodes it.
  ///
  /// one U+FFFD for each bad sequence, a lead byte taking a non-ASCII byte after it into its U+FFFD
  /// and leaving an ASCII one to read on its own. Core Foundation refuses such text as a whole, so
  /// this decodes one character at a time. ISO-2022-JP, whose escapes change how later bytes read,
  /// falls back to UTF-8.
  private static func multiByteLossy(_ bytes: [UInt8], _ encoding: CFStringEncodings) -> String {
    guard isLeadByte(0x81, encoding) != nil else { return String(decoding: bytes, as: UTF8.self) }
    var text = String.UnicodeScalarView()
    var index = 0
    while index < bytes.count {
      let byte = bytes[index]
      if byte < 0x80 {
        text.append(Unicode.Scalar(byte))
        index += 1
      } else if let (piece, length) = character(bytes, at: index, encoding) {
        text.append(contentsOf: piece.unicodeScalars)
        index += length
      } else {
        text.append("\u{FFFD}")
        let takesNext =
          isLeadByte(byte, encoding) == true && index + 1 < bytes.count && bytes[index + 1] >= 0x80
        index += takesNext ? 2 : 1
      }
    }
    return String(text)
  }

  private static func withoutByteOrderMark(_ text: String) -> String {
    if text.unicodeScalars.first == "\u{FEFF}" {
      String(text.unicodeScalars.dropFirst())
    } else {
      text
    }
  }

  private static func utf16(_ bytes: [UInt8], bigEndian: Bool) -> String {
    var units: [UInt16] = []
    units.reserveCapacity(bytes.count / 2 + 1)
    var index = 0
    while index + 1 < bytes.count {
      let first = UInt16(bytes[index])
      let second = UInt16(bytes[index + 1])
      units.append(bigEndian ? first << 8 | second : second << 8 | first)
      index += 2
    }
    // a lone trailing byte is a broken unit.
    if index < bytes.count { units.append(0xDC00) }
    return withoutByteOrderMark(String(decoding: units, as: UTF16.self))
  }

  /// the character of one to four bytes starting at `index`, and how many bytes it takes.
  private static func character(_ bytes: [UInt8], at index: Int, _ encoding: CFStringEncodings)
    -> (String, Int)?
  {
    (1...min(4, bytes.count - index)).lazy.compactMap { length -> (String, Int)? in
      foundationString(Array(bytes[index..<(index + length)]), encoding).map { piece in
        (piece, length)
      }
    }.first
  }

  private static func foundationString(_ bytes: [UInt8], _ encoding: CFStringEncodings) -> String? {
    let native = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(encoding.rawValue))
    return String(bytes: bytes, encoding: String.Encoding(rawValue: native))
  }

  private static func singleByte(_ bytes: [UInt8], _ encoding: CFStringEncodings) -> String {
    if let whole = foundationString(bytes, encoding) {
      return whole
    } else {
      // a byte the encoding leaves undefined reads as U+FFFD.
      return bytes.map { byte in foundationString([byte], encoding) ?? "\u{FFFD}" }.joined()
    }
  }
}
