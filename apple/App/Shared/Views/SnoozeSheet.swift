import InboxCore
import SwiftUI

/// which time sheet it is: they share their steps but differ in their menu's look.
enum TimeSheetKind {
  /// the snooze sheet: learned times with their clock time, a todo's repeat rule.
  case snooze
  /// the schedule sheet: send times with their day and time.
  case schedule
}

/// where a time sheet is: its menu, the date step or a todo's repeat rule.
enum TimeSheetStep: Hashable {
  /// the rows.
  case menu
  /// the calendar and its time.
  case date
  /// a todo's repeat rule.
  case repeatRule

  /// the steps pushed over the menu to show this one.
  var path: [TimeSheetStep] { self == .menu ? [] : [self] }
}

/// the snooze sheet (and, as `.schedule`, the schedule sheet), as Android's.
///
/// It lists learned times, each with the time it picks, the last time picked by hand, then "Pick a
/// date & time": a calendar with the learned clock times for one tap and a Time row that opens the
/// system's 24-hour wheel under it, confirmed by the check. For a todo (`onRepeat`) a last row
/// edits its repeat rule, saved by its check. Each step is pushed in the sheet's own navigation
/// stack with only Back at its top left and the sheet as tall as the step; the menu alone has
/// Close. The rows are made afresh every half minute, and a pick that has passed (`onPick` returns
/// false) keeps the sheet open with fresh rows.
struct SnoozeSheet: View {
  /// what sheet it is.
  var kind: TimeSheetKind = .snooze
  /// the menu's heading.
  var heading: String
  /// the line under it: what is being snoozed or sent.
  var title: String
  /// the rows offered at a time.
  var rows: (Date) -> [TimeChoice]
  /// the learned clock times the date step offers at a time.
  var quickTimes: (Date) -> [SnoozeQuickTime] = { _ in [] }
  /// a todo's repeat rule, shown on the Repeat row.
  var repeatRule: TodoRepeat?
  /// saves a todo's repeat rule; nil offers no Repeat row.
  var onRepeat: ((TodoRepeatDraft) -> Void)?
  /// the step it opens on; the demo's screens open later ones.
  var openStep = TimeSheetStep.menu
  /// whether the date step opens with its time wheel showing; the demo's screens set it.
  var openClock = false
  /// the schedule sheet's "Mark the thread done" toggle, last on the menu; nil offers none.
  var markDone: Binding<Bool>?
  /// takes the time picked; false when it has passed, which keeps the sheet open.
  var onPick: (TimeChoice) -> Bool
  @State private var now = Date()
  // nil until a step is pushed or popped: `openStep`'s.
  @State private var pushed: [TimeSheetStep]?
  @State private var menuDetent = PresentationDetent.medium
  // the pushed step's height, measured, which its sheet fits.
  @State private var stepHeight: CGFloat?
  // whether the time wheel shows; nil until toggled: `openClock`'s.
  @State private var clockShown: Bool?
  // the date and clock picked; nil until changed, showing where the picker opens.
  @State private var pickedDay: Date?
  @State private var pickedClock: Date?
  @State private var draft: TodoRepeatDraft?
  @State private var closing = false
  @Environment(\.paper) private var paper
  @Environment(\.dismiss) private var dismiss

  /// how often the rows are made afresh while the sheet is open.
  private static let tick = Duration.seconds(30)
  private var path: Binding<[TimeSheetStep]> {
    Binding(get: { pushed ?? openStep.path }, set: { pushed = $0 })
  }

  var body: some View {
    NavigationStack(path: path) {
      menu
        .navigationDestination(for: TimeSheetStep.self) { step in
          switch step {
          case .menu: menu
          case .date: dateStep
          case .repeatRule: repeatStep
          }
        }
    }
    .tint(paper.accent)
    .presentationDetents(onMenu ? [.medium, .large] : [stepDetent], selection: detent)
    .presentationDragIndicator(.visible)
    .task {
      while !Task.isCancelled {
        try? await Task.sleep(for: Self.tick)
        now = Date()
      }
    }
  }

  private var onMenu: Bool { path.wrappedValue.isEmpty }

  private var stepDetent: PresentationDetent { stepHeight.map { .height($0) } ?? .large }

  private var detent: Binding<PresentationDetent> {
    Binding(
      get: { onMenu ? menuDetent : stepDetent },
      set: { picked in if onMenu { menuDetent = picked } })
  }

