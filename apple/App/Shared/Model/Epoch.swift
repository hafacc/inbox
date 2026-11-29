import Foundation

extension Date {
  /// this instant as epoch milliseconds, as InboxCore and Firestore count time.
  var epochMs: Int64 { Int64((timeIntervalSince1970 * 1000).rounded()) }

  /// the instant `epochMs` epoch milliseconds name.
  init(epochMs: Int64) {
    self.init(timeIntervalSince1970: TimeInterval(epochMs) / 1000)
  }
}
