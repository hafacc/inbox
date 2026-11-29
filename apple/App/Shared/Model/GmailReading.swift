import Foundation
import InboxCore

/// gmail's messages, threads and drafts as the app holds them: bodies from InboxCore's
/// `Mime.extractBody`, headers by `Mime.headerValue` and dates by `ThreadDates`.
enum GmailReading {
  private static func header(_ part: MimePart, _ name: String) -> String? {
    Mime.headerValue(part.headers, name)
  }

  private static func people(_ value: String?) -> [Person] {
    PeopleFormat.parseAddressList(value)
  }

  /// one Gmail message as the open thread shows it.
  static func message(_ message: GmailMessage) -> MailMessage {
    let payload = (message.payload ?? GmailMessagePart()).mimePart
    let labels = Set(message.labelIds ?? [])
    return MailMessage(
      id: message.id,
      from: people(header(payload, "From")).first ?? Person(name: "", email: ""),
      replyTo: people(header(payload, "Reply-To")), to: people(header(payload, "To")),
      cc: people(header(payload, "Cc")), bcc: people(header(payload, "Bcc")),
      date: Date(epochMs: message.receivedAt ?? 0),
      subject: header(payload, "Subject")?.trimmingCharacters(in: .whitespaces) ?? "",
      snippet: Mime.decodeEntities(message.snippet ?? ""), body: Mime.extractBody(payload),
      unread: labels.contains(SystemLabel.unread), isDraft: labels.contains(SystemLabel.draft),
      messageIdHeader: header(payload, "Message-ID"), references: header(payload, "References"),
      inReplyTo: header(payload, "In-Reply-To"),
      listUnsubscribe: header(payload, "List-Unsubscribe"),
      listUnsubscribePost: header(payload, "List-Unsubscribe-Post"),
      plainReason: labels.contains(SystemLabel.sent) && !Pgp.isEncryptedMessage(message)
        ? header(payload, Pgp.plainReasonHeader).flatMap(Pgp.plainReasonOf) : nil,
      threadId: message.threadId ?? "")
  }

  /// a thread as its list row shows it; nil for a thread with no messages.
  static func summary(_ thread: GmailThread) -> ThreadSummary? {
    guard let messages = thread.messages, let first = messages.first else { return nil }
    let received = messages.filter { !($0.labelIds ?? []).contains(SystemLabel.draft) }
    let newest = received.last ?? messages.last ?? first
    var senders: [Person] = []
    for message in received.isEmpty ? messages : received {
      let from = (message.payload?.mimePart).flatMap { header($0, "From") }
      if let person = people(from).first, !senders.contains(where: { $0.id == person.id }) {
        senders.append(person)
      }
    }
    let dates = ThreadDates.threadDates(messages.map(\.datedMessage))
    let subject =
      (first.payload?.mimePart).flatMap { header($0, "Subject") }?
      .trimmingCharacters(in: .whitespaces) ?? ""
    let keys = JoinKeys.joinKeys(
      messages.map { message in
        let payload = message.payload?.mimePart
        return JoinKeyMessage(
          messageId: payload.flatMap { header($0, "Message-ID") },
          inReplyTo: payload.flatMap { header($0, "In-Reply-To") },
          references: payload.flatMap { header($0, "References") },
          date: message.receivedAt ?? 0)
      }, hiddenSubject: subject == Pgp.obscuredSubject)
    return ThreadSummary(
      id: thread.id, subject: subject,
      snippet: Mime.decodeEntities(newest.snippet ?? ""), senders: senders,
      lastDate: Date(epochMs: dates.received), sentDate: Date(epochMs: dates.sent),
      messageCount: received.count, labelIds: Set(messages.flatMap { $0.labelIds ?? [] }),
      hasDraft: messages.contains { ($0.labelIds ?? []).contains(SystemLabel.draft) },
      gmailMessages: messages.map {
        GmailThreadMessage(id: $0.id, draft: ($0.labelIds ?? []).contains(SystemLabel.draft))
      },
      historyId: thread.historyId, encrypted: messages.contains(where: Pgp.isEncryptedMessage),
      messageIds: keys.messageIds, answers: keys.answers, firstDate: Date(epochMs: keys.firstDate))
  }

  /// a message as a reply quotes it: its sender, date, text and HTML.
  static func quoted(_ message: MailMessage) -> QuotedMessage {
    QuotedMessage(
      from: message.from.mailbox, date: message.date.epochMs, text: text(of: message),
      html: message.body.html)
  }

  /// a message's text for a quote or forward: its plain part, else its HTML's text, else its
  /// snippet.
  static func text(of message: MailMessage) -> String {
    if let text = message.body.text {
      return text
    } else if let html = message.body.html {
      return plainText(html)
    } else {
      return message.snippet
    }
  }

  /// what offline search looks in beyond a thread's row (InboxCore's `SavedText`): its
  /// recipients, each message's subject, sender and text, and whether any has an attachment.
  static func savedText(_ messages: [MailMessage]) -> SavedText {
    let recipients = messages.flatMap { $0.to + $0.cc + $0.bcc }.map { "\($0.name) \($0.email)" }
    let text = messages.flatMap { message in
      [message.subject, message.from.name, message.from.email, Self.text(of: message)]
    }
    return SavedText(
      recipients: OfflineSearch.savedSearchText(recipients),
      text: OfflineSearch.savedSearchText(text),
      attachment: messages.contains { !$0.body.attachments.isEmpty })
  }

  /// HTML's text: line breaks for breaks and blocks, tags dropped, entities decoded.
  static func plainText(_ html: String) -> String {
    let broken = html.replacingOccurrences(
      of: "<br\\s*/?>|</p>|</div>|</li>|</h[1-6]>|</tr>", with: "\n",
      options: [.regularExpression, .caseInsensitive])
    let stripped = broken.replacingOccurrences(
      of: "<[^>]+>", with: "", options: .regularExpression)
    return Mime.decodeEntities(stripped).trimmingCharacters(in: .whitespacesAndNewlines)
  }

  /// a Gmail draft read back into the composer by InboxCore's `DraftReading`: its headers, the
  /// typed Markdown with the signature and a reply's quote split off (the quote rebuilt from
  /// `repliedTo`, the message its `In-Reply-To` names, else from the quote's own text).
  static func draft(_ draft: GmailDraft, repliedTo: MailMessage?) -> Draft {
    guard let gmailMessage = draft.message else { return Draft(draftId: draft.id) }
    let message = message(gmailMessage)
    let inReplyTo = ComposeReply.messageIds(message.inReplyTo).first
    let read = DraftReading.read(
      text: message.body.text ?? message.body.html.map(plainText), subject: message.subject,
      inReplyTo: inReplyTo)
    // only a reply belongs to a thread; Gmail puts a new message's draft in one of its own.
    return Draft(
      draftId: draft.id, messageId: gmailMessage.id,
      threadId: inReplyTo == nil ? nil : gmailMessage.threadId,
      draftThreadId: gmailMessage.threadId,
      from: Person(
        name: message.from.name,
        email: DraftFrom.draftFrom(
          message.from.email,
          marked: (gmailMessage.payload?.mimePart).flatMap { header($0, DraftFrom.header) })),
      to: message.to,
      cc: message.cc, bcc: message.bcc, subject: message.subject,
      body: Compose.draftLinks(read.markdown, html: message.body.html), signature: read.signature,
      inReplyTo: inReplyTo, references: ComposeReply.messageIds(message.references),
      quote: read.quoteText.flatMap { text in
        repliedTo.map(quoted) ?? DraftReading.quoteFromText(text)
      })
  }
}
