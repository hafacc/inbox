import Foundation
import Testing

@testable import InboxCore

/// android's `SnoozeSuggestionsTest` cases for where the custom picker opens.
@Suite struct SnoozePickerTests {
  @Test func customTimeDefaultsToTheNextQuarterHourStrictlyAfterNow() {
    #expect(SnoozeSuggest.nextQuarterHour(9 * 60) == 9 * 60 + 15)
    #expect(SnoozeSuggest.nextQuarterHour(9 * 60 + 17) == 9 * 60 + 30)
    #expect(SnoozeSuggest.nextQuarterHour(23 * 60 + 50) == 0)
  }

  @Test func customDateMovesToTomorrowOnceTheNextQuarterHourWrapsMidnight() {
    let clock = WallClock(timeZone: newYork)
    #expect(
      SnoozeSuggest.defaultCustomDate(clock.make(2026, 8, 21, 23, 44), timeZone: newYork)
        == "2026-09-21")
    #expect(
      SnoozeSuggest.defaultCustomDate(clock.make(2026, 8, 21, 23, 45), timeZone: newYork)
        == "2026-09-22")
  }

  @Test func customClockOpensOnTheStrongestQuickTimeWhileAhead() {
    let clock = WallClock(timeZone: newYork)
    let quickTimes = [
      SnoozeQuickTime(clockMinutes: 8 * 60, weight: 3),
      SnoozeQuickTime(clockMinutes: 18 * 60, weight: 5),
    ]
    let morning = clock.make(2026, 8, 21, 9, 5)
    #expect(
      SnoozeSuggest.customClockMinutes(
        quickTimes, dateYmd: "2026-09-21", now: morning, timeZone: newYork) == 18 * 60)
    let evening = clock.make(2026, 8, 21, 19, 5)
    #expect(
      SnoozeSuggest.customClockMinutes(
        quickTimes, dateYmd: "2026-09-21", now: evening, timeZone: newYork) == 19 * 60 + 15)
    #expect(
      SnoozeSuggest.customClockMinutes(
        quickTimes, dateYmd: "2026-09-22", now: evening, timeZone: newYork) == 18 * 60)
    #expect(
      SnoozeSuggest.customClockMinutes(
        [], dateYmd: "2026-09-22", now: evening, timeZone: newYork) == 19 * 60 + 15)
  }

  @Test func doneTodoDateIsItsOwnKeysTime() {
    var todo = TodoRules.newTodo(id: "a", text: "x", now: 1_000)
    #expect(TodoRules.doneTodoDate(todo) == 1_000)
    todo.position = TodoPosition.timeKey(5_000) + TodoPosition.idKey("a")
    #expect(TodoRules.doneTodoDate(todo) == 5_000)
  }
}