  private var clockOpen: Binding<Bool> {
    Binding(get: { clockShown ?? openClock }, set: { clockShown = $0 })
  }

  private var day: Date {
    pickedDay ?? Self.date(SnoozeSuggest.defaultCustomDate(now.epochMs)) ?? now
  }

  private var dayBinding: Binding<Date> {
    Binding(get: { day }, set: { pickedDay = $0 })
  }

  // the clock for `day`: where it opens (`SnoozeSuggest.customClockMinutes`) until turned.
  private var clock: Date {
    pickedClock
      ?? Self.on(
        day,
        clockMinutes: SnoozeSuggest.customClockMinutes(
          quickTimes(now), dateYmd: Self.ymd(day), now: now.epochMs))
  }

  private var clockBinding: Binding<Date> {
    Binding(get: { clock }, set: { pickedClock = $0 })
  }

  private var stepTitle: String { kind == .snooze ? title : heading }

  private var menu: some View {
    List {
      ForEach(rows(now)) { row in
        let soft = kind == .snooze ? row.source == .suggestion : row.learned
        Button {
          pick(row)
        } label: {
          LabeledContent {
            Text(
              kind == .snooze
                ? SnoozeSuggest.formatClock(row.date.epochMs)
                : TimeFormat.formatWakeTime(row.date.epochMs, now: now.epochMs)
            )
            .monospacedDigit()
          } label: {
            Label {
              Text(row.label).foregroundStyle(paper.text)
            } icon: {
              Image(systemName: row.symbol).foregroundStyle(ink(soft: soft))
            }
          }
        }
      }
      NavigationLink(value: TimeSheetStep.date) {
        Label {
          Text(kind == .snooze ? "Pick a date & time" : SendSuggest.pickDateTimeLabel)
        } icon: {
          Image(systemName: TimeChoices.pickSymbol).foregroundStyle(ink(soft: false))
        }
      }
      if onRepeat != nil {
        NavigationLink(value: TimeSheetStep.repeatRule) {
          Label {
            Text(repeatRule.map(TodoRepeatRules.repeatText) ?? "Repeat…")
          } icon: {
            Image(systemName: "repeat").foregroundStyle(ink(soft: false))
          }
        }
      }
      if let markDone {
        Toggle(isOn: markDone) {
          Label {
            Text(SendDone.scheduleDoneLabel)
          } icon: {
            Image(systemName: "checkmark").foregroundStyle(ink(soft: false))
          }
        }
      }
    }
    // rows straight on the sheet, not in groups inside it.
    .listStyle(.plain)
    .scrollContentBackground(.hidden)
    .navigationTitle(heading)
    .navigationSubtitle(title.trimmingCharacters(in: .whitespaces))
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .cancellationAction) {
        Button(role: .close) { dismiss() }
      }
    }
  }

  // a row's icon color: the snooze sheet's suggestions (the schedule sheet's learned times) in
  // their own color, the rest plain.
  private func ink(soft: Bool) -> Color {
    switch kind {
    case .snooze: soft ? paper.snooze : paper.textSecondary
    case .schedule: soft ? paper.accent : paper.textSecondary
    }
  }

  private var dateStep: some View {
    let quick = quickTimes(now)
    let picked = Self.on(day, clockMinutes: Self.clockMinutes(clock))
    return ScrollViewReader { scroller in
      dateForm(quick: quick)
        .onChange(of: clockOpen.wrappedValue, initial: true) { _, open in
          if open { withAnimation { scroller.scrollTo(ClockRow.wheelId, anchor: .bottom) } }
        }
    }
    .fitsSheet($stepHeight)
    .onAppear { pickedClock = nil }
    .navigationTitle("Pick a date")
    .navigationSubtitle(stepTitle)
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .confirmationAction) {
        Button(role: .confirm) { pick(TimeChoices.custom(picked)) }
          .disabled(picked <= now)
      }
    }
  }

  private func dateForm(quick: [SnoozeQuickTime]) -> some View {
    Form {
      Section {
        DatePicker(
          "Date", selection: dayBinding, in: Calendar.current.startOfDay(for: now)...,
          displayedComponents: [.date]
        )
        .datePickerStyle(.graphical)
      }
      Section {
        if !quick.isEmpty {
          HStack(spacing: 8) {
            ForEach(quick, id: \.clockMinutes) { quickTime in
              let time = TimeChoices.quickTime(quickTime.clockMinutes, on: day)
              Button {
                if let time { pick(TimeChoices.custom(time)) }
              } label: {
                Text(Self.clockText(quickTime.clockMinutes)).monospacedDigit()
                  .frame(maxWidth: .infinity)
              }
              .buttonStyle(.bordered)
              .disabled((time ?? now) <= now)
            }
          }
        }
        ClockRow(selection: clockBinding, open: clockOpen)
      }
    }
  }

  private var repeatStep: some View {
    let current = draft ?? initialDraft()
    return RepeatEditor(
      draft: current, quickTimes: quickTimes(now),
      onChange: { next in draft = next },
      onQuickTime: { at in saveRepeat(at) }
    )
    .fitsSheet($stepHeight)
    .navigationTitle("Repeat")
    .navigationSubtitle(title)
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .confirmationAction) {
        Button(role: .confirm) { saveRepeat(current.at) }
      }
    }
  }

  // latr's starting rule: every week on today's weekday (or day of the month), at the strongest
  // quick time.
  private func initialDraft() -> TodoRepeatDraft {
    if let repeatRule {
      return TodoRepeatDraft(
        every: repeatRule.every, unit: repeatRule.unit, weekday: repeatRule.weekday,
        monthDay: repeatRule.monthDay, at: repeatRule.at)
    } else {
      let calendar = Calendar.current
      // calendar's weekday counts from Sunday = 1; the rule's from Monday = 1.
      let weekday = (calendar.component(.weekday, from: now) + 5) % 7 + 1
      let best = quickTimes(now).max { left, right in left.weight < right.weight }
      return TodoRepeatDraft(
        every: 1, unit: .week, weekday: weekday, monthDay: calendar.component(.day, from: now),
        at: best.map { Self.clockText($0.clockMinutes) } ?? "09:00")
    }
  }

  private func saveRepeat(_ at: String) {
    guard !closing, let onRepeat else { return }
    let current = draft ?? initialDraft()
    closing = true
    onRepeat(
      TodoRepeatDraft(
        every: current.every, unit: current.unit, weekday: current.weekday,
        monthDay: current.monthDay, at: at))
    dismiss()
  }

  private func pick(_ choice: TimeChoice) {
    guard !closing else { return }
    if choice.date > Date(), onPick(choice) {
      closing = true
      dismiss()
    } else {
      now = Date()
    }
  }

  /// `HH:mm` of minutes after midnight.
  static func clockText(_ clockMinutes: Int) -> String {
    String(format: "%02d:%02d", clockMinutes / 60, clockMinutes % 60)
  }

  fileprivate static func clockMinutes(_ date: Date) -> Int {
    let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
    return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
  }

  fileprivate static func clockMinutes(_ at: String) -> Int {
    let parts = at.split(separator: ":").compactMap { Int($0) }
    return parts.count == 2 ? parts[0] * 60 + parts[1] : 9 * 60
  }

  // `clockMinutes` on `day`'s date, as typing that time would give.
  fileprivate static func on(_ day: Date, clockMinutes: Int) -> Date {
    TimeChoices.quickTime(clockMinutes, on: day) ?? day
  }

  private static func ymd(_ day: Date) -> String {
    let parts = Calendar.current.dateComponents([.year, .month, .day], from: day)
    return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
  }

  private static func date(_ ymd: String) -> Date? {
    let parts = ymd.split(separator: "-").compactMap { Int($0) }
    if parts.count == 3 {
      return Calendar.current.date(
        from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
    } else {
      return nil
    }
  }

}

