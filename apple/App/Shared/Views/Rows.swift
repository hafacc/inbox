import InboxCore
import SwiftUI

/// a thread's row: avatar, senders with their marks and the date, then subject and snippet, the
/// email's todo, and the amber marker once a snooze ended.
struct ThreadListRow: View {
  /// the thread.
  var thread: ThreadSummary
  /// where it stands with its snooze.
  var status: RowSnooze
  /// the todo on its email.
  var todo: EmailTodo?
  /// what it says of its mail not sent yet.
  var draftMark: RowDraftMark?
  /// whether newer mail a filter kept out of the inbox reached it while snoozed.
  var stillSnoozed = false
  /// the account's address.
  var email: String
  /// the time the row is shown at.
  var now: Date
  /// selects or unselects the row, from a tap on its avatar.
  var onSelect: () -> Void = {}
  @Environment(\.paper) private var paper
  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    HStack(alignment: .center, spacing: 14) {
      SelectableAvatar(
        person: thread.senders.first ?? Person(name: "", email: "?"), size: 36, onSelect: onSelect)
      VStack(alignment: .leading, spacing: 3) {
        // at accessibility text sizes the date goes under the senders, so neither is cut short.
        StackedAtLargeSizes(typeSize, spacing: 8) {
          HStack(spacing: 0) {
            Text(PeopleFormat.sendersLabel(thread.senders, selfEmail: email))
              .font(AppFont.sender.weight(thread.unread ? .semibold : .medium))
              .lineLimit(1)
              .layoutPriority(-1)
            if let draftMark {
              Text(draftMark == .notSent ? "Not sent" : draftMark == .draft ? "Draft" : "Scheduled")
                .font(AppFont.sender.weight(.medium))
                .foregroundStyle(draftMark == .scheduled ? paper.accentStrong : paper.danger)
                .lineLimit(1)
                .padding(.leading, 8)
            }
            if thread.messageCount > 1 {
              Text("\(thread.messageCount)").font(.caption).foregroundStyle(paper.faint)
                .padding(.leading, 8)
            }
            if thread.isImportant {
              ImportantMark(filled: true).foregroundStyle(paper.accent)
                .frame(width: 14, height: 14)
                .padding(.leading, 8)
                .accessibilityElement()
                .accessibilityLabel("Important")
            }
            if thread.isPinned {
              Image(systemName: "pin").font(.system(size: 11)).foregroundStyle(paper.accent)
                .padding(.leading, 8)
                .accessibilityLabel("Pinned")
            }
          }
          if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
          if case .snoozed(let wake) = status {
            Label(TimeFormat.formatWakeTime(wake.epochMs, now: now.epochMs), systemImage: "clock")
              .labelStyle(.titleAndIcon)
              .font(.subheadline.weight(.semibold))
              .foregroundStyle(paper.onSnoozeSoft)
          } else {
            Text(TimeFormat.formatListDate(thread.lastDate.epochMs, now: now.epochMs))
              .font(.subheadline.weight(thread.unread ? .semibold : .regular))
              .foregroundStyle(thread.unread ? paper.text : paper.faint)
              .monospacedDigit()
          }
        }
        HStack(spacing: 6) {
          if thread.encrypted {
            Image(systemName: "lock")
              .font(.system(size: 12, weight: .medium))
              .foregroundStyle(paper.lock)
              .accessibilityLabel("Encrypted")
          }
          Text(
            styledRuns([
              (
                thread.shownSubject, Font.subheadline.weight(thread.unread ? .semibold : .regular),
                thread.unread ? paper.text : paper.textSecondary
              ),
              (
                thread.shownSnippet.isEmpty ? "" : "  \(thread.shownSnippet)",
                Font.subheadline,
                paper.faint
              ),
            ])
          )
          .lineLimit(1)
        }
        if let todo, !todo.text.isEmpty {
          EmailTodoLine(text: todo.text)
        }
        if stillSnoozed {
          Text("New message · still snoozed").font(.footnote)
            .foregroundStyle(paper.textSecondary).lineLimit(1)
        }
        if case .lapsed(let wake) = status {
          SnoozedMarker(text: TimeFormat.lapsedMarker(wake.epochMs, now: now.epochMs))
            .padding(.top, 4)
        }
      }
    }
    .padding(.vertical, 8)
    .contentShape(Rectangle())
  }
}

