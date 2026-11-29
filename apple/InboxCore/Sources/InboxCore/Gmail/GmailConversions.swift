import Foundation

extension GmailMessagePart {
  /// this part as the reading rules take it (``Mime/extractBody(_:)``).
  public var mimePart: MimePart {
    MimePart(
      partId: partId, mimeType: mimeType ?? "", filename: filename,
      headers: headers?.map { header in MimeHeader(name: header.name, value: header.value) },
      body: body.map { body in
        MimePartBody(attachmentId: body.attachmentId, size: body.size ?? 0, data: body.data)
      },
      parts: parts?.map(\.mimePart))
  }
}

extension GmailMessage {
  /// this message's date and labels, as ``ThreadDates/threadDates(_:)`` takes them.
  public var datedMessage: DatedMessage {
    DatedMessage(date: receivedAt ?? 0, labelIds: labelIds ?? [])
  }

  /// this message as a history record names it.
  public var historyMessage: HistoryMessage {
    HistoryMessage(id: id, threadId: threadId ?? "", labelIds: labelIds)
  }
}

extension GmailHistoryRecord {
  /// this record as the snooze and history rules take it (``ThreadSnooze/newerMail(_:watermarks:)``).
  public var scanned: ScannedRecord {
    func changes(_ list: [GmailHistoryMessage]?) -> [HistoryMessageChange]? {
      list?.map { change in HistoryMessageChange(message: change.message.historyMessage) }
    }
    func labelChanges(_ list: [GmailHistoryMessage]?) -> [HistoryLabelChange]? {
      list?.map { change in
        HistoryLabelChange(message: change.message.historyMessage, labelIds: change.labelIds)
      }
    }
    return ScannedRecord(
      id: id,
      record: HistoryRecord(
        messagesAdded: changes(messagesAdded), messagesDeleted: changes(messagesDeleted),
        labelsAdded: labelChanges(labelsAdded), labelsRemoved: labelChanges(labelsRemoved)))
  }
}
