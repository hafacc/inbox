import Foundation

/// latr's todo order keys (`shared/src/todos/position.ts`).
///
/// Keys are text over `0-9a-z` compared by code unit, always starting with a 13-digit millisecond
/// time. A written position ends with the todo's id, so no two todos share one and a third row can
/// always go between two others.
public enum TodoPosition {
  private static let alphabet = Array("0123456789abcdefghijklmnopqrstuvwxyz".utf16)
  private static let middle = UInt16(UInt8(ascii: "i"))
  private static let zero = UInt16(UInt8(ascii: "0"))
  private static let timeDigits = 13
  private static let maxTime: Int64 = 9_999_999_999_999

  /// a time as 13 digits, so text order is time order.
  public static func timeKey(_ epoch: Int64) -> String {
    let clamped = min(maxTime, max(0, epoch))
    return String(repeating: "0", count: timeDigits - String(clamped).count) + String(clamped)
  }

  /// a time that may have a fraction as 13 digits, the fraction dropped.
  public static func timeKey(fractional epoch: Double) -> String {
    if !epoch.isFinite {
      return timeKey(0)
    } else {
      return timeKey(Int64(min(Double(maxTime), max(0, epoch.rounded(.down)))))
    }
  }

  /// the time a key starts with.
  public static func keyTime(_ key: String) -> Int64 {
    Int64(JavaScriptText.prefix(key, units: timeDigits)) ?? 0
  }

  /// an id as key text; the ending keeps a key from ending in the lowest character.
  public static func idKey(_ id: String) -> String {
    let kept = id.unicodeScalars.filter { scalar in
      scalar.isASCII && (scalar.properties.isAlphabetic || ("0"..."9").contains(scalar))
    }
    return String(String.UnicodeScalarView(kept)).lowercased() + "z"
  }

  /// a saved position, or nil when it isn't one this build can order by.
  public static func readPosition(_ value: JSONValue?) -> String? {
    if let text = value?.stringValue {
      return isPosition(text) ? text : nil
    } else {
      return nil
    }
  }

  private static func isPosition(_ text: String) -> Bool {
    let units = Array(text.utf16)
    if units.count >= timeDigits {
      for (index, unit) in units.enumerated() {
        let digit = alphabet.firstIndex(of: unit) ?? -1
        if digit < 0 || (index < timeDigits && digit >= 10) { return false }
      }
      return true
    } else {
      return false
    }
  }

  private static func digitOf(_ units: [UInt16], _ index: Int) -> Int {
    index < units.count ? alphabet.firstIndex(of: units[index]) ?? -1 : -1
  }

  private static func character(_ digit: Int) -> [UInt16] {
    alphabet.indices.contains(digit) ? [alphabet[digit]] : []
  }

  // digits only ever move to digits, so the leading time stays a time.
  private static func after(_ rest: ArraySlice<UInt16>) -> [UInt16] {
    let units = Array(rest)
    for index in units.indices {
      let digit = digitOf(units, index)
      let top = digit < 10 ? 9 : alphabet.count - 1
      if digit < top {
        return Array(units[..<index]) + character((digit + top + 1) >> 1)
      }
    }
    return units + [middle]
  }

  /// text that sorts strictly between `lo` and `hi` and is never the start of `hi`.
  ///
  /// Nil when `lo` isn't below `hi`, or `hi` is `lo` followed only by zeros.
  public static func between(_ lo: String, _ hi: String) -> String? {
    guard JavaScriptText.precedes(lo, hi) else { return nil }
    let low = Array(lo.utf16)
    let high = Array(hi.utf16)
    var shared = 0
    while shared < low.count && shared < high.count && low[shared] == high[shared] {
      shared += 1
    }
    if shared == low.count {
      var nonZero = shared
      while nonZero < high.count && high[nonZero] == zero { nonZero += 1 }
      if nonZero == high.count { return nil }
      let digit = digitOf(high, nonZero)
      if digit >= 2 {
        return JavaScriptText.string(high[..<nonZero] + character(digit >> 1))
      } else {
        return JavaScriptText.string(high[..<nonZero] + [zero, middle])
      }
    } else {
      let lowDigit = digitOf(low, shared)
      let highDigit = digitOf(high, shared)
      if highDigit - lowDigit >= 2 {
        return JavaScriptText.string(low[..<shared] + character((lowDigit + highDigit) >> 1))
      } else {
        return JavaScriptText.string(low[...shared] + after(low[(shared + 1)...]))
      }
    }
  }

  /// a position for todo `id` between two keys.
  ///
  /// The time halfway between theirs, or text between them once their times are the same or a
  /// millisecond apart. Ends in the id so no two todos share one.
  public static func positionBetween(_ lo: String, _ hi: String, id: String) -> String? {
    guard JavaScriptText.precedes(lo, hi) else { return nil }
    let low = keyTime(lo)
    let high = keyTime(hi)
    if high - low >= 2 {
      return timeKey((low + high).floorDivided(by: 2)) + idKey(id)
    } else {
      if let middleKey = between(lo, hi) {
        let padding = max(0, timeDigits - middleKey.utf16.count)
        return middleKey + String(repeating: "0", count: padding) + idKey(id)
      } else {
        return nil
      }
    }
  }

  /// a position for todo `id` just above `lo`, within the same millisecond.
  public static func positionAbove(_ lo: String, id: String) -> String? {
    positionBetween(lo, timeKey(keyTime(lo) + 1), id: id)
  }

  /// a position for todo `id` just below `hi`, within the same millisecond.
  public static func positionBelow(_ hi: String, id: String) -> String? {
    positionBetween(timeKey(keyTime(hi)), hi, id: id)
  }
}
