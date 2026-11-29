import XCTest

/// real hardware key presses on the demo's list, an open thread and search, as Android's
/// `ListKeys` takes them.
@MainActor final class HardwareKeysUITests: XCTestCase {
  private let app = XCUIApplication()

  /// moving, opening, going back, selecting and Done on the inbox; typing in search and Escape there.
  func testKeysOnTheListThreadAndSearch() throws {
    continueAfterFailure = false
    // a busy simulator can deliver a key-up late enough for the key to repeat.
    app.launchArguments = ["-demo", "-noKeyRepeat"]
    app.launch()
    XCTAssertTrue(app.buttons["Search"].waitForExistence(timeout: 10))
    // the keys go to the list only once its rows are in.
    let firstRow = app.buttons.matching(
      NSPredicate(format: "label BEGINSWITH %@", "Greenway Properties")
    ).firstMatch
    XCTAssertTrue(firstRow.waitForExistence(timeout: 10))
    press("j")
    pressReturn()
    expectThread("Lease renewal — signature needed")
    try pressEscape()
    expectList()

    // from the first row: down to the todo, then Skyline Air, back up to the todo and down again.
    press("j")
    press("j")
    press("k")
    press("j")
    press("o")
    expectThread("Your trip to Lisbon — itinerary")
    try pressEscape()
    expectList()

    app.typeKey(.upArrow, modifierFlags: [])
    app.typeKey(.upArrow, modifierFlags: [])
    app.typeKey(.downArrow, modifierFlags: [])
    app.typeKey(.upArrow, modifierFlags: [])
    pressReturn()
    expectThread("Lease renewal — signature needed")
    try pressEscape()
    expectList()

    press("x")
    XCTAssertTrue(app.staticTexts["1 selected"].waitForExistence(timeout: 5))
    attachScreenshot("x selects")
    press("x")
    XCTAssertTrue(wait(for: app.staticTexts["1 selected"], exists: false))

    let greenway = app.buttons.matching(
      NSPredicate(format: "label BEGINSWITH %@", "Greenway Properties")
    ).firstMatch
    XCTAssertTrue(greenway.exists)
    press("e")
    XCTAssertTrue(app.buttons["Undo"].waitForExistence(timeout: 5))
    XCTAssertTrue(wait(for: greenway, exists: false))
    attachScreenshot("e marks done")

    app.buttons["Search"].tap()
    let field = app.searchFields["Search mail"]
    XCTAssertTrue(field.waitForExistence(timeout: 5))
    // the field takes the keys only once it has focus, a moment after the screen slides in.
    XCTAssertTrue(waitForFocus(field), "search field not focused")
    XCTAssertTrue(
      typeUntilHeld("jxeo", into: field), "field holds \(String(describing: field.value))")
    XCTAssertFalse(app.staticTexts["1 selected"].exists)
    XCTAssertFalse(app.buttons["Reply"].exists)
    attachScreenshot("typing in search")

    // escape: the first ends typing in the search field as its Cancel does, taking the
    // completions with it; the next leaves search.
    XCTAssertTrue(
      typeUntilHeld("from:", into: field), "field holds \(String(describing: field.value))")
    let suggestion = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "@example"))
      .firstMatch
    XCTAssertTrue(suggestion.waitForExistence(timeout: 5), "no completions")
    attachScreenshot("completions")
    try pressEscape()
    XCTAssertTrue(wait(for: suggestion, exists: false), "completions still open")
    // the completions go as soon as Escape lands; the next Escape reaches the list only once the
    // field has let go of the keys too.
    XCTAssertTrue(waitForFocus(field, focused: false), "search field still focused")
    XCTAssertTrue(field.exists)
    attachScreenshot("Escape closes the completions")
    try pressEscape()
    XCTAssertTrue(wait(for: field, exists: false), "search still open")
    XCTAssertTrue(app.buttons["Search"].exists)
    attachScreenshot("Escape leaves search")
  }

  private func press(_ key: String) {
    app.typeKey(key, modifierFlags: [])
  }

  // types `text` into the focused `field` key by key until it holds just that: the field's
  // own typing repeats a key whose key-up comes late, which `-noKeyRepeat` can't turn off.
  private func typeUntilHeld(_ text: String, into field: XCUIElement) -> Bool {
    for _ in 0..<3 {
      let clear = field.buttons["Clear text"]
      if clear.exists { clear.tap() }
      for key in text { press(String(key)) }
      if wait(for: field, value: text) { return true }
    }
    return false
  }

  // XCUIKeyboardKey.return sends no key here, while a typed newline is the Return key.
  private func pressReturn() {
    app.typeKey("\n", modifierFlags: [])
  }

  // XCUIKeyboardKey.escape sends no key here, so press Escape (keyboard page 7, usage 0x29) as
  // XCTest presses a device button, through its private XCDeviceEvent. That goes to whichever app
  // is in front, so first bring this one back, as `typeKey` does, in case another test run on the
  // same simulator took the front.
  private func pressEscape() throws {
    if app.state != .runningForeground {
      app.activate()
      XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10), "app not in front")
    }
    let eventClass: AnyClass = try XCTUnwrap(NSClassFromString("XCDeviceEvent"))
    let make = NSSelectorFromString("deviceEventWithPage:usage:duration:")
    typealias Make = @convention(c) (AnyClass, Selector, UInt32, UInt32, Double) -> AnyObject
    let makeImplementation = try XCTUnwrap(
      class_getMethodImplementation(object_getClass(eventClass), make))
    let event = unsafeBitCast(makeImplementation, to: Make.self)(eventClass, make, 7, 0x29, 0.05)
    let perform = NSSelectorFromString("performDeviceEvent:error:")
    typealias Perform =
      @convention(c) (AnyObject, Selector, AnyObject, UnsafeMutablePointer<NSError?>?) -> Bool
    let device = XCUIDevice.shared
    let performImplementation = try XCTUnwrap(
      class_getMethodImplementation(type(of: device), perform))
    var error: NSError?
    let pressed = unsafeBitCast(performImplementation, to: Perform.self)(
      device, perform, event, &error)
    XCTAssertTrue(pressed, "Escape: \(String(describing: error))")
  }

  private func expectThread(_ subject: String) {
    XCTAssertTrue(app.buttons["Reply"].waitForExistence(timeout: 5), "no thread open")
    XCTAssertTrue(app.staticTexts[subject].exists, "not \(subject)")
    attachScreenshot("open: \(subject)")
  }

  private func expectList() {
    XCTAssertTrue(wait(for: app.buttons["Reply"], exists: false), "thread still open")
    XCTAssertTrue(app.buttons["Search"].exists)
  }

  private func wait(for element: XCUIElement, exists: Bool) -> Bool {
    let expectation = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "exists == %@", NSNumber(value: exists)), object: element)
    return XCTWaiter.wait(for: [expectation], timeout: 5) == .completed
  }

  private func wait(for element: XCUIElement, value: String) -> Bool {
    let expectation = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "value == %@", value), object: element)
    return XCTWaiter.wait(for: [expectation], timeout: 5) == .completed
  }

  private func waitForFocus(_ element: XCUIElement, focused: Bool = true) -> Bool {
    let expectation = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "hasKeyboardFocus == %@", NSNumber(value: focused)),
      object: element)
    return XCTWaiter.wait(for: [expectation], timeout: 5) == .completed
  }

  private func attachScreenshot(_ name: String) {
    let shot = XCTAttachment(screenshot: app.screenshot())
    shot.name = name
    shot.lifetime = .keepAlways
    add(shot)
  }
}
