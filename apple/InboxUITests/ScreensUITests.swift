import XCTest

/// smaller screens on the demo: the Outbox's row actions, the snooze sheet's later steps, the
/// Signature page, Settings › Labels and a new recovery phrase's two steps.
@MainActor final class ScreensUITests: XCTestCase {
  private let app = XCUIApplication()

  /// an Outbox row has no buttons of its own: Edit is a rightward swipe, Cancel a leftward one,
  /// and both are in its hold menu.
  func testOutboxRowActions() {
    continueAfterFailure = false
    app.launchArguments = ["-demo", "-demoScreen", "outbox"]
    app.launch()
    let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Tomás Herrera"))
      .firstMatch
    XCTAssertTrue(row.waitForExistence(timeout: 10))
    XCTAssertFalse(app.buttons["Edit"].exists, "Edit sits in the row")
    XCTAssertFalse(app.buttons["Cancel"].exists, "Cancel sits in the row")
    attachScreenshot("outbox")

    shortSwipe(row, rightward: true)
    XCTAssertTrue(app.buttons["Edit"].waitForExistence(timeout: 5), "no Edit swipe")
    row.tap()
    XCTAssertTrue(wait(for: app.buttons["Edit"], exists: false))
    shortSwipe(row, rightward: false)
    XCTAssertTrue(app.buttons["Cancel"].waitForExistence(timeout: 5), "no Cancel swipe")
    row.tap()
    XCTAssertTrue(wait(for: app.buttons["Cancel"], exists: false))

    row.press(forDuration: 1.2)
    for action in ["Edit", "Cancel"] {
      XCTAssertTrue(app.buttons[action].waitForExistence(timeout: 5), "no \(action) on hold")
    }
    attachScreenshot("outbox hold")
  }

  /// the date and repeat steps have Back and no Close; the date step's Time row opens the time
  /// wheel under it and its check snoozes; the repeat step saves by its check.
  func testSnoozeStepsHaveOnlyBack() {
    continueAfterFailure = false
    app.launchArguments = ["-demo", "-demoScreen", "snooze-date"]
    app.launch()
    let dateBar = app.navigationBars["Pick a date"]
    XCTAssertTrue(dateBar.waitForExistence(timeout: 10))
    XCTAssertFalse(app.buttons["Close"].exists, "Close beside Back")
    XCTAssertEqual(app.datePickers.count, 1, "a time wheel before the Time row's tap")
    attachScreenshot("date step")
    let timeRow = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Time"))
      .firstMatch
    XCTAssertTrue(timeRow.exists, "no Time row")
    timeRow.tap()
    XCTAssertTrue(app.pickerWheels.firstMatch.waitForExistence(timeout: 5), "no time wheel")
    attachScreenshot("date step time")
    let check = dateBar.buttons.element(boundBy: dateBar.buttons.count - 1)
    XCTAssertTrue(check.isEnabled, "the check is off")
    check.tap()
    XCTAssertTrue(wait(for: dateBar, exists: false), "the check didn't snooze and close")
    app.terminate()

    app.launchArguments = ["-demo", "-demoScreen", "snooze-repeat"]
    app.launch()
    let bar = app.navigationBars["Repeat"]
    XCTAssertTrue(bar.waitForExistence(timeout: 10))
    XCTAssertFalse(app.buttons["Close"].exists, "Close beside Back")
    attachScreenshot("repeat step")
    bar.buttons.element(boundBy: bar.buttons.count - 1).tap()
    XCTAssertTrue(wait(for: bar, exists: false), "the check didn't save and close")
  }

  /// the signature is a field in a group with no Bold or Italic buttons of its own; selected
  /// text's menu has Format with Bold and Italic.
  func testSignatureField() {
    continueAfterFailure = false
    app.launchArguments = ["-demo", "-demoScreen", "signature"]
    app.launch()
    let field = app.textViews["No signature"]
    XCTAssertTrue(field.waitForExistence(timeout: 10))
    XCTAssertFalse(app.buttons["Bold"].exists, "a Bold button sits over the field")
    XCTAssertFalse(app.buttons["Italic"].exists, "an Italic button sits over the field")
    attachScreenshot("signature")
    field.tap()
    field.doubleTap()
    let format = app.descendants(matching: .any)["Format"].firstMatch
    XCTAssertTrue(app.menuItems.firstMatch.waitForExistence(timeout: 5), "no text menu")
    // the menu shows one page of items at a time, and Paste, there only while the pasteboard holds
    // something, can push Format onto the next.
    let nextPage = app.buttons["Next Page"]
    for _ in 0..<3 where !format.exists && nextPage.exists {
      nextPage.tap()
    }
    XCTAssertTrue(format.waitForExistence(timeout: 5), "no Format in the text's menu")
    attachScreenshot("signature menu")
    format.tap()
    XCTAssertTrue(
      app.descendants(matching: .any)["Bold"].firstMatch.waitForExistence(timeout: 5),
      "no Bold under Format")
    attachScreenshot("signature format")
  }

