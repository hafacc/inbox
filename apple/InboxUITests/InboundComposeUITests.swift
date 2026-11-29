import XCTest

/// other apps asking the demo for a new email: a `mailto:` link opened from outside, and a page
/// shared from Safari through the share sheet.
@MainActor final class InboundComposeUITests: XCTestCase {
  private let app = XCUIApplication()
  private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

  /// a mail link opens a new email with its recipients, subject and body.
  func testMailLinkOpensANewEmail() throws {
    continueAfterFailure = false
    app.launchArguments = ["-demo"]
    app.launch()
    XCTAssertTrue(app.buttons["Search"].waitForExistence(timeout: 10))
    let link =
      "mailto:ana@example.com?cc=bo@example.com&subject=Lunch%20on%20Friday%3F"
      + "&body=See%20you%20at%20noon."
    XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: link)))
    // the simulator asks before handing a link to an app.
    let open = springboard.buttons["Open"]
    if open.waitForExistence(timeout: 3) { open.tap() }
    let subject = app.textFields["Subject"]
    XCTAssertTrue(subject.waitForExistence(timeout: 10))
    XCTAssertEqual(subject.value as? String, "Lunch on Friday?")
    XCTAssertTrue(app.buttons["Remove ana@example.com"].waitForExistence(timeout: 5))
    XCTAssertTrue(app.buttons["Remove bo@example.com"].waitForExistence(timeout: 5))
    XCTAssertTrue(
      app.textViews.matching(NSPredicate(format: "value CONTAINS %@", "See you at noon."))
        .firstMatch.waitForExistence(timeout: 5))
    attachScreenshot("mail link")
  }

  /// a page shared from Safari is saved by the extension and opens as a new email on return.
  ///
  /// the page is served by the test, and the demo's
  /// launch clears any share an earlier run left waiting.
  func testSafariShareOpensANewEmail() async throws {
    continueAfterFailure = false
    let page = try await LocalPage(
      html: "<!doctype html><title>Picnic plans</title><h1>Picnic plans</h1><p>Saturday at noon.")
    addTeardownBlock { page.stop() }
    app.launchArguments = ["-demo"]
    app.launch()
    XCTAssertTrue(app.buttons["Search"].waitForExistence(timeout: 10))
    let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
    // safari's first launch on a new simulator can outlast the wait below on a slow machine, so it
    // launches first, which waits for it however long that takes, and then opens the page.
    safari.launch()
    // a share left open by a failure would open over the next test's list.
    addTeardownBlock { safari.terminate() }
    XCUIDevice.shared.system.open(page.url)
    XCTAssertTrue(safari.wait(for: .runningForeground, timeout: 10))
    let menu = safari.buttons.matching(
      NSPredicate(format: "identifier BEGINSWITH %@", "MoreMenuButton")
    ).firstMatch
    // safari starts cold too, and on some phones shows its menu before the page is in, when the
    // menu has no Share.
    XCTAssertTrue(
      safari.webViews.staticTexts["Saturday at noon."].waitForExistence(timeout: 30),
      "page not in")
    XCTAssertTrue(menu.waitForExistence(timeout: 5))
    menu.tap()
    let share = safari.buttons["ShareButton"].firstMatch
    XCTAssertTrue(share.waitForExistence(timeout: 5))
    share.tap()
    let inbox = safari.cells.matching(identifier: "shareCell").matching(
      NSPredicate(format: "label == %@", "Inbox")
    ).firstMatch
    XCTAssertTrue(inbox.waitForExistence(timeout: 10))
    inbox.tap()
    // the extension starts cold, which can take a while on a busy machine.
    let done = safari.buttons["Done"]
    XCTAssertTrue(done.waitForExistence(timeout: 30))
    XCTAssertTrue(
      safari.staticTexts["Saved for a new email. Open Inbox to finish it."].waitForExistence(
        timeout: 10))
    attachScreenshot("share sheet saved")
    done.tap()
    app.activate()
    let subject = app.textFields["Subject"]
    XCTAssertTrue(subject.waitForExistence(timeout: 10))
    XCTAssertEqual(subject.value as? String, "Picnic plans")
    XCTAssertTrue(
      app.textViews.matching(NSPredicate(format: "value CONTAINS %@", page.url.absoluteString))
        .firstMatch.waitForExistence(timeout: 5))
    attachScreenshot("shared page")
  }

  private func attachScreenshot(_ name: String) {
    let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    attachment.name = name
    attachment.lifetime = .keepAlways
    add(attachment)
  }
}
