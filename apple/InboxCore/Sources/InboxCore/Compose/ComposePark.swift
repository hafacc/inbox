import Foundation

/// how a parked message started.
public enum ParkKind: String, Sendable, Hashable, Codable {
  /// a new message.
  case new
  /// a reply or reply all.
  case reply
  /// a forward.
  case forward
}

/// parking a message being written on a phone: dragging the full-screen composer's top bar down,
/// or its Minimize button, shrinks it into a strip at the bottom of the screen naming its subject
/// (`shared/src/compose-park.ts`).
public enum ComposePark {
  /// how far the top bar must be dragged down (points) for letting go to park.
  public static let parkDistance: Double = 96
  /// how fast a shorter drag must be moving down when let go (points per second) to park.
  public static let parkVelocity: Double = 800
  /// the strip's height above the screen's bottom inset (points).
  public static let parkStripHeight: Double = 56

  /// the strip's text: the subject, else what the message is.
  public static func parkTitle(_ subject: String, kind: ParkKind) -> String {
    let trimmed = JavaScriptText.trim(subject)
    if !trimmed.isEmpty {
      return trimmed
    } else if kind == .reply {
      return "Reply"
    } else if kind == .forward {
      return "Forward"
    } else {
      return "New message"
    }
  }

  /// whether letting go of the top bar parks the composer, given how far it was dragged down
  /// (`dragged`) and how fast it was moving down then (`velocity`, negative when moving up).
  public static func parksOnRelease(dragged: Double, velocity: Double) -> Bool {
    if dragged <= 0 || velocity <= -parkVelocity {
      return false
    } else {
      return dragged >= parkDistance || velocity >= parkVelocity
    }
  }
}
