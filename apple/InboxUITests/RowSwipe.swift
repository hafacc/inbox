import XCTest

/// swipe `row` short of a full swipe, which leaves its buttons showing.
@MainActor func shortSwipe(_ row: XCUIElement, rightward: Bool) {
  let start = row.coordinate(withNormalizedOffset: CGVector(dx: rightward ? 0.3 : 0.7, dy: 0.5))
  let end = row.coordinate(withNormalizedOffset: CGVector(dx: rightward ? 0.75 : 0.25, dy: 0.5))
  start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
}

/// scrolls the list in `app` up until `row` shows whole above the tab bar and the parked
/// composer; returns whether it does.
@MainActor func scrollIntoView(_ row: XCUIElement, in app: XCUIApplication) -> Bool {
  func shown() -> Bool {
    guard row.exists, row.isHittable else { return false }
    let covers = [
      app.tabBars.firstMatch,
      app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Draft: ")).firstMatch,
    ].filter(\.exists)
    let bottom = covers.map(\.frame.minY).min() ?? app.frame.maxY
    return row.frame.maxY <= bottom
  }
  for _ in 0..<8 {
    if shown() { return true }
    let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
    let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4))
    from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.3)
  }
  return shown()
}