/// the Time row, its `HH:mm` value in gray (the theme's color while open); a tap shows or hides the
/// system's 24-hour wheel under it, as Reminders' time row does.
private struct ClockRow: View {
  @Binding var selection: Date
  @Binding var open: Bool
  @Environment(\.paper) private var paper
  // `HH:mm` everywhere, whatever the region's clock.
  private static let clockLocale = Locale(identifier: "en_GB")
  /// the wheel's id, to scroll it into view.
  static let wheelId = "clock-wheel"

  var body: some View {
    Button {
      withAnimation { open.toggle() }
    } label: {
      LabeledContent {
        Text(SnoozeSheet.clockText(SnoozeSheet.clockMinutes(selection))).monospacedDigit()
          .foregroundStyle(open ? paper.accent : paper.textSecondary)
      } label: {
        Text("Time").foregroundStyle(paper.text)
      }
    }
    if open {
      DatePicker("Time", selection: $selection, displayedComponents: [.hourAndMinute])
        .datePickerStyle(.wheel)
        .labelsHidden()
        .environment(\.locale, Self.clockLocale)
        .frame(maxWidth: .infinity)
        .id(Self.wheelId)
    }
  }
}

/// a row with a menu of values, its value in gray as Settings' values are.
private struct ValueMenu<Value: Hashable>: View {
  var title: String
  var options: [(Value, String)]
  @Binding var selection: Value
  @Environment(\.paper) private var paper

