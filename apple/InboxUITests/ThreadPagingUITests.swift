import XCTest

/// swiping sideways across the demo's open thread to the threads either side of it, as Android's
/// thread pager: past the todo between them, springing back from a short drag, each landing with
/// its subject and its body showing, and the screen's left edge still going back to the list.
@MainActor final class ThreadPagingUITests: XCTestCase {
  private let app = XCUIApplication()

  private let lease = "Lease renewal — signature needed"
  private let lisbon = "Your trip to Lisbon — itinerary"
  // words from each one's body.
  private let leaseBody = "Linden Avenue"
  private let lisbonBody = "Lisbon, here you come"

  /// next and previous by swipes, a short drag that springs back, and the edge swipe back.
  func testSwipesBetweenThreads() {
    continueAfterFailure = false
    app.launchArguments = ["-demo"]
    app.launch()
    XCTAssertTrue(app.buttons["Search"].waitForExistence(timeout: 10))
    app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Greenway Properties"))
      .firstMatch.tap()
    expectThread(lease, body: leaseBody)

    // slowly past the commit point and held there, then let go: the next thread, past the todo.
    drag(from: 0.85, to: 0.4, hold: 3)
    expectThread(lisbon, body: lisbonBody)

    // a fling the other way, faster than the pager's fling speed (`.fast` arrives slower than
    // that): the previous thread.
    drag(from: 0.3, to: 0.7, hold: 0, velocity: XCUIGestureVelocity(1500))
    expectThread(lease, body: leaseBody)

    // a short, slow drag springs back.
    drag(from: 0.6, to: 0.5, hold: 0.5)
    XCTAssertTrue(wait(for: app.staticTexts[lisbon], exists: false), "the short drag paged")
    XCTAssertTrue(settled(app.staticTexts[lease]), "the page didn't settle")
    expectThread(lease, body: leaseBody)

    // from the left edge, the system's swipe goes back to the list.
    drag(from: 0.005, to: 0.8, hold: 0, velocity: .fast)
    XCTAssertTrue(wait(for: app.buttons["Reply"], exists: false), "thread still open")
    XCTAssertTrue(app.buttons["Search"].waitForExistence(timeout: 5))
  }

  // a one-finger drag across the middle of the screen between fractions of its width.
  private func drag(
    from start: CGFloat, to end: CGFloat, hold: TimeInterval,
    velocity: XCUIGestureVelocity = .slow
  ) {
    let from = app.coordinate(withNormalizedOffset: CGVector(dx: start, dy: 0.55))
    let to = app.coordinate(withNormalizedOffset: CGVector(dx: end, dy: 0.55))
    from.press(forDuration: 0.05, thenDragTo: to, withVelocity: velocity, thenHoldForDuration: hold)
  }

  // the thread open with its subject heading its messages, and its body's page drawn.
  private func expectThread(_ subject: String, body: String) {
    XCTAssertTrue(app.buttons["Reply"].waitForExistence(timeout: 5), "no thread open")
    let title = app.staticTexts[subject]
    XCTAssertTrue(title.waitForExistence(timeout: 5), "not \(subject)")
    // under the navigation bar, atop the messages, as Mail's.
    let back = app.navigationBars.buttons.firstMatch.frame
    XCTAssertGreaterThan(title.frame.minY, back.maxY, "\(subject) not under the bar")
    let text = app.webViews.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", body))
      .firstMatch
    XCTAssertTrue(text.waitForExistence(timeout: 10), "\(subject): body not drawn")
    let shot = XCTAttachment(screenshot: app.screenshot())
    shot.name = "open: \(subject)"
    shot.lifetime = .keepAlways
    add(shot)
  }

  // waits until `element` stays put across a few looks in a row, as once the page's spring has
  // come to rest.
  private func settled(_ element: XCUIElement) -> Bool {
    let deadline = Date().addingTimeInterval(5)
    var last = CGRect.null
    var still = 0
    while Date() < deadline {
      let frame = element.exists ? element.frame : CGRect.null
      still = !frame.isNull && frame == last ? still + 1 : 0
      if still >= 3 { return true }
      last = frame
      Thread.sleep(forTimeInterval: 0.1)
    }
    return false
  }

  private func wait(for element: XCUIElement, exists: Bool) -> Bool {
    let expectation = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "exists == %@", NSNumber(value: exists)), object: element)
    return XCTWaiter.wait(for: [expectation], timeout: 5) == .completed
  }
}
