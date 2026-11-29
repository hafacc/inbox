import Foundation

/// the device's recent searches (`shared/src/recent-searches.ts`).
public enum RecentSearches {
  /// how many recent searches a device keeps.
  public static let limit = 8

  private static func sameSearch(_ left: String, _ right: String) -> Bool {
    JavaScriptText.trim(left).lowercased() == JavaScriptText.trim(right).lowercased()
  }

  /// the recent searches, newest first, after running `query`.
  ///
  /// Trimmed, put first in the spelling just used, any earlier spelling of it (ignoring case)
  /// dropped, and the oldest past ``limit`` let go. A blank query changes nothing.
  public static func addRecentSearch(_ recent: [String], query: String) -> [String] {
    let trimmed = JavaScriptText.trim(query)
    if trimmed.isEmpty {
      return recent
    } else {
      return Array(
        ([trimmed] + recent.filter { entry in !sameSearch(entry, trimmed) }).prefix(limit))
    }
  }

  /// the recent searches without `query` (ignoring case).
  public static func removeRecentSearch(_ recent: [String], query: String) -> [String] {
    recent.filter { entry in !sameSearch(entry, query) }
  }
}