/// a thread as its row's context menu previews it, as Mail's: its senders and date, the subject
/// whole, and more of its newest words than the row has room for.
struct ThreadPreview: View {
  /// the thread.
  var thread: ThreadSummary
  /// the account's address.
  var email: String
  /// the time it is shown at.
  var now: Date
  @Environment(\.paper) private var paper

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(alignment: .firstTextBaseline) {
        Text(PeopleFormat.sendersLabel(thread.senders, selfEmail: email))
          .font(.headline)
          .foregroundStyle(paper.text)
          .lineLimit(1)
        Spacer(minLength: 8)
        Text(TimeFormat.formatListDate(thread.lastDate.epochMs, now: now.epochMs))
          .font(.subheadline)
          .foregroundStyle(paper.textSecondary)
          .monospacedDigit()
      }
      Text(thread.shownSubject)
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(paper.text)
        .lineLimit(3)
      if !thread.shownSnippet.isEmpty {
        Text(thread.shownSnippet)
          .font(.subheadline)
          .foregroundStyle(paper.textSecondary)
          .lineLimit(8)
      }
    }
    .padding(16)
    .frame(width: 340, alignment: .leading)
    .background(paper.card)
  }
}

/// its content side by side, or one under another at accessibility text sizes.
struct StackedAtLargeSizes<Content: View>: View {
  private var typeSize: DynamicTypeSize
  private var spacing: CGFloat
  private var content: Content

  /// lays out `content` for text size `typeSize`, `spacing` apart side by side.
  init(_ typeSize: DynamicTypeSize, spacing: CGFloat, @ViewBuilder content: () -> Content) {
    self.typeSize = typeSize
    self.spacing = spacing
    self.content = content()
  }

  var body: some View {
    let layout =
      typeSize.isAccessibilitySize
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
      : AnyLayout(HStackLayout(spacing: spacing))
    layout { content }
  }
}

/// a row's avatar that selects the row when tapped.
struct SelectableAvatar: View {
  /// the person shown.
  var person: Person
  /// the circle's size.
  var size: CGFloat
  /// selects or unselects the row.
  var onSelect: () -> Void

  var body: some View {
    Button(action: onSelect) {
      Avatar(person: person, size: size)
    }
    .buttonStyle(.borderless)
    .accessibilityLabel("Select")
  }
}

/// an email's todo under its row's snippet, behind a dashed line: one line of its text, which
/// VoiceOver reads as a todo; a tap falls through to the row.
struct EmailTodoLine: View {
  /// the todo's text, with latr's style markers.
  var text: String
  @Environment(\.paper) private var paper
  @Environment(\.labelTagTones) private var labelTagTones

  var body: some View {
    Text(
      TodoStyling.styled(
        text, font: Font.footnote, color: paper.text, paper: paper, tagTones: labelTagTones)
    )
    .lineLimit(1)
    .accessibilityLabel("Todo: \(text)")
    .padding(.top, 5)
    .frame(maxWidth: .infinity, alignment: .leading)
    .overlay(alignment: .top) {
      Line().stroke(paper.border, style: StrokeStyle(lineWidth: 1, dash: [3])).frame(height: 1)
    }
    .padding(.top, 2)
  }
}

/// the Todos view's row for an email's todo, as Android's `EmailTodoRow`: a mail mark (which
/// selects it, as an avatar does) and the todo's text; a tap opens the email.
struct EmailTodoRow: View {
  /// the todo.
  var todo: EmailTodo
  /// selects or unselects the row.
  var onSelect: () -> Void
  @Environment(\.paper) private var paper
  @Environment(\.labelTagTones) private var labelTagTones

