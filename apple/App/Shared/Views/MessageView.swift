import InboxCore
import SwiftUI

/// one message of an open thread: its header (a tap collapses or expands it) and, open, its
/// unsubscribe control, invite, hidden-images bar, body, quoted-text toggle and attachments, in
/// Android's order.
struct MessageView: View {
  /// the session's mail.
  var model: MailModel
  /// the message.
  var message: MailMessage
  /// whether it is expanded.
  var open: Bool
  /// expands or collapses it.
  var onToggle: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      MessageHeader(model: model, message: message, open: open, onToggle: onToggle)
      if open, let lock = message.lock, lock.state != .open {
        // with encryption hidden there is nothing to unlock, so locked mail reads as another key's.
        LockedNote(
          state: lock.state == .locked && model.encryption.available != true
            ? .wrongKey : lock.state
        )
        .transition(.opacity)
      } else if open {
        MessageContent(model: model, message: message)
          .transition(.opacity)
      }
    }
    .clipped()
  }
}

/// a message's header: the sender's avatar, name and the date, then, open, their address and the
/// recipients, else the snippet; a tap collapses or expands the message.
struct MessageHeader: View {
  /// the session's mail.
  var model: MailModel
  /// the message.
  var message: MailMessage
  /// whether the message is expanded.
  var open: Bool
  /// expands or collapses it.
  var onToggle: () -> Void
  @Environment(\.paper) private var paper
  @Environment(\.dynamicTypeSize) private var typeSize

  private var email: String { model.email }

  // whether it is encrypted and couldn't be opened here.
  private var shut: Bool { message.lock.map { $0.state != .open } ?? false }

  var body: some View {
    let sender = PeopleFormat.displayName(message.from, selfEmail: email)
    let address = message.from.email
    return Button(action: onToggle) {
      HStack(alignment: .top, spacing: 12) {
        Avatar(person: message.from, size: 36)
        VStack(alignment: .leading, spacing: 2) {
          // at accessibility text sizes the date goes under the name, so neither is cut short.
          StackedAtLargeSizes(typeSize, spacing: 8) {
            Text(sender)
              .font(AppFont.sender.weight(.semibold))
              .lineLimit(1)
            if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
            if message.lock != nil {
              Image(systemName: "lock.fill").font(.system(size: 11)).foregroundStyle(paper.lock)
                .accessibilityLabel("Encrypted")
            } else if let reason = message.plainReason, model.encryption.available == true {
              Image(systemName: "exclamationmark.triangle").font(.system(size: 11))
                .foregroundStyle(paper.snooze)
                .accessibilityLabel(reason.sentText)
            }
            Text(TimeFormat.formatMessageDate(message.date.epochMs, now: model.now.epochMs))
              .font(.footnote).foregroundStyle(paper.textSecondary)
          }
          if open && !address.isEmpty && address != sender {
            Text(address).font(.footnote).foregroundStyle(paper.textSecondary).lineLimit(1)
          }
          Text(open ? recipients : shut ? "Encrypted message" : message.snippet)
            .font(.footnote).foregroundStyle(paper.textSecondary).lineLimit(1)
        }
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 12)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityHint(open ? "Collapse" : "Expand")
  }

  private var recipients: String {
    let line = "to " + PeopleFormat.recipientsLine(message.to + message.cc, selfEmail: email)
    return message.bcc.isEmpty
      ? line : line + ", bcc: " + PeopleFormat.recipientsLine(message.bcc, selfEmail: email)
  }
}

/// what a message's body view is drawn from; a change draws it again.
private struct BodyInputs: Hashable, Sendable {
  var showQuote: Bool
  var cidUrls: [String: String]
  var cidMissing: [String: String]
  var showImages: Bool
  var themeId: ThemeId
  var mode: ColorMode
  var width: Int
  var textSize: Int
  var lineHeight: Int
}

/// an open message's content under its header, as Android's: its signature note, unsubscribe
/// control, invite, hidden-images bar, body (with the quoted earlier message folded away behind
/// "…"), and attachment cards.
private struct MessageContent: View {
  var model: MailModel
  var message: MailMessage
  @State private var showImages = false
  @State private var showQuote = false
  @State private var fetchedImages: [String: String] = [:]
  // whether the inline images were tried, so the ones that failed show as waiting to be online.
  @State private var imagesTried = false
  @State private var invite: InviteCard?
  @State private var bodyWidth: CGFloat = 0
  @State private var bodyHeight: CGFloat = 40
  @State private var document: String?
  @State private var plain = true
  @State private var hasQuote = false
  @State private var hasRemoteImages = false
  @State private var bodyShown = false
  // the page's 14-point text and its line, grown with the reader's text size.
  @ScaledMetric(relativeTo: .body) private var textSize: CGFloat = 14
  @ScaledMetric(relativeTo: .body) private var lineHeight: CGFloat = 22
  @Environment(\.paper) private var paper

  private var imagesShown: Bool { showImages || model.showsImages(from: message.from) }

