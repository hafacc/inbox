import InboxCore
import SwiftUI

/// the gap between the open thread and one drawn beside it while a swipe moves them, as Android's.
let threadPageGap: CGFloat = 12

/// a thread's subject atop its messages, as Mail's message view, wrapping to show it whole.
struct ThreadSubject: View {
  /// the subject.
  var subject: String
  @Environment(\.paper) private var paper

  var body: some View {
    Text(subject)
      .font(.title2.weight(.bold))
      .foregroundStyle(paper.text)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 16)
      .padding(.top, 8)
      .accessibilityAddTraits(.isHeader)
  }
}

/// the line between a thread's messages, from the text's margin to the screen's edge.
struct MessageDivider: View {
  @Environment(\.paper) private var paper

  var body: some View {
    Divider().overlay(paper.separator).padding(.leading, 16)
  }
}

/// the line above a thread's messages, as Android's: its label chips (a tap opens the label's
/// list), its message count, and Wake now or Filter mail like this, wrapping onto more lines.
struct ThreadInfoLine: View {
  /// the session's mail.
  var model: MailModel
  /// the thread's labels.
  var labelIds: Set<String>
  /// how many sent and received messages it holds.
  var count: Int
  /// wake now and Filter mail like this, where they show (`ThreadActionPlaces.line`).
  var line: [ThreadAction]
  /// opens a label's list.
  var onLabel: (String) -> Void = { _ in }
  /// wakes the thread.
  var onWake: () -> Void = {}
  /// starts a filter from its sender; nil when it has none.
  var onFilter: (() -> Void)?
  @Environment(\.paper) private var paper

