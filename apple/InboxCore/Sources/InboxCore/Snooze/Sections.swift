import Foundation

/// a heading in a list and the key that identifies it.
public struct SectionHead: Sendable, Hashable, Codable {
  /// key that identifies the heading.
  public let key: String
  /// heading text.
  public let title: String

  /// make a heading from its key and title.
  public init(key: String, title: String) {
    self.key = key
    self.title = title
  }
}

/// a run of items under one heading (TS `Section`).
public struct ListSection<Item> {
  /// the heading.
  public let head: SectionHead
  /// the items under it, in order.
  public var items: [Item]

  /// key that identifies the heading.
  public var key: String { head.key }
  /// heading text.
  public var title: String { head.title }
}

extension ListSection: Sendable where Item: Sendable {}
extension ListSection: Equatable where Item: Equatable {}
extension ListSection: Hashable where Item: Hashable {}

/// list section headings, looking back for mail and ahead for wake times
/// (`shared/src/sections.ts`).
public enum Sections {
  private static let monthNames = [
    "January", "February", "March", "April", "May", "June", "July", "August", "September",
    "October", "November", "December",
  ]
  private static let weekdayNames = [
    "Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday",
  ]

  /// the section a message date falls in, looking back from now.
  ///
  /// Today, Yesterday, This week (weeks start Sunday), This month, then one section per month for
  /// this year and last year ("October", "December 2025"), then one per year before that ("2024").
  /// Future dates count as today.
  public static func pastSection(_ epoch: Int64, now: Int64, timeZone: TimeZone = .current)
    -> SectionHead
  {
    let clock = WallClock(timeZone: timeZone)
    let date = clock.fields(epoch)
    let today = clock.fields(now)
    let distance = dayDistance(epoch, now, clock)
    if distance <= 0 {
      return SectionHead(key: "today", title: "Today")
    } else if distance == 1 {
      return SectionHead(key: "yesterday", title: "Yesterday")
    } else if epoch >= startOfWeek(now, clock) {
      return SectionHead(key: "week", title: "This week")
    } else if date.year == today.year && date.month == today.month {
      return SectionHead(key: "month", title: "This month")
    } else if date.year < today.year - 1 {
      return SectionHead(key: "year:\(date.year)", title: "\(date.year)")
    } else {
      return monthHead(date, today)
    }
  }

  /// the section a wake time falls in, looking ahead from now.
  ///
  /// Today (Tonight from 18:00), Tomorrow, "This Saturday" for the rest of this week, Next week,
  /// then one section per month. A time already past is due now, so it goes where now does: Today,
  /// or Tonight from 18:00.
  public static func futureSection(_ epoch: Int64, now: Int64, timeZone: TimeZone = .current)
    -> SectionHead
  {
    let clock = WallClock(timeZone: timeZone)
    let date = clock.fields(epoch)
    let today = clock.fields(now)
    let distance = dayDistance(now, epoch, clock)
    if epoch <= now || distance <= 0 {
      return (epoch <= now ? today : date).hour >= 18
        ? SectionHead(key: "tonight", title: "Tonight")
        : SectionHead(key: "today", title: "Today")
    } else if distance == 1 {
      return SectionHead(key: "tomorrow", title: "Tomorrow")
    }
    let nextWeek = clock.addDays(startOfWeek(now, clock), 7)
    if epoch < nextWeek {
      let weekday = weekdayNames[date.weekday]
      return SectionHead(key: "day:\(weekday)", title: "This \(weekday)")
    } else if epoch < clock.addDays(nextWeek, 7) {
      return SectionHead(key: "next-week", title: "Next week")
    } else {
      return monthHead(date, today)
    }
  }

  /// group already-sorted items into consecutive sections, keeping the input order.
  public static func sectionize<Item>(_ items: [Item], headOf: (Item) -> SectionHead)
    -> [ListSection<Item>]
  {
    var out: [ListSection<Item>] = []
    for item in items {
      let head = headOf(item)
      if let last = out.indices.last, out[last].key == head.key {
        out[last].items.append(item)
      } else {
        out.append(ListSection(head: head, items: [item]))
      }
    }
    return out
  }

  private static func monthHead(_ date: WallClock.Fields, _ now: WallClock.Fields) -> SectionHead {
    let name = monthNames[date.month]
    return SectionHead(
      key: "month:\(date.year)-\(date.month + 1)",
      title: date.year == now.year ? name : "\(name) \(date.year)")
  }

  /// sunday starting the week of `epoch`, at local midnight.
  private static func startOfWeek(_ epoch: Int64, _ clock: WallClock) -> Int64 {
    let day = clock.dateOnly(epoch)
    return clock.addDays(day, -clock.fields(day).weekday)
  }

  private static func dayDistance(_ from: Int64, _ to: Int64, _ clock: WallClock) -> Int {
    WallClock.roundToInt(
      Double(clock.dateOnly(to) - clock.dateOnly(from)) / Double(WallClock.dayMs))
  }
}
