import XCTest

/// a row's swipes, their buttons and full swipes, a todo's and a bundle's swipes, a row's context
/// menu with its reply row, the open email's bottom bar in its groups and its More menu, the
/// selection's bar in its groups, and the selection's title after a scroll, on the demo.
@MainActor final class RowActionsUITests: XCTestCase {
  private let app = XCUIApplication()

  /// a short swipe each way shows the row's three actions, which a tap elsewhere, a swipe of
  /// another row or a scroll closes; a long press shows its context menu, headed by Reply, Reply
  /// all and Forward, whose Reply opens the composer.
  func testRowSwipesAndContextMenu() {
    continueAfterFailure = false
    app.launchArguments = ["-demo"]
    app.launch()
    XCTAssertTrue(app.buttons["Search"].waitForExistence(timeout: 10))
    let row = rowButton("Priya Natarajan")
    XCTAssertTrue(row.waitForExistence(timeout: 5))
    attachScreenshot("list")

    // before any swipe: a press on a row still sliding back moves under the finger, which makes
    // it a tap, as on any moving view.
    row.press(forDuration: 1.2)
    for action in ["Reply", "Reply all", "Forward", "Done", "Snooze", "Label", "Delete"] {
      XCTAssertTrue(app.buttons[action].waitForExistence(timeout: 5), "no \(action)")
    }
    // the reply row sits side by side above the rest.
    let reply = app.buttons["Reply"].frame
    XCTAssertEqual(reply.midY, app.buttons["Forward"].frame.midY, accuracy: 2)
    XCTAssertLessThan(reply.maxY, app.buttons["Done"].frame.minY)
    attachScreenshot("context menu")
    app.buttons["Reply"].tap()
    XCTAssertTrue(app.buttons["Minimize"].waitForExistence(timeout: 5), "Reply opened no composer")
    app.buttons["Minimize"].tap()
    row.press(forDuration: 1.2)
    XCTAssertTrue(app.buttons["Report spam"].waitForExistence(timeout: 5))
    app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap()
    XCTAssertTrue(wait(for: app.buttons["Report spam"], exists: false), "menu still open")

    shortSwipe(row, rightward: true)
    XCTAssertTrue(app.buttons["Snooze"].waitForExistence(timeout: 5))
    XCTAssertTrue(app.buttons["Pin"].exists || app.buttons["Unpin"].exists)
    XCTAssertTrue(app.buttons["Mark important"].exists || app.buttons["Mark not important"].exists)
    expectSameWidths(["Snooze", "Pin", "Mark important"])
    attachScreenshot("short swipe right")
    row.tap()
    XCTAssertTrue(wait(for: app.buttons["Snooze"], exists: false), "a tap left it open")
    XCTAssertFalse(app.buttons["Reply"].exists, "the closing tap opened the thread")

    shortSwipe(row, rightward: false)
    XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 5))
    XCTAssertTrue(app.buttons["Delete"].exists)
    XCTAssertTrue(app.buttons["Label"].exists)
    expectSameWidths(["Done", "Delete", "Label"])
    attachScreenshot("short swipe left")
    row.tap()
    XCTAssertTrue(wait(for: app.buttons["Label"], exists: false), "a tap left it open")

    shortSwipe(row, rightward: false)
    XCTAssertTrue(app.buttons["Label"].waitForExistence(timeout: 5))

    // another row's swipe closes this one: only one row shows its buttons.
    shortSwipe(rowButton("Promotions"), rightward: true)
    XCTAssertTrue(app.buttons["Pin all"].waitForExistence(timeout: 5))
    XCTAssertTrue(wait(for: app.buttons["Label"], exists: false), "two rows open")
    attachScreenshot("bundle swiped")

    // a scroll closes it.
    app.collectionViews.firstMatch.swipeUp()
    XCTAssertTrue(wait(for: app.buttons["Pin all"], exists: false), "a scroll left it open")
    app.collectionViews.firstMatch.swipeDown()

  }

  /// a button runs its action and closes the row; a full swipe left marks the row done, and a
  /// full swipe right opens its snooze sheet.
  func testSwipeButtonsAndFullSwipes() {
    continueAfterFailure = false
    app.launchArguments = ["-demo"]
    app.launch()
    XCTAssertTrue(app.buttons["Search"].waitForExistence(timeout: 10))
    let row = rowButton("Priya Natarajan")
    XCTAssertTrue(row.waitForExistence(timeout: 5))

    shortSwipe(row, rightward: true)
    let pin = app.buttons.matching(NSPredicate(format: "label IN %@", ["Pin", "Unpin"]))
      .firstMatch
    XCTAssertTrue(pin.waitForExistence(timeout: 5), "no Pin or Unpin")
    let pinned = pin.label == "Unpin"
    pin.tap()
    XCTAssertTrue(wait(for: app.buttons["Snooze"], exists: false), "the row stayed open")
    shortSwipe(rowButton("Priya Natarajan"), rightward: true)
    XCTAssertTrue(app.buttons[pinned ? "Pin" : "Unpin"].waitForExistence(timeout: 5), "not run")
    app.buttons[pinned ? "Pin" : "Unpin"].tap()

    fullSwipe(rowButton("Priya Natarajan"), rightward: true)
    XCTAssertTrue(app.navigationBars["Snooze"].waitForExistence(timeout: 5), "no snooze sheet")
    attachScreenshot("full swipe right")
    app.navigationBars["Snooze"].buttons.firstMatch.tap()
    XCTAssertTrue(wait(for: app.navigationBars["Snooze"], exists: false))

    let maya = rowButton("Maya, me, Jordan")
    XCTAssertTrue(maya.waitForExistence(timeout: 5))
    // near midnight the demo's mail falls into more sections, which push the row down.
    XCTAssertTrue(scrollToHittable(maya), "row off screen")
    fullSwipe(maya, rightward: false)
    XCTAssertTrue(wait(for: rowButton("Maya, me, Jordan"), exists: false), "not marked done")
    attachScreenshot("full swipe left")
  }

  /// a todo swipes as a thread does: Snooze and Pin rightward, Done leftward; no swipe deletes.
  func testTodoSwipes() {
    continueAfterFailure = false
    app.launchArguments = ["-demo"]
    app.launch()
    XCTAssertTrue(app.buttons["Search"].waitForExistence(timeout: 10))
    let todo = app.textViews.matching(
      NSPredicate(format: "value CONTAINS %@", "the bike shop")
    ).firstMatch
    XCTAssertTrue(todo.waitForExistence(timeout: 5))
    shortSwipe(todo, rightward: true)
    XCTAssertTrue(app.buttons["Snooze"].waitForExistence(timeout: 5))
    XCTAssertTrue(app.buttons["Pin"].exists || app.buttons["Unpin"].exists)
    attachScreenshot("todo swiped right")
    todo.tap()
    XCTAssertTrue(wait(for: app.buttons["Snooze"], exists: false), "a tap left it open")
    shortSwipe(todo, rightward: false)
    XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 5))
    XCTAssertFalse(app.buttons["Delete"].exists, "a swipe offers Delete")
    attachScreenshot("todo swiped left")
  }

  /// while selecting, a tap on a row's text selects it too, and a swipe shows no buttons (it
  /// selects across rows, as the system's lists do).
  func testSelectingTapsAndSwipes() {
    continueAfterFailure = false
    app.launchArguments = ["-demo"]
    app.launch()
    XCTAssertTrue(app.buttons["Search"].waitForExistence(timeout: 10))
    let avatars = app.collectionViews.firstMatch.buttons.matching(identifier: "Select")
    XCTAssertTrue(avatars.firstMatch.waitForExistence(timeout: 5))
    let row = rowButton("Priya Natarajan")
    let avatar = row.buttons["Select"]
    let home = avatar.frame.minX
    avatars.firstMatch.tap()
    XCTAssertTrue(app.staticTexts["1 selected"].waitForExistence(timeout: 5))
    // the rows take taps for selecting once the list has gone into edit mode, whose selection
    // circles push their avatars in.
    XCTAssertTrue(waitUntil { avatar.frame.minX > home }, "rows not in edit mode")
    app.coordinate(withNormalizedOffset: .zero)
      .withOffset(CGVector(dx: row.frame.midX + 40, dy: row.frame.midY)).tap()
    XCTAssertTrue(app.staticTexts["2 selected"].waitForExistence(timeout: 5))
    shortSwipe(row, rightward: false)
    // the selection's bar has a Label of its own; Delete shows only on a swiped row (or in More).
    XCTAssertFalse(app.buttons["Delete"].waitForExistence(timeout: 2), "swiped while selecting")
  }

  /// on a bundle's own screen rows swipe, and the screen's left edge still goes back.
  func testBundleScreenSwipesAndGoesBack() {
    continueAfterFailure = false
    app.launchArguments = ["-demo", "-demoScreen", "bundle"]
    app.launch()
    let first = app.collectionViews.firstMatch.buttons.element(boundBy: 0)
    XCTAssertTrue(first.waitForExistence(timeout: 10))
    shortSwipe(first, rightward: false)
    XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 5))
    first.tap()
    XCTAssertTrue(wait(for: app.buttons["Done"], exists: false))
    let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.005, dy: 0.5))
    let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5))
    from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .fast, thenHoldForDuration: 0)
    XCTAssertTrue(app.buttons["Search"].waitForExistence(timeout: 5), "edge swipe didn't go back")
  }

  /// the open email's bar has Done and Snooze, then Pin, Label and More, then Reply alone at the
  /// right, whose menu offers Reply, Reply all and Forward; More holds the rest, and no reply row
  /// sits at the thread's end.
  func testOpenEmailBar() {
    continueAfterFailure = false
    app.launchArguments = ["-demo", "-demoScreen", "thread"]
    app.launch()
    let more = app.buttons["More"]
    XCTAssertTrue(more.waitForExistence(timeout: 10))
    for action in ["Done", "Snooze", "Label"] {
      XCTAssertTrue(app.buttons[action].exists, "no \(action)")
    }
    XCTAssertTrue(app.buttons["Pin"].exists || app.buttons["Unpin"].exists)
    let replies = app.buttons.matching(NSPredicate(format: "label == %@", "Reply"))
    XCTAssertEqual(replies.count, 1, "Reply shows twice")
    XCTAssertFalse(app.buttons["Forward"].exists, "Forward floats outside the Reply menu")
    let pin = app.buttons["Pin"].exists ? "Pin" : "Unpin"
    expectGroups([["Done", "Snooze"], [pin, "Label", "More"], ["Reply"]])
    attachScreenshot("open email")
    replies.firstMatch.tap()
    for action in ["Reply all", "Forward"] {
      XCTAssertTrue(app.buttons[action].waitForExistence(timeout: 5), "no \(action) in Reply")
    }
    attachScreenshot("open email Reply")
    app.buttons["Forward"].tap()
    XCTAssertTrue(
      app.buttons["Minimize"].waitForExistence(timeout: 5), "Forward opened no composer")
    app.buttons["Minimize"].tap()
    XCTAssertTrue(more.waitForExistence(timeout: 5))
    more.tap()
    for action in ["Delete", "Report spam"] {
      XCTAssertTrue(app.buttons[action].waitForExistence(timeout: 5), "no \(action)")
    }
    attachScreenshot("open email More")
  }

  /// selecting after a scroll titles the list with the count and offers no view menu there; its
  /// bar groups Done and Snooze, then Pin and Label, then More.
  func testSelectionAfterScroll() {
    continueAfterFailure = false
    app.launchArguments = ["-demo"]
    app.launch()
    XCTAssertTrue(app.buttons["Search"].waitForExistence(timeout: 10))
    app.collectionViews.firstMatch.swipeUp()
    let avatars = app.collectionViews.firstMatch.buttons.matching(identifier: "Select")
    XCTAssertTrue(avatars.firstMatch.waitForExistence(timeout: 5))
    let avatar = avatars.allElementsBoundByIndex.first { $0.isHittable }
    XCTAssertNotNil(avatar, "no row to select on screen")
    avatar?.tap()
    XCTAssertTrue(app.staticTexts["1 selected"].waitForExistence(timeout: 5))
    let pin = app.buttons["Pin"].exists ? "Pin" : "Unpin"
    expectGroups([["Done", "Snooze"], [pin, "Label"], ["More"]])
    attachScreenshot("selection after scroll")
    app.staticTexts["1 selected"].tap()
    XCTAssertFalse(app.buttons["Snoozed"].waitForExistence(timeout: 1), "a view menu opened")
  }

  private func rowButton(_ prefix: String) -> XCUIElement {
    app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
  }

  // a swipe across most of the row, held past where a full swipe runs its first action.
  private func fullSwipe(_ row: XCUIElement, rightward: Bool) {
    let start = row.coordinate(withNormalizedOffset: CGVector(dx: rightward ? 0.15 : 0.85, dy: 0.5))
    let end = row.coordinate(withNormalizedOffset: CGVector(dx: rightward ? 0.95 : 0.05, dy: 0.5))
    start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.5)
  }

  // the bottom bar's buttons named in `groups` run left to right, each group's buttons closer to
  // each other than to the next group's.
  private func expectGroups(_ groups: [[String]]) {
    let frames = groups.map { group in group.map { app.buttons[$0].firstMatch.frame } }
    let all = frames.flatMap { $0 }
    XCTAssertEqual(all.map(\.midX), all.map(\.midX).sorted(), "out of order: \(groups)")
    let inside = frames.flatMap { group in zip(group, group.dropFirst()).map { $1.minX - $0.maxX } }
    let between = zip(frames, frames.dropFirst()).compactMap { left, right -> CGFloat? in
      if let last = left.last, let first = right.first {
        return first.minX - last.maxX
      } else {
        return nil
      }
    }
    XCTAssertLessThan(inside.max() ?? 0, between.min() ?? 0, "not grouped: \(groups)")
  }

  // the swipe buttons named `labels` are as wide as each other.
  private func expectSameWidths(_ labels: [String]) {
    let widths = labels.compactMap { label -> CGFloat? in
      let button = app.buttons[label]
      return button.exists ? button.frame.width : nil
    }
    XCTAssertEqual(Set(widths.map { Int($0.rounded()) }).count, 1, "widths \(widths)")
  }

  // scrolls the list up a little at a time until `element` can be touched.
  private func scrollToHittable(_ element: XCUIElement) -> Bool {
    for _ in 0..<6 {
      if element.isHittable { return true }
      let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
      let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
      from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.3)
    }
    return element.isHittable
  }

  // polls `condition` until it holds, for up to five seconds.
  private func waitUntil(_ condition: () -> Bool) -> Bool {
    let deadline = Date.now.addingTimeInterval(5)
    while !condition() {
      if Date.now > deadline { return false }
      RunLoop.current.run(until: Date.now.addingTimeInterval(0.1))
    }
    return true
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
