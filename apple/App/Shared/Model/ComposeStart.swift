import Foundation
import InboxCore

/// how a reply, reply all or forward starts, as Android's `ComposeStart`: recipients, From and
/// threading headers from InboxCore's `Compose`, the body empty and the original quoted below the
/// signature; a forward carries the original in its body instead.
enum ComposeStart {
  /// whether answering `message` offers Reply all: it would reach more than one other person.
  static func offersReplyAll(_ message: MailMessage, ownAddresses: [String]) -> Bool {
    Compose.offersReplyAll(message.participants, ownAddresses: ownAddresses)
  }

  /// the draft a reply, reply all or forward to `message` in `threadId` starts as, from
  /// `defaultFrom` unless the message reached another of `ownAddresses`; a sender of `senders`
  /// keeps its display name.
  static func draft(
    _ kind: ComposeKind, to message: MailMessage, threadId: String, ownAddresses: [String],
    senders: [Person], defaultFrom: Person, signature: String?
  ) -> Draft {
    let forward = kind == .forward
    let headers = Compose.answerHeaders(
      ReplySource(
        messageId: message.messageIdHeader ?? "", references: message.references,
        inReplyTo: message.inReplyTo, subject: message.subject),
      forward: forward)
    var draft = Draft(
      threadId: threadId, subject: headers.subject, signature: signature,
      inReplyTo: headers.inReplyTo, references: headers.references)
    if forward {
      draft.from = defaultFrom
      draft.body = ComposeForward.forwardMarkdown(
        from: message.from.mailbox, date: message.date.epochMs, subject: message.subject,
        to: message.to.map(\.mailbox), cc: message.cc.map(\.mailbox),
        text: GmailReading.text(of: message))
    } else {
      let recipients = Compose.replyRecipients(
        message.participants, ownAddresses: ownAddresses, replyAll: kind == .replyAll)
      draft.to = recipients.to.map(Person.init)
      draft.cc = recipients.cc.map(Person.init)
      let from = Compose.replyFromAddress(
        message.participants, ownAddresses: ownAddresses, fallback: defaultFrom.email)
      draft.from = Person(
        SenderList.sender(
          for: from, in: senders.map(\.mailbox), fallback: defaultFrom.mailbox))
      draft.quote = GmailReading.quoted(message)
    }
    return draft
  }

  /// the message a draft builds into (InboxCore's `ComposeInput`), sent from `defaultFrom` unless
  /// it names its own sender.
  static func input(_ draft: Draft, defaultFrom: Person) -> ComposeInput {
    ComposeInput(
      from: (draft.from ?? defaultFrom).mailbox, to: draft.to.map(\.mailbox),
      cc: draft.cc.map(\.mailbox), bcc: draft.bcc.map(\.mailbox), subject: draft.subject,
      markdown: draft.body, signature: draft.signature, inReplyTo: draft.inReplyTo,
      references: draft.references, quote: draft.quote,
      inlineImages: draft.attachments.compactMap { file in
        guard let contentId = file.contentId,
          ComposeEdits.sendsInlineImage(
            contentId, markdown: draft.body, quoteHtml: draft.quote?.html)
        else { return nil }
        return MimeInlineImage(
          filename: file.filename, mimeType: file.mimeType, data: Array(file.data),
          contentId: contentId)
      },
      attachments: draft.attachments.filter { $0.contentId == nil }.map { file in
        MimeAttachment(filename: file.filename, mimeType: file.mimeType, data: Array(file.data))
      },
      calendar: draft.calendar, boundary: MimeEncoding.randomBoundary())
  }

  /// a draft as the RFC 822 text Gmail's drafts take.
  static func mime(_ draft: Draft, defaultFrom: Person) throws -> String {
    try Compose.buildMime(input(draft, defaultFrom: defaultFrom))
  }
}