  var body: some View {
    HStack(spacing: 14) {
      Button(action: onSelect) {
        Image(systemName: "envelope")
          .font(.system(size: 16))
          .foregroundStyle(paper.accent)
          .frame(width: 36, height: 36)
          .background(paper.accentSoft, in: Circle())
      }
      .buttonStyle(.borderless)
      .accessibilityLabel("Select the email's todo")
      Text(
        TodoStyling.styled(
          todo.text, font: Font.body, color: paper.text, paper: paper, tagTones: labelTagTones)
      )
      .padding(.vertical, 4)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .padding(.vertical, 6)
    .contentShape(Rectangle())
    .accessibilityHint("Open the email")
  }
}

/// the open email's todo at the top of its messages' card, as Android's `EmailTodoLine` there.
///
/// A tap opens its text to edit in place, the cursor where the tap landed; cleared out, the todo is
/// deleted with undo, and a new one never saved just goes. Links open on a tap.
struct ThreadTodoLine: View {
  /// the session's mail.
  var model: MailModel
  /// the todo.
  var todo: EmailTodo
  @State private var probe = TodoTextProbe()
  @State private var caret: Int?
  @Environment(\.paper) private var paper
  @Environment(\.openURL) private var openURL

  var body: some View {
    let editing = model.editingTodoId == todo.id
    Group {
      #if os(iOS)
        TodoTextView(
          text: todo.text, look: TodoTextLook(style: .footnote, color: paper.text), links: true,
          editing: editing, caret: caret, probe: probe,
          suggest: { text, prefix in model.suggestTags(text: text, prefix: prefix) },
          onPickTag: { model.recordTagUse([$0]) },
          onChange: { model.editTodoText(todo.id, $0) },
          onEndEditing: { model.finishTodoEdit(todo.id) }
        )
      #else
        Text(todo.text)
      #endif
    }
    .frame(maxWidth: .infinity, minHeight: 20, alignment: .leading)
    .contentShape(Rectangle())
    .onTapGesture(coordinateSpace: .global) { point in
      guard !editing else { return }
      if let url = probe.linkAt(point) {
        openURL(url)
      } else {
        caret = probe.caretAt(point)
        model.startEditingTodo(todo.id)
      }
    }
    .accessibilityLabel("Todo: \(todo.text)")
    .accessibilityAction(named: "Edit todo") { model.startEditingTodo(todo.id) }
  }
}

/// a horizontal line across its frame's top.
struct Line: Shape {
  /// the line along the top of `rect`.
  func path(in rect: CGRect) -> Path {
    Path { path in
      path.move(to: CGPoint(x: rect.minX, y: rect.minY))
      path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
    }
  }
}

/// what a todo row's text can tell from a press, in window points.
///
/// That is where in the text it landed and which link is under it. The text view fills these in
/// while it is on screen.
@MainActor
final class TodoTextProbe {
  /// where in the text a press landed, nil off the text.
  var caretAt: (CGPoint) -> Int? = { _ in nil }
  /// the link under a press, nil off one.
  var linkAt: (CGPoint) -> URL? = { _ in nil }
}

/// a todo's row, as Android's `TodoRow`.
///
/// It shows its mark (which selects it, as a thread's avatar does), its text in full, edited in
/// place on a tap with the cursor where the tap landed, its repeat rule, and on the right its wake
/// time while snoozed or the day it was done. The mark is a small dot, a clock while snoozed, a pin
/// while pinned, and a green check that fills in once done. A tap on a link opens it, unless rows
/// are being selected.
struct TodoRow: View {
  /// the session's mail, which the editor types into.
  var model: MailModel
  /// the todo.
  var todo: Todo
  /// where it stands with its snooze.
  var status: RowSnooze
  /// whether any row is selected, so a tap selects rather than edits.
  var selecting = false
  /// what the row's text tells from a press.
  var probe: TodoTextProbe
  /// selects or unselects it, from its mark or a tap while selecting.
  var onSelect: () -> Void
  /// where the cursor starts once a tap opens the text, until that edit ends.
  @State private var caret: Int?
  @Environment(\.paper) private var paper
  @Environment(\.openURL) private var openURL

