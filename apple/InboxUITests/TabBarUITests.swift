import XCTest

/// the tab bar on the demo: tapping the shown tab scrolls its list to the top, More opens a label's
/// list in its own stack and opens it again after another tab, an open thread and edit mode hide
/// the bar, and search opens its field.
@MainActor final class TabBarUITests: XCTestCase {
  private let app = XCUIApplication()

  /// reselecting, More's stack, the bar hidden on a thread and while selecting, and search.
  func testTabs() {
    continueAfterFailure = false
    // a busy simulator can deliver a key-up late enough for the key to repeat.
    app.launchArguments = ["-demo", "-noKeyRepeat"]
    app.launch()
    let firstRow = app.buttons.matching(
      NSPredicate(format: "label BEGINSWITH %@", "Greenway Properties")
    ).firstMatch
    XCTAssertTrue(firstRow.waitForExistence(timeout: 15))
    let tabBar = app.tabBars.firstMatch
    XCTAssertTrue(tabBar.buttons["Inbox"].exists)

    app.swipeUp()
    app.swipeUp()
    XCTAssertTrue(wait(for: firstRow, hittable: false), "the list didn't scroll")
    tabBar.buttons["Inbox"].tap()
    XCTAssertTrue(wait(for: firstRow, hittable: true), "tapping Inbox again didn't scroll up")

    firstRow.tap()
    XCTAssertTrue(app.buttons["Reply"].waitForExistence(timeout: 5), "no thread open")
    XCTAssertTrue(wait(for: tabBar, exists: false), "the tab bar shows over the thread")
    app.navigationBars.buttons.firstMatch.tap()
    XCTAssertTrue(tabBar.waitForExistence(timeout: 5))

    tabBar.buttons["More"].tap()
    let travel = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Travel"))
      .firstMatch
    XCTAssertTrue(travel.waitForExistence(timeout: 5))
    travel.tap()
    XCTAssertTrue(app.navigationBars["Travel"].waitForExistence(timeout: 5))
    tabBar.buttons["Inbox"].tap()
    XCTAssertTrue(firstRow.waitForExistence(timeout: 5))
    tabBar.buttons["More"].tap()
    XCTAssertTrue(
      app.navigationBars["Travel"].waitForExistence(timeout: 5), "More forgot its label")
    tabBar.buttons["More"].tap()
    XCTAssertTrue(travel.waitForExistence(timeout: 5), "tapping More again didn't go back")
    tabBar.buttons["Inbox"].tap()

    XCTAssertTrue(firstRow.waitForExistence(timeout: 5))
    // select the first row with the keys rather than More's Select: on a loaded simulator the
    // menu now and then highlights Select without running it, and nothing shows when it will.
    app.typeKey("j", modifierFlags: [])
    app.typeKey("x", modifierFlags: [])
    XCTAssertTrue(app.staticTexts["1 selected"].waitForExistence(timeout: 5), "nothing selected")
    XCTAssertTrue(wait(for: tabBar, exists: false), "the tab bar shows while selecting")
    app.buttons["Cancel"].firstMatch.tap()
    XCTAssertTrue(tabBar.waitForExistence(timeout: 5))

    app.buttons["Search"].firstMatch.tap()
    XCTAssertTrue(app.searchFields["Search mail"].waitForExistence(timeout: 5))
  }

  private func wait(for element: XCUIElement, exists: Bool) -> Bool {
    let expectation = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "exists == %@", NSNumber(value: exists)), object: element)
    return XCTWaiter.wait(for: [expectation], timeout: 5) == .completed
  }

  private func wait(for element: XCUIElement, hittable: Bool) -> Bool {
    let expectation = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "isHittable == %@", NSNumber(value: hittable)),
      object: element)
    return XCTWaiter.wait(for: [expectation], timeout: 5) == .completed
  }
}