  var body: some View {
    let chips = model.listLabels.filter { labelIds.contains($0.id) }
    FlowingChips(spacing: 6, fillsLast: false) {
      ForEach(chips) { label in
        Button {
          onLabel(label.id)
        } label: {
          LabelChip(label: label).frame(height: 48).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Open label")
      }
      Text(count == 1 ? "1 message" : "\(count) messages")
        .font(.footnote).foregroundStyle(paper.textSecondary)
        .frame(height: 48)
      ForEach(line, id: \.self) { action in
        if action == .wake {
          lineButton("Wake now", symbol: "alarm", action: onWake)
        } else if action == .filter, let onFilter {
          lineButton(
            "Filter mail like this", symbol: "line.3.horizontal.decrease", action: onFilter)
        }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.horizontal, 16)
  }

  private func lineButton(_ label: String, symbol: String, action: @escaping () -> Void)
    -> some View
  {
    Button(label, systemImage: symbol, action: action)
      .font(.footnote.weight(.medium))
      .foregroundStyle(paper.accentStrong)
      .buttonStyle(.borderless)
      .frame(height: 48)
  }
}

/// a thread drawn from what the device has before it opens, as Android's `NeighborPage`.
///
/// It shows its info line while it would open at its top, and its saved copy (else its row's sender
/// and snippet). The thread screen shows it until the thread loads and a swipe draws a neighbor
/// with it, so a page looks the same before and after it lands.
struct ThreadStandIn: View {
  /// the session's mail.
  var model: MailModel
  /// the thread drawn.
  var threadId: String
  /// its saved copy, when the device has it all.
  var saved: MailThread?
  /// opens a label's list.
  var onLabel: (String) -> Void = { _ in }
  /// wakes the thread.
  var onWake: () -> Void = {}
  /// starts a filter from the given sender.
  var onFilter: (String) -> Void = { _ in }
  @Environment(\.paper) private var paper

  var body: some View {
    let summary = model.rowSummary(threadId)
    VStack(spacing: 0) {
      if opensAtTop, let labelIds = summary?.labelIds ?? saved?.labelIds {
        let sender = ThreadScreen.sender(of: saved, summary: summary)
        ThreadInfoLine(
          model: model, labelIds: labelIds,
          count: saved.map { $0.messages.filter { !$0.isDraft }.count } ?? summary?.messageCount
            ?? 0,
          line: ViewFilterRules.threadActionPlaces(
            ThreadMenu.offered(model: model, threadId: threadId, hasSender: sender != nil)
          ).line,
          onLabel: onLabel, onWake: onWake, onFilter: sender.map { from in { onFilter(from) } })
      }
      if let saved {
        PreviewMessages(model: model, thread: saved)
      } else if let summary, let sender = summary.senders.last {
        HStack(alignment: .top, spacing: 12) {
          Avatar(person: sender, size: 36)
          VStack(alignment: .leading, spacing: 12) {
            Text(PeopleFormat.displayName(sender, selfEmail: model.email))
              .font(.subheadline.weight(.semibold)).foregroundStyle(paper.text).lineLimit(1)
            Text(summary.shownSnippet).font(.subheadline).foregroundStyle(paper.textSecondary)
          }
          Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
      }
    }
  }

  // opened below its first message, the thread has its info line scrolled off, so it isn't
  // drawn.
  private var opensAtTop: Bool {
    if let saved {
      let received = saved.messages.filter { !$0.isDraft }
      let opening = ThreadOpen.threadOpenState(
        received.map { OpeningMessage(id: $0.id, unread: $0.unread) })
      return opening.scrollTo == received.first?.id
    } else {
      return true
    }
  }
}

/// a thread drawn beside the open one, for a sideways swipe to slide in.
///
/// As Android's `NeighborPage`, it draws its subject and its `ThreadStandIn`, where the thread
/// screen draws its own. It reads nothing, marks nothing read and takes no input.
struct NeighborPage: View {
  /// the session's mail.
  var model: MailModel
  /// the thread drawn.
  var threadId: String
  /// its saved copy, when the device has it all.
  var saved: MailThread?
  @Environment(\.paper) private var paper

  var body: some View {
    VStack(spacing: 0) {
      ThreadSubject(subject: ThreadScreen.subject(of: threadId, model: model, saved: saved))
      ThreadStandIn(model: model, threadId: threadId, saved: saved)
      Spacer(minLength: 0)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    .background(paper.card)
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }
}

/// a saved thread drawn cheaply, as Android's `PreviewMessages`.
///
/// It starts where the thread opens (its first unread message, else its last): each message's
/// header, and the text of those that open expanded, its older read ones folded as the open thread
/// folds them. No web view or images.
struct PreviewMessages: View {
  /// the session's mail.
  var model: MailModel
  /// the saved thread.
  var thread: MailThread
  @Environment(\.paper) private var paper

  var body: some View {
    let received = thread.messages.filter { !$0.isDraft }
    let opening = received.map { OpeningMessage(id: $0.id, unread: $0.unread) }
    let state = ThreadOpen.threadOpenState(opening)
    let from = received.firstIndex { $0.id == state.scrollTo } ?? 0
    let rows = ThreadOpen.foldOlder(
      Array(received[from...]), messageId: { $0.id }, runs: ThreadOpen.olderRuns(opening))
    VStack(spacing: 0) {
      ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
        if index > 0 { MessageDivider() }
        switch row {
        case .older(let ids):
          OlderMessagesRow(count: ids.count) {}
        case .item(let message):
          let open = state.expanded.contains(message.id)
          MessageHeader(model: model, message: message, open: open) {}
          if open {
            // where the open thread draws the body, so the page doesn't shift once it opens.
            BodyStandIn(text: text(message))
              .padding(.horizontal, 16)
              .padding(.bottom, 16)
          }
        }
      }
    }
  }

  private func text(_ message: MailMessage) -> String {
    switch message.lock?.state {
    case nil, .open?: message.text
    default: "Encrypted message"
    }
  }
}

/// a message's plain text, without its quote, set as its page sets it (`MessageReading.document`),
/// standing in for the page until it draws: up to 40 lines, as Android's preview.
struct BodyStandIn: View {
  /// the message's plain text.
  var text: String
  @ScaledMetric(relativeTo: .body) private var textSize: CGFloat = 14
  @Environment(\.paper) private var paper

  var body: some View {
    Text(Compose.splitQuotedText(text).body.trimmingCharacters(in: .whitespacesAndNewlines))
      .font(.system(size: textSize))
      .lineSpacing(5)
      .foregroundStyle(paper.text)
      .lineLimit(40)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.vertical, 12)
  }
}

extension View {
  /// the open thread's sideways swipe to its neighbors (`ThreadPageRecognizer`) on iOS; nothing
  /// elsewhere.
  func threadPaging(
    enabled: Bool, onChange: @escaping (CGFloat) -> Void,
    onEnd: @escaping ((dx: CGFloat, velocity: CGFloat)?) -> Void
  ) -> some View {
    #if os(iOS)
      gesture(ThreadPageRecognizer(enabled: enabled, onChange: onChange, onEnd: onEnd))
    #else
      self
    #endif
  }
}
