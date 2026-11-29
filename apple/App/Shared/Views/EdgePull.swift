import SwiftUI

extension View {
  /// closes on a pull past the scroll view's end, or past its top when `top`.
  ///
  /// As Android's thread does, a round marker with an arrow grows in with the pull, and the arrow
  /// turns over in the accent color once letting go closes, a finger's travel of
  /// `EdgePullToClose.distance` points. A screen that zoomed open leaves the top to the zoom's own
  /// swipe down.
  func edgePullToClose(top: Bool = true, onClose: @escaping () -> Void) -> some View {
    modifier(EdgePullToClose(top: top, onClose: onClose))
  }
}

/// how far a scroll view is pulled past its top (positive) or end (negative), and how tall it is.
private struct Overscroll: Equatable {
  var value: CGFloat
  var height: CGFloat
}

/// closes on a pull past the end, and optionally the top, of the scroll view it wraps.
struct EdgePullToClose: ViewModifier {
  /// the finger's travel past an edge that closes, as Android's `THREAD_PULL_DISTANCE`.
  static let distance: CGFloat = 160

  /// whether a pull past the top closes too.
  var top: Bool
  /// closes the screen.
  var onClose: () -> Void
  @State private var overscroll = Overscroll(value: 0, height: 0)
  @State private var interacting = false
  @Environment(\.paper) private var paper

  // UIKit's rubber band: how far content moves for a finger's `travel` in a view `height` tall.
  private static func stretched(_ travel: CGFloat, height: CGFloat) -> CGFloat {
    height > 0 ? (1 - 1 / (travel * 0.55 / height + 1)) * height : 0
  }

  private var threshold: CGFloat { Self.stretched(Self.distance, height: overscroll.height) }

  private var progress: CGFloat {
    threshold > 0 ? min(1, abs(overscroll.value) / threshold) : 0
  }

  private var armed: Bool { interacting && threshold > 0 && abs(overscroll.value) >= threshold }

  func body(content: Content) -> some View {
    let down = overscroll.value > 0
    content
      .onScrollGeometryChange(for: Overscroll.self) { geometry in
        let pastTop = -(geometry.contentOffset.y + geometry.contentInsets.top)
        let endOffset = max(
          geometry.contentSize.height + geometry.contentInsets.bottom
            - geometry.containerSize.height, -geometry.contentInsets.top)
        let end = geometry.contentOffset.y - endOffset
        return Overscroll(
          value: top && pastTop > 0 ? pastTop : end > 0 ? -end : 0,
          height: geometry.containerSize.height)
      } action: { _, now in
        overscroll = now
      }
      .onScrollPhaseChange { old, new in
        if old == .interacting && new != .interacting && armed { onClose() }
        interacting = new == .interacting
      }
      .overlay(alignment: down ? .top : .bottom) {
        if interacting && overscroll.value != 0 {
          Image(systemName: "arrow.down")
            .font(.system(size: 18, weight: .semibold))
            .foregroundStyle(armed ? paper.accent : paper.textSecondary)
            .rotationEffect(.degrees(armed == down ? 180 : 0))
            .animation(.snappy, value: armed)
            .frame(width: 40, height: 40)
            .background(paper.card, in: Circle())
            .shadow(color: .black.opacity(0.15), radius: 3, y: 1)
            .scaleEffect(0.6 + 0.4 * progress)
            .opacity(progress)
            .offset(y: overscroll.value / 2 - (down ? 20 : -20))
            .accessibilityLabel(armed ? "Release to close" : "")
            .allowsHitTesting(false)
        }
      }
      .sensoryFeedback(trigger: armed) { _, now in now ? .impact(weight: .light) : nil }
  }
}
