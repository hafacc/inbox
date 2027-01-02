import InboxCore
import SwiftUI

/// the parked message's strip at the bottom of the screen, as Android's `ParkedStrip`: its title
/// (`ComposePark.parkTitle`); a tap opens it again.
struct ParkedStrip: View {
  /// the parked message.
  var draft: Draft
  /// opens it again.
  var onOpen: () -> Void
  @Environment(\.paper) private var paper

  private var title: String {
    let kind: ParkKind =
      switch DraftReading.mode(subject: draft.subject, inReplyTo: draft.inReplyTo) {
      case .new: .new
      case .reply: .reply
      case .forward: .forward
      }
    return ComposePark.parkTitle(draft.subject, kind: kind)
  }

  var body: some View {
    Button(action: onOpen) {
      HStack(spacing: 12) {
        Image(systemName: "pencil").font(.system(size: 18)).foregroundStyle(paper.accent)
        Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(paper.text)
          .lineLimit(1)
          .frame(maxWidth: .infinity, alignment: .leading)
        Image(systemName: "chevron.up").font(.system(size: 14, weight: .semibold))
          .foregroundStyle(paper.textSecondary)
      }
      .padding(.horizontal, 16)
      .frame(height: ComposePark.parkStripHeight)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .background {
      Rectangle().fill(paper.card.shadow(.drop(radius: 8))).ignoresSafeArea(edges: .bottom)
    }
    .overlay(alignment: .top) { Divider().overlay(paper.border) }
    .accessibilityLabel("Draft: \(title)")
    .accessibilityHint("Open")
  }
}