  private var inputs: BodyInputs {
    let cidUrls = MessageReading.cidUrls(message.body, fetched: fetchedImages)
    let missing =
      imagesTried ? message.body.inline.filter { cidUrls[$0.contentId] == nil } : []
    return BodyInputs(
      showQuote: showQuote, cidUrls: cidUrls, cidMissing: MessageReading.cidMissing(missing),
      showImages: imagesShown, themeId: paper.themeId, mode: paper.mode,
      width: Int(bodyWidth.rounded(.down)), textSize: Int(textSize.rounded()),
      lineHeight: Int(lineHeight.rounded()))
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      if let lock = message.lock {
        SignatureNote(
          lock: lock, sender: PeopleFormat.displayName(message.from, selfEmail: model.email))
      } else if let reason = message.plainReason, model.encryption.available == true {
        Label(reason.sentText, systemImage: "exclamationmark.triangle")
          .font(.footnote).foregroundStyle(paper.snooze)
      }
      if message.unsubscribe?.preferred != nil {
        UnsubscribeControl(model: model, message: message)
      }
      if let invite {
        InviteCardView(card: invite) { partstat in
          self.invite = try await model.answer(invite, in: message, with: partstat)
        } onError: { text in
          model.sending.showNotice(text)
        }
      }
      if hasRemoteImages && !imagesShown {
        ImagesBar {
          showImages = true
        } onAlways: {
          model.setImageSender(message.from, always: true)
        }
      }
      bodyView
      if hasQuote {
        QuoteToggle(open: showQuote) { showQuote.toggle() }
      }
      #if os(iOS)
        if !message.body.attachments.isEmpty {
          VStack(spacing: 8) {
            ForEach(Array(message.body.attachments.enumerated()), id: \.offset) {
              index, attachment in
              MessageAttachmentCard(
                model: model, messageId: message.id, index: index, attachment: attachment)
            }
          }
          .padding(.top, 4)
        }
      #endif
    }
    // at the screen's margins, as Mail's.
    .padding(.horizontal, 16)
    .padding(.bottom, 16)
    .onGeometryChange(for: CGFloat.self) {
      $0.size.width - 32
    } action: {
      bodyWidth = $0
    }
    // runs again when the app comes back online, so images missed offline load then.
    .task(id: model.offline) { await loadImages() }
    .task(id: message.id) {
      if message.body.calendar != nil, invite == nil { invite = await model.invite(in: message) }
    }
    .task(id: inputs) { await prepare(inputs) }
  }

  @ViewBuilder
  private var bodyView: some View {
    #if os(iOS)
      // the plain text shows until the page first draws, which can take a moment.
      if let document {
        ZStack(alignment: .topLeading) {
          HTMLBody(page: document, height: $bodyHeight) {
            bodyShown = true
          } onNotice: { text in
            model.sending.showNotice(text)
          }
          .frame(height: bodyHeight)
          .clipShape(RoundedRectangle(cornerRadius: plain ? 0 : 16))
          .opacity(bodyShown ? 1 : 0)
          if !bodyShown {
            BodyStandIn(text: message.text).accessibilityHidden(true)
          }
        }
        .animation(.easeIn(duration: 0.15), value: bodyShown)
      } else {
        BodyStandIn(text: message.text).accessibilityHidden(true)
      }
    #else
      Text(message.text).font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
    #endif
  }

  private func loadImages() async {
    guard !model.offline || !imagesTried else { return }
    if message.body.inline.contains(where: { $0.data == nil && $0.attachmentId != nil }) {
      fetchedImages = await model.inlineImages(message)
    }
    imagesTried = true
  }

  // works out the page off the main thread, keeping the last one up meanwhile so toggling the
  // quote doesn't blank the view.
  private func prepare(_ inputs: BodyInputs) async {
    guard inputs.width > 0 else { return }
    let body = message.body
    let text = message.text
    let prepared = await Task.detached(priority: .userInitiated) {
      Self.page(body: body, text: text, inputs: inputs)
    }.value
    guard !Task.isCancelled, let prepared else { return }
    hasQuote = prepared.hasQuote
    hasRemoteImages = prepared.shown.hasRemoteImages
    plain = !prepared.shown.hasOwnBackground
    document = prepared.document
  }

  private nonisolated static func page(body: MessageBody, text: String, inputs: BodyInputs)
    -> (shown: DisplayedBody, document: String, hasQuote: Bool)?
  {
    let hasQuote: Bool
    let shown: DisplayedBody?
    let dark = inputs.mode == .dark ? Themes.darkPalette(inputs.themeId) : nil
    if let html = body.html {
      let split = Compose.splitQuotedHtml(html)
      hasQuote = split.quote != nil
      shown = MessageReading.displayedBody(
        body, html: inputs.showQuote ? html : split.body, cidUrls: inputs.cidUrls,
        cidMissing: inputs.cidMissing, darkPalette: dark, showImages: inputs.showImages,
        viewWidth: inputs.width)
    } else {
      let split = Compose.splitQuotedText(text)
      hasQuote = split.quote != nil
      shown = MessageReading.displayedBody(body, text: inputs.showQuote ? text : split.body)
    }
    guard let body = shown else { return nil }
    let showImages = inputs.showImages && body.hasRemoteImages
    // after the base styles, so the reader's text size wins over their 14 points.
    let size = "html,body{font-size:\(inputs.textSize)px;line-height:\(inputs.lineHeight)px}"
    let document = MessageReading.document(
      body, showImages: showImages,
      colors: Themes.emailStyle(inputs.themeId, mode: inputs.mode) + size,
      codeBackground: Themes.themeColors(inputs.themeId, mode: inputs.mode)["surface-muted"])
    return (body, document, hasQuote)
  }
}

/// the quiet "…" that shows or hides a quoted message, as Android's.
struct QuoteToggle: View {
  /// whether the quote shows.
  var open: Bool
  /// shows or hides it.
  var onToggle: () -> Void
  @Environment(\.paper) private var paper

  var body: some View {
    Button(action: onToggle) {
      Text("…")
        .font(.footnote.weight(.bold))
        .foregroundStyle(paper.textSecondary)
        .padding(.bottom, 4)
        .frame(width: 36, height: 20)
        .background(paper.muted, in: RoundedRectangle(cornerRadius: 10))
        .frame(width: 48, height: 48, alignment: .leading)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(open ? "Hide quoted text" : "Show quoted text")
  }
}
