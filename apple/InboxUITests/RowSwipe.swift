import XCTest

/// swipe `row` short of a full swipe, which leaves its buttons showing.
func shortSwipe(_ row: XCUIElement, rightward: Bool) {
  let start = row.coordinate(withNormalizedOffset: CGVector(dx: rightward ? 0.3 : 0.7, dy: 0.5))
  let end = row.coordinate(withNormalizedOffset: CGVector(dx: rightward ? 0.75 : 0.25, dy: 0.5))
  start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
}