  var body: some View {
    let done = todo.done
    let editing = model.editingTodoId == todo.id
    HStack(alignment: .top, spacing: 14) {
      Button(action: onSelect) {
        TodoMark(done: done, snoozed: status.isSnoozed && !done, pinned: todo.pinned && !done)
          // as wide as a thread's avatar, so the rows' text lines up.
          .frame(width: 36, height: 44)
          .contentShape(Rectangle())
      }
      .buttonStyle(.borderless)
      .accessibilityLabel("Select")
      .padding(.top, 2)
      VStack(alignment: .leading, spacing: 3) {
        text(editing: editing, done: done)
        if !done, let rule = todo.repeat {
          HStack(spacing: 4) {
            Image(systemName: "repeat").font(.system(size: 11, weight: .medium))
            Text(TodoRepeatRules.repeatText(rule)).font(.footnote).lineLimit(1)
          }
          .foregroundStyle(paper.textSecondary)
        }
        if case .lapsed(let wake) = status {
          SnoozedMarker(text: TimeFormat.lapsedMarker(wake.epochMs, now: model.now.epochMs))
            .padding(.top, 4)
        }
      }
      .padding(.vertical, 12)
      .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
      Group {
        if case .snoozed(let wake) = status {
          Label(
            TimeFormat.formatWakeTime(wake.epochMs, now: model.now.epochMs), systemImage: "clock"
          )
          .font(.caption.weight(.semibold))
          .foregroundStyle(paper.onSnoozeSoft)
        } else if done {
          Text(TimeFormat.formatListDate(TodoRules.doneTodoDate(todo), now: model.now.epochMs))
            .font(.caption)
            .foregroundStyle(paper.textSecondary)
            .monospacedDigit()
        }
      }
      .padding(.top, 15)
    }
    .contentShape(Rectangle())
    .onTapGesture(coordinateSpace: .global) { point in
      if selecting {
        onSelect()
      } else if editing {
        return
      } else if let url = probe.linkAt(point) {
        openURL(url)
      } else {
        caret = probe.caretAt(point)
        model.startEditingTodo(todo.id)
      }
    }
    .accessibilityAction(named: selecting ? "Select" : "Edit") {
      if selecting { onSelect() } else { model.startEditingTodo(todo.id) }
    }
    // an edit not started by a tap puts the cursor at the end.
    .onChange(of: editing) { _, now in
      if !now { caret = nil }
    }
  }

  @ViewBuilder
  private func text(editing: Bool, done: Bool) -> some View {
    let look = TodoTextLook(
      style: .body, color: done ? paper.textSecondary : paper.text, struck: done)
    #if os(iOS)
      // while typing, the row is placed by a held copy; the text is the typed one.
      TodoTextView(
        text: editing ? model.shownTodoText(todo.id) ?? todo.text : todo.text, look: look,
        links: !selecting, editing: editing, caret: caret,
        continues: editing && model.startsTodoAbove(todo.id), probe: probe,
        suggest: { text, prefix in model.suggestTags(text: text, prefix: prefix) },
        onPickTag: { model.recordTagUse([$0]) },
        onChange: { model.editTodoText(todo.id, $0) },
        onEnter: { text in
          !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && model.newTodoAbove(todo.id)
        },
        onEndEditing: { model.finishTodoEdit(todo.id) }
      )
    #else
      Text(todo.text)
    #endif
  }
}

/// a todo's mark: a small dot, a clock while snoozed, a pin while pinned, and a green check filling
/// from its middle once done.
struct TodoMark: View {
  /// whether it is done.
  var done: Bool
  /// whether it is snoozed, and not done.
  var snoozed: Bool
  /// whether it is pinned, and not done.
  var pinned: Bool
  @Environment(\.paper) private var paper