  var body: some View {
    LabeledContent(title) {
      Menu {
        Picker(title, selection: $selection) {
          ForEach(options, id: \.0) { value, text in Text(text).tag(value) }
        }
      } label: {
        HStack(spacing: 4) {
          Text(options.first { value, _ in value == selection }?.1 ?? "")
          Image(systemName: "chevron.up.chevron.down").imageScale(.small)
        }
        .foregroundStyle(paper.textSecondary)
      }
    }
  }
}

extension View {
  /// reports the scrolling content's whole height, bars included, for a sheet that fits it, with
  /// less room above and below the groups than a page has.
  fileprivate func fitsSheet(_ height: Binding<CGFloat?>) -> some View {
    contentMargins(.vertical, 12, for: .scrollContent)
      .onScrollGeometryChange(for: CGFloat.self) { geometry in
        geometry.contentSize.height + geometry.contentInsets.top + geometry.contentInsets.bottom
      } action: { _, fitted in
        height.wrappedValue = fitted
      }
  }
}

/// latr's repeat editor: every 1–7 days, weeks or months, on a weekday or day of the month, at a
/// learned time or the Time row's wheel.
private struct RepeatEditor: View {
  var draft: TodoRepeatDraft
  var quickTimes: [SnoozeQuickTime]
  var onChange: (TodoRepeatDraft) -> Void
  var onQuickTime: (String) -> Void
  @State private var clockOpen = false

  private static let weekdayNames = [
    "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday",
  ]
  private static let maxEvery = 7
  private static let maxMonthDay = 31

  var body: some View {
    Form {
      Section {
        ValueMenu(
          title: "Every", options: (1...Self.maxEvery).map { count in (count, "\(count)") },
          selection: Binding(get: { draft.every }, set: { every in onChange(with(every: every)) }))
        Picker(
          "Unit",
          selection: Binding(get: { draft.unit }, set: { unit in onChange(with(unit: unit)) })
        ) {
          ForEach(TodoRepeatUnit.allCases, id: \.self) { unit in
            Text(draft.every > 1 ? "\(unit.rawValue)s" : unit.rawValue).tag(unit)
          }
        }
        .pickerStyle(.segmented)
        switch draft.unit {
        case .week:
          ValueMenu(
            title: "On",
            options: Self.weekdayNames.enumerated().map { index, name in (index + 1, name) },
            selection: Binding(
              get: { draft.weekday }, set: { weekday in onChange(with(weekday: weekday)) }))
        case .month:
          ValueMenu(
            title: "On",
            options: (1...Self.maxMonthDay).map { monthDay in (monthDay, "Day \(monthDay)") }
              + [(TodoRepeatRules.lastDay, "Last day")],
            selection: Binding(
              get: { draft.monthDay }, set: { monthDay in onChange(with(monthDay: monthDay)) }))
        case .day:
          EmptyView()
        }
      }
      Section("At") {
        if !quickTimes.isEmpty {
          HStack(spacing: 8) {
            ForEach(quickTimes, id: \.clockMinutes) { quickTime in
              let at = SnoozeSheet.clockText(quickTime.clockMinutes)
              Button {
                onQuickTime(at)
              } label: {
                Text(at).monospacedDigit().frame(maxWidth: .infinity)
              }
              .buttonStyle(.bordered)
            }
          }
        }
        ClockRow(
          selection: Binding(
            get: { SnoozeSheet.on(Date(), clockMinutes: SnoozeSheet.clockMinutes(draft.at)) },
            set: { clock in
              onChange(with(at: SnoozeSheet.clockText(SnoozeSheet.clockMinutes(clock))))
            }),
          open: $clockOpen)
      }
    }
  }

  private func with(
    every: Int? = nil, unit: TodoRepeatUnit? = nil, weekday: Int? = nil, monthDay: Int? = nil,
    at: String? = nil
  ) -> TodoRepeatDraft {
    TodoRepeatDraft(
      every: every ?? draft.every, unit: unit ?? draft.unit, weekday: weekday ?? draft.weekday,
      monthDay: monthDay ?? draft.monthDay, at: at ?? draft.at)
  }
}
