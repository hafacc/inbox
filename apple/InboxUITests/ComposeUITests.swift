import XCTest

/// the composer's sheet: a swipe down parks it in the strip, which opens it again.
@MainActor final class ComposeUITests: XCTestCase {
  private let app = XCUIApplication()

  /// swiping the composer down parks it, as Minimize does; a tap on the strip brings it back.
  func testSwipeDownParksTheComposer() throws {
    continueAfterFailure = false
    app.launchArguments = ["-demo", "-demoScreen", "compose"]
    app.launch()
    let subject = app.textFields["Subject"]
    XCTAssertTrue(subject.waitForExistence(timeout: 15))
    // from the sheet's title: on a phone with a home button the grabber reaches under the status
    // bar, and a drag from it doesn't move the sheet.
    let title = app.navigationBars["New message"].coordinate(
      withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
    title.press(
      forDuration: 0.1, thenDragTo: title.withOffset(CGVector(dx: 0, dy: 500)),
      withVelocity: .fast, thenHoldForDuration: 0)
    let strip = app.buttons["Draft: Lunch next week?"]
    XCTAssertTrue(strip.waitForExistence(timeout: 5), "not parked")
    attachScreenshot("parked")
    strip.tap()
    XCTAssertTrue(subject.waitForExistence(timeout: 5), "not opened again")
    XCTAssertEqual(subject.value as? String, "Lunch next week?")
  }

  private func attachScreenshot(_ name: String) {
    let shot = XCTAttachment(screenshot: app.screenshot())
    shot.name = name
    shot.lifetime = .keepAlways
    add(shot)
  }
}
