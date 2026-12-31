import Foundation

/// where a swipe goes: the thread below the open one, or the one above.
public enum PageStep: String, Sendable, Hashable, Codable {
  /// the thread after the open one.
  case next
  /// the thread before the open one.
  case previous
}

/// swiping an open thread sideways to the thread before or after it in the list
/// (`shared/src/thread-pager.ts`).
///
/// Distances are points.
public enum ThreadPager {
  /// how far in from either screen edge a swipe is left to the system's Back.
  public static let pageEdge = 24.0
  /// the share of the screen's width a swipe crosses before letting go moves to the next thread.
  public static let pageCommitFraction = 0.28
  /// how fast (points per second) a swipe flung in its own direction moves wherever it is let go.
  public static let pageFlingSpeed = 600.0
  /// how far a flung swipe must have come first, so a flick on a tap doesn't move.
  public static let pageFlingDistance = 30.0
  /// how much of the finger's travel the thread follows toward a side with no thread.
  public static let pageResistance = 0.3
  /// how opaque a thread is a whole screen's width from where it rests open, while a swipe moves
  /// it.
  public static let pageFarOpacity = 0.5

  /// whether a swipe starting `position` across a screen `width` wide may move between threads:
  /// not from an edge.
  public static func pageStarts(_ position: Double, width: Double, edge: Double = pageEdge)
    -> Bool
  {
    position >= edge && position <= width - edge
  }

  /// the thread a swipe `dx` from rest (rightward positive) is moving toward: leftward is the next
  /// one.
  public static func pageToward(_ dx: Double) -> PageStep? {
    if dx < 0 {
      .next
    } else if dx > 0 {
      .previous
    } else {
      nil
    }
  }

  /// how far the thread follows a finger `dx` from rest, less toward a side with no thread.
  public static func pageOffset(_ dx: Double, hasPrevious: Bool, hasNext: Bool) -> Double {
    let open: Bool
    switch pageToward(dx) {
    case .next: open = hasNext
    case .previous: open = hasPrevious
    case nil: open = true
    }
    return open ? dx : dx * pageResistance
  }

  /// how opaque a thread is `distance` from where it rests open (either way) on a screen `width`
  /// wide: whole there, fading evenly to `pageFarOpacity` a whole width away and beyond.
  public static func pageOpacity(_ distance: Double, width: Double) -> Double {
    let away = width > 0 ? min(1, abs(distance) / width) : 0
    return 1 - (1 - pageFarOpacity) * away
  }

  /// where a swipe let go `dx` from rest, moving at `velocity` (rightward positive), on a screen
  /// `width` wide goes, or nil when it springs back.
  ///
  /// Flung at `pageFlingSpeed` or faster, it moves when flung its own way once past
  /// `pageFlingDistance` and springs back when flung the other way; slower, it moves once past
  /// `pageCommitFraction` of the width.
  public static func pageStep(
    _ dx: Double, width: Double, velocity: Double, hasPrevious: Bool, hasNext: Bool
  ) -> PageStep? {
    guard let toward = pageToward(dx), toward == .next ? hasNext : hasPrevious else { return nil }
    if abs(velocity) >= pageFlingSpeed {
      return (velocity > 0) == (dx > 0) && abs(dx) >= pageFlingDistance ? toward : nil
    } else {
      return abs(dx) >= width * pageCommitFraction ? toward : nil
    }
  }
}
