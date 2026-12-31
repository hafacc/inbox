import Foundation
import Testing

@testable import InboxCore

// android's NotificationRulesTest, case for case.
@Suite struct NotificationRulesTests {
  let zone = TimeZone(identifier: "America/New_York")!
  let arrived: Int64 = 1_800_000_000_000

  func thread(lastDate: Int64? = nil, inInbox: Bool = true, unread: Bool = true) -> NotifiedThread {
    NotifiedThread(lastDate: lastDate ?? arrived, inInbox: inInbox, unread: unread)
  }

  func epoch(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> Int64 {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = zone
    let date = calendar.date(
      from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    return Int64(date.timeIntervalSince1970 * 1000)
  }

  @Test func readsAClearPush() {
    #expect(
      NotificationRules.parseClear([
        "kind": "clear", "account": "me@gmail.example.com", "threadIds": "t1, t2,",
      ]) == ClearPush(account: "me@gmail.example.com", threadIds: ["t1", "t2"]))
    #expect(NotificationRules.parseClear(["kind": "clear", "threadIds": ""]) == nil)
    #expect(NotificationRules.parseClear(["kind": "message", "threadIds": "t1"]) == nil)
  }

  @Test func aNotificationGoesOnceItsThreadIsReadOutOfTheInboxOrSnoozed() {
    #expect(
      !NotificationRules.mailNotificationStale(arrivedAt: arrived, thread: thread(), snoozed: false)
    )
    #expect(
      NotificationRules.mailNotificationStale(
        arrivedAt: arrived, thread: thread(unread: false), snoozed: false))
    #expect(
      NotificationRules.mailNotificationStale(
        arrivedAt: arrived, thread: thread(inInbox: false), snoozed: false))
    #expect(
      NotificationRules.mailNotificationStale(arrivedAt: arrived, thread: thread(), snoozed: true))
    #expect(
      NotificationRules.mailNotificationStale(
        arrivedAt: arrived, thread: thread(lastDate: arrived + 1, unread: false), snoozed: false))
  }

  @Test func aSummaryFromBeforeTheMailCameOrNoneKeepsIt() {
    #expect(
      !NotificationRules.mailNotificationStale(
        arrivedAt: arrived, thread: thread(lastDate: arrived - 1, unread: false), snoozed: false))
    #expect(
      !NotificationRules.mailNotificationStale(arrivedAt: arrived, thread: nil, snoozed: true))
  }

  @Test func snoozePicksTheFirstSuggestionTheSheetShowsInTheFuture() {
    let now = epoch(2026, 11, 14, 9, 0)
    let learned = SnoozeDevicePartition(
      deviceId: "", sets: ["D0@1500__D0_h3": SnoozeSetEntry(count: 2, bumpedAt: now)])
    let picked = NotificationRules.notificationSnoozeTime(stats: learned, now: now, timeZone: zone)
    #expect(picked > now)
  }

  @Test func withNothingLearnedSnoozePicksTheLastCustomTimeElseWhereItsPickerOpens() {
    let now = epoch(2026, 11, 14, 9, 5)
    let evening = epoch(2026, 11, 14, 18, 0)
    let custom = SnoozeDevicePartition(
      deviceId: "", lastCustom: SnoozeLastCustom(target: evening, at: now - 1))
    #expect(
      NotificationRules.notificationSnoozeTime(stats: custom, now: now, timeZone: zone) == evening)
    let empty = SnoozeDevicePartition(deviceId: "")
    #expect(
      NotificationRules.notificationSnoozeTime(stats: empty, now: now, timeZone: zone)
        == epoch(2026, 11, 14, 9, 15))
    #expect(
      NotificationRules.notificationSnoozeTime(
        stats: empty, now: epoch(2026, 11, 14, 23, 50), timeZone: zone)
        == epoch(2026, 11, 15, 0, 0))
  }

  @Test func theSnoozeCaptionSaysTheTimeWithTheWeekdayWhenNotToday() {
    let now = epoch(2026, 11, 14, 9, 0)
    #expect(
      NotificationRules.snoozeActionLabel(epoch(2026, 11, 14, 18, 0), now: now, timeZone: zone)
        == "Snooze until 18:00")
    #expect(
      NotificationRules.snoozeActionLabel(epoch(2026, 11, 16, 8, 5), now: now, timeZone: zone)
        == "Snooze until Mon 08:05")
  }
}