  var body: some View {
    ZStack {
      if !done && snoozed {
        Image(systemName: "clock").font(.system(size: 17)).foregroundStyle(paper.snooze)
      } else if !done && pinned {
        Image(systemName: "pin").font(.system(size: 17)).foregroundStyle(paper.accent)
      } else if !done {
        Circle().fill(paper.borderStrong).frame(width: 8, height: 8)
      }
      Circle().fill(paper.done).frame(width: 20, height: 20)
        .scaleEffect(done ? 1 : 0.01)
      Image(systemName: "checkmark").font(.system(size: 11, weight: .bold))
        .foregroundStyle(paper.onDone)
        .opacity(done ? 1 : 0)
    }
    .frame(width: 22, height: 22)
    .animation(.easeOut(duration: 0.2), value: done)
  }
}

/// a bundle's row, as Android's `LabelGroupHead`: the label's mark and name, how many threads and
/// todos it holds (unread in the accent, "+" while Gmail has more), its newest date, and who and
/// what it holds (`Bundles.bundleLine`); a tap opens its own screen.
struct BundleRow: View {
  /// the bundle's label, when known.
  var label: MailLabel?
  /// the label's name.
  var name: String
  /// the bundle's header row.
  var header: ListBundleRow<ListItem, ListItem>
  /// the account's address.
  var email: String
  /// the time the row is shown at.
  var now: Date
  @Environment(\.paper) private var paper

  var body: some View {
    let threads = header.threads.compactMap { thread -> ThreadSummary? in
      if case .thread(let summary, _, _) = thread.data { summary } else { nil }
    }
    let todos = header.todos.compactMap { todo -> Todo? in
      if case .todo(let todo, _) = todo.data { todo } else { nil }
    }
    let unread = threads.filter(\.unread).count
    let counts = Bundles.bundleCounts(
      threads: threads.count, unread: unread, more: header.more, todos: todos.count)
    var people: [Person] = []
    for thread in threads {
      if let sender = thread.senders.first, !people.contains(where: { $0.id == sender.id }) {
        people.append(sender)
      }
    }
    let names = people.map { PeopleFormat.sendersLabel([$0], selfEmail: email) }.joined(
      separator: ", ")
    // in the bundle's own order, todos among the emails by their time.
    let line = Bundles.bundleLine(
      header.items.map { item in
        let data: ListItem =
          switch item {
          case .thread(let thread): thread.data
          case .todo(let todo): todo.data
          }
        return switch data {
        case .thread(let thread, _, _): BundleLineItem(text: thread.shownSubject, todo: false)
        case .todo(let todo, _): BundleLineItem(text: todo.text, todo: true)
        case .bundle: BundleLineItem(text: "", todo: false)
        }
      })
    // a bundle whose threads and todos are all gone stays until it closes, with no date.
    let newest = (threads.map { $0.lastDate.epochMs } + todos.map { TodoRules.todoListDate($0) })
      .max()
    return HStack(spacing: 14) {
      if let label {
        LabelMark(label: label, size: 36)
      } else {
        Circle().fill(paper.muted).frame(width: 36, height: 36)
      }
      VStack(alignment: .leading, spacing: 2) {
        HStack(spacing: 6) {
          Text(name).font(AppFont.sender.weight(unread > 0 ? .semibold : .medium)).lineLimit(1)
          Text(counts.unread ?? counts.threads)
            .font(.footnote.weight(unread > 0 ? .semibold : .regular))
            .foregroundStyle(unread > 0 ? paper.accentStrong : paper.faint)
          Spacer(minLength: 0)
          if let newest {
            Text(TimeFormat.formatListDate(newest, now: now.epochMs))
              .font(.subheadline.weight(unread > 0 ? .semibold : .regular))
              .foregroundStyle(unread > 0 ? paper.text : paper.faint)
          }
        }
        Text(styledRuns([(names, Font.subheadline, paper.textSecondary)]) + lineText(line))
          .lineLimit(1)
      }
    }
    .padding(.vertical, 10)
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
    .accessibilityHint("Open")
  }

