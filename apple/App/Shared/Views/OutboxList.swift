import InboxCore
import SwiftUI

/// the Outbox, as Android's: everything not sent yet, with its status and the lines that say why.
///
/// Failed sends come first, then blocked ones, then what's going out or being retried, then
/// scheduled sends. Edit is a rightward swipe, Cancel (Keep as draft once failed) and Send again
/// leftward ones, and all three are in its hold menu. A tap opens a reply that hasn't gone in its
/// thread (`onOpenThread`), anything else in the composer.
struct OutboxList: View {
  /// the session's mail.
  var model: MailModel
  /// opens a thread.
  var onOpenThread: (String) -> Void
  @Environment(\.paper) private var paper

  var body: some View {
    let items = model.sending.outboxItems
    if items.isEmpty {
      Text("Nothing waiting to send.")
        .font(.body)
        .foregroundStyle(paper.textSecondary)
        .multilineTextAlignment(.center)
        .padding(.horizontal, 24)
        .padding(.top, 64)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    } else {
      List(items) { item in
        OutboxCard(model: model, item: item, onOpenThread: onOpenThread)
      }
      .listStyle(.plain)
      .swipeRowsContainer()
      .scrollContentBackground(.hidden)
    }
  }
}

/// how an outbox doc reads, as Android's `outboxLook`: icon, the short status on the right, and
/// the lines under it.
struct OutboxLook {
  /// the leading SF Symbol.
  var symbol: String
  /// the short status on the right.
  var status: String
  /// the line under the subject, if any.
  var detail: String?
  /// the muted line under that, if any.
  var quiet: String?

  /// how `doc` reads at `now` (epoch milliseconds).
  init(_ doc: OutboxDoc, now: Int64) {
    switch doc.status {
    case .waiting where doc.sendAt > now:
      symbol = "clock"
      status = TimeFormat.formatWakeTime(doc.sendAt, now: now)
    case .waiting, .sending:
      symbol = "paperplane"
      status = "Sending…"
    case .retrying:
      symbol = "arrow.triangle.2.circlepath"
      status = "Not sent yet"
      detail = Outbox.retryingText(doc.nextAttemptAt)
      quiet = Outbox.retryingDetail(doc.lastErrorCode, doc.lastErrorMessage)
    case .blocked:
      symbol = "hourglass"
      status = "Not sent yet"
      detail = Outbox.blockedText(doc.blockedOn)
      quiet = "It goes by itself after that."
    case .failed:
      symbol = "exclamationmark.circle"
      status = "Didn't send"
      detail = Outbox.failureText(doc.errorCode, doc.errorMessage)
    case .sent:
      symbol = "paperplane"
      status = "Sent"
    }
  }

  /// a send held on this device with no outbox doc yet.
  init(held: Void) {
    symbol = "icloud.slash"
    status = OutboxHeld.heldSendStatus
  }
}

// one send in the Outbox.
private struct OutboxCard: View {
  var model: MailModel
  var item: OutboxItem
  var onOpenThread: (String) -> Void
  @Environment(\.paper) private var paper

  var body: some View {
    let doc = item.doc
    let failed = doc.status == .failed
    let editable = !item.held && [.waiting, .blocked, .failed].contains(doc.status)
    let look = item.held ? OutboxLook(held: ()) : OutboxLook(doc, now: model.now.epochMs)
    let sending = model.sending
    Button {
      sending.openScheduled(doc, openThread: onOpenThread)
    } label: {
      VStack(alignment: .leading, spacing: 0) {
        HStack(spacing: 14) {
          Image(systemName: look.symbol)
            .font(.system(size: 16))
            .foregroundStyle(failed ? paper.danger : paper.accent)
            .frame(width: 36, height: 36)
            .background(failed ? paper.dangerSoft : paper.accentSoft, in: Circle())
          VStack(alignment: .leading, spacing: 2) {
            let to = item.to.map { $0.name.isEmpty ? $0.email : $0.name }.joined(separator: ", ")
            Text(to.isEmpty ? "No recipients" : to)
              .font(AppFont.sender.weight(.semibold)).foregroundStyle(paper.text).lineLimit(1)
            Text(item.subject.map { $0.isEmpty ? "(no subject)" : $0 } ?? "…")
              .font(.subheadline).foregroundStyle(paper.textSecondary).lineLimit(1)
          }
          Spacer(minLength: 8)
          Text(look.status)
            .font(.footnote).monospacedDigit()
            .foregroundStyle(failed ? paper.danger : paper.textSecondary)
        }
        if let detail = look.detail {
          Text(detail).font(.footnote).monospacedDigit().foregroundStyle(paper.text)
            .padding(.leading, MailList.textInset).padding(.top, 6)
        }
        if let quiet = look.quiet {
          Text(quiet).font(.footnote).foregroundStyle(paper.textSecondary)
            .padding(.leading, MailList.textInset).padding(.top, 2)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(item.held)
    .accessibilityHint(editable ? "Edit" : "View")
    .swipeRow(swipes(failed: failed, editable: editable), id: "\(item.id)", fill: paper.card)
    .contextMenu {
      ActionMenuItems(groups: [
        actions(failed: failed, editable: editable).filter { !$0.destructive },
        actions(failed: failed, editable: editable).filter(\.destructive),
      ])
    }
    .listRowBackground(paper.card)
    .alignmentGuide(.listRowSeparatorLeading) { _ in
      MailList.textInset + SwipeRow.rowInsets.leading
    }
  }

  // edit, Send again where it can go again, and Cancel (Keep as draft once failed); a send held
  // on this device has only Cancel.
  private func actions(failed: Bool, editable: Bool) -> [ItemAction] {
    let doc = item.doc
    let sending = model.sending
    let open = onOpenThread
    if let localId = item.localId {
      return [
        ItemAction(id: "cancel", label: "Cancel", symbol: "xmark", destructive: true) {
          sending.cancelHeld(localId)
        }
      ]
    } else if item.held {
      return []
    } else {
      var all: [ItemAction] = []
      if editable {
        all.append(
          ItemAction(id: "edit", label: "Edit", symbol: "pencil") {
            sending.openScheduled(doc, openThread: open)
          })
      }
      if doc.canSendAgain {
        all.append(
          ItemAction(id: "again", label: "Send again", symbol: "paperplane") {
            sending.sendAgain(doc)
          })
      }
      all.append(
        ItemAction(
          id: "cancel", label: failed ? "Keep as draft" : "Cancel",
          symbol: failed ? "doc" : "xmark", destructive: true
        ) { sending.cancelScheduled(doc) })
      return all
    }
  }

  // rightward: Edit; leftward: Cancel (Keep as draft once failed), then Send again.
  private func swipes(failed: Bool, editable: Bool) -> RowSwipes {
    let fills = paper.swipeFills
    let offered = actions(failed: failed, editable: editable)
    func choice(_ id: String, _ tint: Color, caption: String? = nil) -> SwipeChoice? {
      offered.first { $0.id == id }.map { SwipeChoice(action: $0, tint: tint, caption: caption) }
    }
    let leading = [choice("edit", fills.tone("gray"))].compactMap { $0 }
    let trailing = [
      choice("cancel", fills.danger, caption: failed ? "Draft" : nil),
      choice("again", fills.accent, caption: "Resend"),
    ].compactMap { $0 }
    return RowSwipes(
      leading: leading, fullLeading: !leading.isEmpty, trailing: trailing,
      fullTrailing: !trailing.isEmpty)
  }
}
