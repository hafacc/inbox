import Foundation
import Testing

@testable import InboxCore

// android's SnoozeRemindersTest, case for case.
@Suite struct SnoozeRemindersTests {
  let zone = TimeZone(identifier: "America/New_York")!
  // 2026-11-12T09:00:00 in New York.
  let nine: Int64 = 1_794_492_000_000
  let hour: Int64 = 3_600_000

  @Test func notifiesWhatEndedSinceTheLastCheckAndWaitsOnTheEarliestAhead() {
    let before = SnoozeEnd(itemId: "before", until: "2026-11-12T07:00:00")
    let ended = SnoozeEnd(itemId: "ended", until: "2026-11-12T08:30:00")
    let now = SnoozeEnd(itemId: "now", until: "2026-11-12T09:00:00")
    let later = SnoozeEnd(itemId: "later", until: "2026-11-13T09:00:00")
    let sooner = SnoozeEnd(itemId: "sooner", until: "2026-11-12T12:00:00")
    let check = SnoozeReminders.checkSnoozes(
      [later, now, before, sooner, ended], since: LastCheck(at: nine - hour, timeZone: zone),
      now: nine, timeZone: zone)
    #expect(check.ended == [ended, now])
    #expect(check.next == sooner)
    #expect(check.next?.endsAt(zone) == nine + 3 * hour)
  }

  @Test func afterFlyingEastASnoozeWhoseWallTimePassedIsNotified() {
    // last checked at 07:00 in New York; now 13:00 in London, five hours ahead.
    let london = TimeZone(identifier: "Europe/London")!
    let passed = SnoozeEnd(itemId: "passed", until: "2026-11-12T10:00:00")
    let ahead = SnoozeEnd(itemId: "ahead", until: "2026-11-12T14:00:00")
    let check = SnoozeReminders.checkSnoozes(
      [passed, ahead], since: LastCheck(at: nine - 2 * hour, timeZone: zone), now: nine - hour,
      timeZone: london)
    #expect(check.ended == [passed])
    #expect(check.next == ahead)
  }

  @Test func afterFlyingWestASnoozeAlreadyNotifiedIsNotNotifiedAgain() {
    // last checked at 10:30 in London; now 10:30 in New York, five hours behind.
    let london = TimeZone(identifier: "Europe/London")!
    let notified = SnoozeEnd(itemId: "notified", until: "2026-11-12T10:00:00")
    let check = SnoozeReminders.checkSnoozes(
      [notified], since: LastCheck(at: nine - 3 * hour - hour / 2, timeZone: london),
      now: nine + hour + hour / 2, timeZone: zone)
    #expect(check.ended.isEmpty)
  }

  @Test func theFirstCheckOnlyWaits() {
    let ended = SnoozeEnd(itemId: "ended", until: "2026-11-12T08:30:00")
    let check = SnoozeReminders.checkSnoozes([ended], since: nil, now: nine, timeZone: zone)
    #expect(check == SnoozeCheck(ended: [], next: nil))
  }

  @Test func anEndedSnoozeReadsLikeAPushedNotification() {
    let content = SnoozeReminders.threadEndedContent(
      subject: "Lunch?", encrypted: false, sender: "Ana")
    #expect(content == SnoozeEndedContent(title: "Lunch?", body: "Back from snooze · Ana"))
    #expect(
      SnoozeReminders.threadEndedContent(subject: "...", encrypted: true, sender: "Ana").title
        == "Encrypted message")
    #expect(
      SnoozeReminders.threadEndedContent(subject: nil, encrypted: false, sender: nil)
        == SnoozeEndedContent(title: "(no subject)", body: "Back from snooze · Someone"))
  }

  private func todo(_ change: (inout [String: JSONValue]) -> Void = { _ in }) -> Todo {
    var data: [String: JSONValue] = [
      "text": .string("Call *Sam* #home"), "state": .string("ACTIVE"),
      "snoozeUntil": .string("2026-11-12T08:30:00"), "deleted": .bool(false),
    ]
    change(&data)
    return TodoRules.readTodo(id: "a", data: data, now: 0)
  }

  @Test func aTodoWaitsOnItsSnoozeUntilItIsDoneOrDeleted() {
    #expect(
      SnoozeReminders.todoSnoozeEnd(todo())
        == SnoozeEnd(itemId: "todo:a", until: "2026-11-12T08:30:00"))
    #expect(SnoozeReminders.todoSnoozeEnd(todo { $0["state"] = .string("DONE") }) == nil)
    #expect(SnoozeReminders.todoSnoozeEnd(todo { $0["deleted"] = .bool(true) }) == nil)
    #expect(SnoozeReminders.todoSnoozeEnd(todo { $0["snoozeUntil"] = .null }) == nil)
    #expect(SnoozeReminders.todoId(of: SnoozeReminders.todoItemId("a")) == "a")
    #expect(SnoozeReminders.todoId(of: "18c2f0a1b2c3d4e5") == nil)
  }

  @Test func aTodosNotificationShowsItsTextWithoutMarkers() {
    #expect(
      SnoozeReminders.todoEndedContent(text: "Call *Sam* #home")
        == SnoozeEndedContent(title: "Call Sam #home", body: "Back from snooze"))
    #expect(SnoozeReminders.todoEndedContent(text: "  ").title == "Todo")
  }
}