  /// a tag with no label is one button that makes it a label; a label's page has its name once,
  /// as the field that renames it, which refuses a name in use and keeps a new one.
  func testLabelsSettings() {
    continueAfterFailure = false
    app.launchArguments = ["-demo", "-demoScreen", "labels"]
    app.launch()
    let tag = app.buttons["Make label errands"]
    XCTAssertTrue(tag.waitForExistence(timeout: 10), "no row for the #errands tag")
    XCTAssertFalse(app.buttons["Make label"].exists, "a Make label button sits in the row")
    attachScreenshot("labels")

    let travel = app.buttons.matching(NSPredicate(format: "label == %@", "Travel")).firstMatch
    XCTAssertTrue(travel.exists, "no Travel row")
    travel.tap()
    let field = app.textFields["Label name"]
    XCTAssertTrue(field.waitForExistence(timeout: 5), "no name field")
    XCTAssertEqual(field.value as? String, "Travel")
    XCTAssertFalse(app.staticTexts["Travel"].exists, "the name shows besides its field")
    attachScreenshot("label page")

    let erase = String(repeating: XCUIKeyboardKey.delete.rawValue, count: 12)
    field.tap()
    field.typeText(erase + "Family\n")
    let refused = app.alerts["There's already a label named Family"]
    XCTAssertTrue(refused.waitForExistence(timeout: 5), "no alert saying why")
    attachScreenshot("label rename error")
    refused.buttons["OK"].tap()
    XCTAssertTrue(wait(for: refused, exists: false))
    field.tap()
    field.typeText(erase + "Trips\n")
    app.navigationBars.buttons.element(boundBy: 0).tap()
    XCTAssertTrue(
      app.buttons.matching(NSPredicate(format: "label == %@", "Trips")).firstMatch
        .waitForExistence(timeout: 5), "Travel wasn't renamed")

    tag.tap()
    XCTAssertTrue(wait(for: tag, exists: false), "the tag's row stayed")
    XCTAssertTrue(
      app.buttons.matching(NSPredicate(format: "label == %@", "errands")).firstMatch
        .waitForExistence(timeout: 5), "no errands label row")
    attachScreenshot("labels made")
  }

  /// a new recovery phrase shows its words with Continue; the next page hides them, says in an
  /// alert which typed word is wrong, and Back shows the words again.
  func testRecoveryPhraseSteps() {
    continueAfterFailure = false
    app.launchArguments = ["-demo", "-demoScreen", "encryption"]
    app.launch()
    let newPhrase = app.buttons["New recovery phrase"]
    XCTAssertTrue(newPhrase.waitForExistence(timeout: 10), "no New recovery phrase button")
    newPhrase.tap()
    let title = app.staticTexts["Your recovery phrase"]
    XCTAssertTrue(title.waitForExistence(timeout: 5), "the words weren't shown")
    XCTAssertEqual(app.textFields.count, 0, "the words' page asks for words")
    attachScreenshot("recovery words")

    app.buttons["Continue"].tap()
    XCTAssertTrue(
      app.staticTexts["Check your recovery phrase"].waitForExistence(timeout: 5),
      "Continue didn't open the check")
    XCTAssertFalse(title.exists, "the words show beside the check")
    let fields = app.textFields
    XCTAssertEqual(fields.count, 2)
    attachScreenshot("recovery check")
    fields.element(boundBy: 0).tap()
    fields.element(boundBy: 0).typeText("nope\n")
    fields.element(boundBy: 1).typeText("nope\n")
    let refused = app.alerts.firstMatch
    XCTAssertTrue(refused.waitForExistence(timeout: 5), "no alert for a wrong word")
    XCTAssertTrue(refused.label.hasPrefix("That's not word "), refused.label)
    attachScreenshot("recovery check error")
    refused.buttons["OK"].tap()
    XCTAssertTrue(wait(for: refused, exists: false))

    app.navigationBars.buttons.element(boundBy: 0).tap()
    XCTAssertTrue(title.waitForExistence(timeout: 5), "Back didn't show the words")
  }

  private func wait(for element: XCUIElement, exists: Bool) -> Bool {
    let expectation = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "exists == %@", NSNumber(value: exists)), object: element)
    return XCTWaiter.wait(for: [expectation], timeout: 5) == .completed
  }

  private func attachScreenshot(_ name: String) {
    let shot = XCTAttachment(screenshot: app.screenshot())
    shot.name = name
    shot.lifetime = .keepAlways
    add(shot)
  }
}
