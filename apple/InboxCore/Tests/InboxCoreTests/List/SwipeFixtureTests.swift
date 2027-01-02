import Foundation
import Testing

@testable import InboxCore

@Suite struct SwipeFixtureTests {
  let cases: JSONValue

  init() throws {
    cases = try fixture("swipe-fixtures.json")
  }

  @Test func threads() throws {
    for testCase in try fixtureCases(cases, "threads") {
      let row = try #require(testCase["row"]).decode(ThreadSwipeRow.self)
      #expect(
        Swipe.threadSwipeAction(.start, row: row)?.rawValue
          == testCase["expect"]?["start"]?.stringValue, caseName(testCase))
      #expect(
        Swipe.threadSwipeAction(.end, row: row)?.rawValue
          == testCase["expect"]?["end"]?.stringValue, caseName(testCase))
    }
  }

  @Test func todos() throws {
    for testCase in try fixtureCases(cases, "todos") {
      let row = try #require(testCase["row"]).decode(TodoSwipeRow.self)
      #expect(
        Swipe.todoSwipeAction(.start, row: row).rawValue
          == testCase["expect"]?["start"]?.stringValue, caseName(testCase))
      #expect(
        Swipe.todoSwipeAction(.end, row: row).rawValue
          == testCase["expect"]?["end"]?.stringValue, caseName(testCase))
    }
  }

  @Test func commit() throws {
    for testCase in try fixtureCases(cases, "commit") {
      let side = Swipe.committedSide(
        try #require(testCase["dx"]?.doubleValue),
        rowWidth: try #require(testCase["width"]?.doubleValue),
        velocity: try #require(testCase["velocity"]?.doubleValue))
      #expect(side?.rawValue == testCase["expect"]?.stringValue, caseName(testCase))
    }
  }

  @Test func progress() throws {
    for testCase in try fixtureCases(cases, "progress") {
      let progress = Swipe.swipeProgress(
        try #require(testCase["dx"]?.doubleValue),
        rowWidth: try #require(testCase["width"]?.doubleValue))
      #expect(progress == testCase["expect"]?.doubleValue, caseName(testCase))
    }
  }

  @Test func bundles() throws {
    for testCase in try fixtureCases(cases, "bundles") {
      let threads = try #require(testCase["threads"]?.stringValue)
      #expect(
        Swipe.bundleSwipeAction(.start).rawValue
          == testCase["expect"]?["start"]?.stringValue, caseName(testCase))
      #expect(
        Swipe.bundleSwipeAction(.end).rawValue
          == testCase["expect"]?["end"]?.stringValue, caseName(testCase))
      #expect(
        Swipe.bundleSwipeLabel(.snooze, threads: threads)
          == testCase["labels"]?["snooze"]?.stringValue, caseName(testCase))
      #expect(
        Swipe.bundleSwipeLabel(.done, threads: threads)
          == testCase["labels"]?["done"]?.stringValue, caseName(testCase))
    }
  }
}
