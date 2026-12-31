import InboxCore
import SwiftUI
import UIKit

/// a sideways drag between threads on the open thread, as a UIKit pan.
///
/// as Android's `threadPager`: it begins only away from the screen's edges (`ThreadPager.pageStarts`), so the
/// system's edge swipe still goes back, and only for a move more across than down, so the thread
/// still scrolls. A body that pans its own wide or zoomed page in that direction keeps the drag.
/// The thread's scroll and the navigation stack's swipe back from the middle of the screen wait for
/// it to fail. Where it started and how far it has come are measured from where the finger first
/// touched, not from where the pan was recognized, which on a busy main thread can be well along.
struct ThreadPageRecognizer: UIGestureRecognizerRepresentable {
  /// whether the thread has a neighbor to move to.
  var enabled: Bool
  /// follows the drag: how far across it has come, rightward positive.
  var onChange: (CGFloat) -> Void
  /// ends the drag: how far across it came and how fast it moved (points per second); nil when
  /// it was canceled rather than let go.
  var onEnd: ((dx: CGFloat, velocity: CGFloat)?) -> Void

  /// decides whether the pan begins and what waits for it.
  @MainActor
  final class Coordinator: NSObject, UIGestureRecognizerDelegate {
    /// whether the thread has a neighbor to move to.
    var enabled = true
    /// where the finger first touched, in the pan's view.
    var touchDown: CGPoint?

    /// notes where each touch starts, before the pan decides anything.
    func gestureRecognizer(
      _ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch
    ) -> Bool {
      // a second finger during a drag isn't where it started.
      if gestureRecognizer.state == .possible {
        touchDown = touch.location(in: gestureRecognizer.view)
      }
      return true
    }

    /// begins for a move more across than down that started away from the edges and not on a
    /// body that pans that way itself.
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
      guard enabled, let pan = gestureRecognizer as? UIPanGestureRecognizer, let view = pan.view
      else { return false }
      let velocity = pan.velocity(in: view)
      let start = touchDown ?? pan.location(in: view)
      guard ThreadPager.pageStarts(Double(start.x), width: Double(view.bounds.width)),
        abs(velocity.x) > abs(velocity.y)
      else { return false }
      return !Self.innerPans(at: start, in: view, rightward: velocity.x > 0)
    }

    /// makes the thread's scroll and the stack's swipe back from the middle wait for this pan.
    func gestureRecognizer(
      _ gestureRecognizer: UIGestureRecognizer,
      shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
      let stack = Self.navigationController(of: gestureRecognizer.view)
      return otherGestureRecognizer.view is UIScrollView
        || otherGestureRecognizer === stack?.interactiveContentPopGestureRecognizer
    }

    // whether a scroll view under `point` (a body's zoomed or wide page) can still pan the way the
    // finger moves, which then keeps the drag, as Android's body scrolling its own wide content.
    private static func innerPans(at point: CGPoint, in view: UIView, rightward: Bool) -> Bool {
      var hit = view.hitTest(point, with: nil)
      while let current = hit, current !== view {
        if let scroll = current as? UIScrollView, scroll.isScrollEnabled {
          let inset = scroll.adjustedContentInset
          let leftmost = -inset.left
          let rightmost = scroll.contentSize.width + inset.right - scroll.bounds.width
          if rightmost > leftmost + 1 {
            let offset = scroll.contentOffset.x
            if rightward ? offset > leftmost + 0.5 : offset < rightmost - 0.5 { return true }
          }
        }
        hit = current.superview
      }
      return false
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

  func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
    let pan = UIPanGestureRecognizer()
    pan.maximumNumberOfTouches = 1
    pan.delegate = context.coordinator
    return pan
  }

  func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) {
    context.coordinator.enabled = enabled
  }

  func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
    let location = recognizer.location(in: recognizer.view).x
    let dx =
      context.coordinator.touchDown.map { location - $0.x }
      ?? recognizer.translation(in: recognizer.view).x
    switch recognizer.state {
    case .began, .changed:
      onChange(dx)
    case .ended:
      onEnd((dx, recognizer.velocity(in: recognizer.view).x))
    case .cancelled, .failed:
      onEnd(nil)
    default:
      break
    }
  }
}