  // the names after the senders, joined by " · ", a todo's tags on muted chips.
  private func lineText(_ line: [[PlainPiece]]) -> AttributedString {
    var whole = AttributedString()
    for (index, pieces) in line.enumerated() {
      whole += AttributedString(index == 0 ? "  " : " · ")
      for piece in pieces {
        let run = AttributedString(piece.text)
        whole += piece.tag ? TodoStyling.chip(run, color: paper.faint) : run
      }
    }
    whole.font = Font.subheadline
    whole.foregroundColor = paper.faint
    return whole
  }
}

/// runs of text, each in its own font and color, as one attributed string.
func styledRuns(_ runs: [(String, Font, Color)]) -> AttributedString {
  var whole = AttributedString()
  for (text, font, color) in runs where !text.isEmpty {
    var run = AttributedString(text)
    run.font = font
    run.foregroundColor = color
    whole += run
  }
  return whole
}

/// each todo row's probe, by todo id, kept while the list is.
@MainActor
final class TodoTextProbes {
  private var byId: [String: TodoTextProbe] = [:]

  /// the probe of the row of todo `id`.
  func probe(_ id: String) -> TodoTextProbe {
    if let probe = byId[id] {
      return probe
    } else {
      let probe = TodoTextProbe()
      byId[id] = probe
      return probe
    }
  }
}

/// what a held link offers, as Android's `LINK_ITEMS`: Open, Copy link and Share.
enum LinkActions {
  /// the link's address as a menu names it, without its scheme.
  static func shownAddress(_ url: URL) -> String {
    shownAddress(url.absoluteString)
  }

  /// the address `text` as a menu names it, without its scheme.
  static func shownAddress(_ text: String) -> String {
    for scheme in ["https://", "http://"] where text.hasPrefix(scheme) {
      return String(text.dropFirst(scheme.count))
    }
    return text
  }

  /// open, Copy link and Share for `url`; `notice` says when no app opens it.
  @MainActor
  static func items(_ url: URL, notice: (@MainActor (String) -> Void)? = nil) -> [ItemAction] {
    [
      ItemAction(id: "open", label: "Open", symbol: "arrow.up.forward.square") {
        #if os(iOS)
          Task {
            if await !UIApplication.shared.open(url) { notice?("No app opens this link") }
          }
        #endif
      },
      ItemAction(id: "copy", label: "Copy link", symbol: "doc.on.doc") {
        #if os(iOS)
          UIPasteboard.general.url = url
        #endif
      },
      ItemAction(id: "share", label: "Share", symbol: "square.and.arrow.up") {
        #if os(iOS)
          share(url)
        #endif
      },
    ]
  }

  #if os(iOS)
    /// VoiceOver's Open link, Copy link and Share for each of `urls`, naming the link when there
    /// are several, as Android's `linkAccessibilityActions`.
    @MainActor
    static func accessibilityActions(_ urls: [URL]) -> [UIAccessibilityCustomAction] {
      urls.flatMap { url in
        let name = urls.count > 1 ? " \(shownAddress(url))" : ""
        let spoken = ["open": "Open link", "copy": "Copy link", "share": "Share"]
        return items(url).map { item in
          UIAccessibilityCustomAction(name: (spoken[item.id] ?? item.label) + name) { _ in
            item.run()
            return true
          }
        }
      }
    }

    @MainActor
    private static func share(_ url: URL) {
      let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
      guard var top = scenes.flatMap(\.windows).first(where: \.isKeyWindow)?.rootViewController
      else { return }
      while let presented = top.presentedViewController { top = presented }
      top.present(
        UIActivityViewController(activityItems: [url], applicationActivities: nil), animated: true)
    }
  #endif
}
