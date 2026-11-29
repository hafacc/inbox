import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// a sideways drag on a list row that slides it over its swipe buttons (`SwipeRow`).
///
/// as a UIKit pan, it begins only for a move more across than down, so the list still scrolls, only toward a
/// side the row has buttons for, and not from the screen's leading edge on a pushed screen, so the
/// system's edge swipe still goes back. The list's scroll and the navigation stack's swipe back
/// from the middle of the screen wait for it to fail. Distances are measured toward the row's
/// trailing edge, so right-to-left layouts mirror.
struct RowSwipeRecognizer: UIGestureRecognizerRepresentable {
  /// whether the row swipes at all.
  var enabled: Bool
  /// whether a drag toward the trailing edge, showing the leading buttons, may start.
  var leading: Bool
  /// whether a drag toward the leading edge, showing the trailing buttons, may start.
  var trailing: Bool
  /// follows the drag: how far toward the trailing edge it has come.
  var onChange: (CGFloat) -> Void
  /// ends the drag: how far it came and how fast (points per second), toward the trailing edge;
  /// nil when it was canceled rather than let go.
  var onEnd: ((dx: CGFloat, velocity: CGFloat)?) -> Void

  /// how far from the screen's leading edge a drag is left to the system's swipe back.
  static let backEdge: CGFloat = 24

  /// decides whether the pan begins and what waits for it.
  @MainActor
  final class Coordinator: NSObject, UIGestureRecognizerDelegate {
    /// whether the row swipes at all.
    var enabled = true
    /// whether a drag toward the trailing edge may start.
    var leading = true
    /// whether a drag toward the leading edge may start.
    var trailing = true
    /// where the finger first touched, in the pan's view.
    var touchDown: CGPoint?

    /// notes where each touch starts, before the pan decides anything.
    func gestureRecognizer(
      _ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch
    ) -> Bool {
      if gestureRecognizer.state == .possible {
        touchDown = touch.location(in: gestureRecognizer.view)
      }
      return true
    }

    /// begins for a move more across than down, toward a side with buttons, away from the back
    /// swipe's edge.
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
      guard enabled, let pan = gestureRecognizer as? UIPanGestureRecognizer, let view = pan.view
      else { return false }
      let velocity = pan.velocity(in: view)
      guard abs(velocity.x) > abs(velocity.y) else { return false }
      let rtl = view.effectiveUserInterfaceLayoutDirection == .rightToLeft
      let towardTrailing = rtl ? velocity.x < 0 : velocity.x > 0
      guard towardTrailing ? leading : trailing else { return false }
      if let stack = Self.navigationController(of: view), stack.viewControllers.count > 1,
        let window = view.window
      {
        let start = view.convert(touchDown ?? pan.location(in: view), to: window)
        let fromLeading = rtl ? window.bounds.width - start.x : start.x
        if fromLeading < RowSwipeRecognizer.backEdge { return false }
      }
      return true
    }

    /// makes the list's scroll and the stack's swipe back from the middle wait for this pan.
    func gestureRecognizer(
      _ gestureRecognizer: UIGestureRecognizer,
      shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
      let stack = Self.navigationController(of: gestureRecognizer.view)
      return otherGestureRecognizer.view is UIScrollView
        || otherGestureRecognizer === stack?.interactiveContentPopGestureRecognizer
    }

    private static func navigationController(of view: UIView?) -> UINavigationController? {
      var responder: UIResponder? = view
      while let current = responder {
        if let controller = current as? UIViewController,
          let stack = controller.navigationController
        {
          return stack
        }
        responder = current.next
      }
      return nil
    }
  }

  func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

  func makeUIGestureRecognizer(context: Context) -> RowPan {
    let pan = RowPan()
    pan.maximumNumberOfTouches = 1
    pan.delegate = context.coordinator
    return pan
  }

  func updateUIGestureRecognizer(_ recognizer: RowPan, context: Context) {
    context.coordinator.enabled = enabled
    context.coordinator.leading = leading
    context.coordinator.trailing = trailing
  }

  func handleUIGestureRecognizerAction(_ recognizer: RowPan, context: Context) {
    let view = recognizer.view
    let sign: CGFloat = view?.effectiveUserInterfaceLayoutDirection == .rightToLeft ? -1 : 1
    let location = recognizer.location(in: view).x
    let dx =
      sign
      * (context.coordinator.touchDown.map { location - $0.x }
        ?? recognizer.translation(in: view).x)
    switch recognizer.state {
    case .began, .changed:
      onChange(dx)
    case .ended:
      onEnd((dx, sign * recognizer.velocity(in: view).x))
    case .cancelled, .failed:
      onEnd(nil)
    default:
      break
    }
  }
}

/// a pan that gives up on a finger held still, so the row's context menu, which waits for it,
/// still opens on a long press.
final class RowPan: UIPanGestureRecognizer {
  /// how long a finger may rest before the pan gives up.
  static let holdLimit: TimeInterval = 0.25
  /// how late the hold check may run before it waits for the touches that came in meanwhile.
  static let lateLimit: TimeInterval = 0.05

  private var held: DispatchWorkItem?
  private var start: CGPoint?

  override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
    super.touchesBegan(touches, with: event)
    guard state == .possible else { return }
    start = touches.first?.location(in: view)
    checkHold(after: Self.holdLimit)
  }

  // gives up unless the finger has moved by `delay` from now. A first check that runs late ran
  // on a busy main thread, ahead of the moves queued behind it, so it looks once more after
  // they're in rather than take a moving finger for a still one.
  private func checkHold(after delay: TimeInterval, again: Bool = false) {
    held?.cancel()
    let due = ProcessInfo.processInfo.systemUptime + delay
    let item = DispatchWorkItem { [weak self] in
      MainActor.assumeIsolated {
        guard let self, self.state == .possible, let start = self.start else { return }
        if !again && ProcessInfo.processInfo.systemUptime - due > Self.lateLimit {
          self.checkHold(after: Self.lateLimit, again: true)
          return
        }
        let now = self.location(in: self.view)
        if hypot(now.x - start.x, now.y - start.y) < 8 { self.state = .failed }
      }
    }
    held = item
    DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
  }

  override func reset() {
    super.reset()
    held?.cancel()
    held = nil
    start = nil
  }
}
