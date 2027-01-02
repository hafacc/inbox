// the question sign-out asks first. Ported from shared/src/sign-out.ts; runs
// shared/testdata/sign-out-fixtures.json.

/// what signing out would lose.
public enum SignOut {
  private static func counted(_ count: Int, _ word: String) -> String {
    "\(count) \(word)\(count == 1 ? "" : "s")"
  }

  /// what signing out would lose, for the question asked first.
  ///
  /// changes (to threads' labels, and to labels and filters) and drafts (saves, sends and deletes)
  /// on this device that haven't reached Gmail. Nil when nothing is waiting, so sign-out goes ahead
  /// at once.
  public static func signOutWarning(changes: Int, drafts: Int) -> String? {
    var parts: [String] = []
    if changes > 0 { parts.append(counted(changes, "change")) }
    if drafts > 0 { parts.append(counted(drafts, "draft")) }
    if parts.isEmpty {
      return nil
    } else {
      let single = parts.count == 1 && changes + drafts == 1
      return "\(parts.joined(separator: " and ")) \(single ? "hasn't" : "haven't") synced yet. "
        + "Signing out deletes \(single ? "it" : "them") from this device."
    }
  }
}
