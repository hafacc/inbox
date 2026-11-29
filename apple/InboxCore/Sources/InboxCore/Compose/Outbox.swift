import Foundation

extension OutboxDoc {
  /// whether the message is on its way (an attempt under way or another coming).
  ///
  /// its draft mustn't change then.
  public var inFlight: Bool { status == .sending || status == .retrying }

  /// whether the user can send it again by hand: failed, or blocked waiting for a fix.
  public var canSendAgain: Bool {
    status == .blocked || (status == .failed && Outbox.canSendAgain(errorCode))
  }
}

/// what the Outbox says of a send not gone yet and when a client cleans up after one, as
/// Android's core `Outbox.kt` (docs/compose-contract.md).
public enum Outbox {
  /// how long a sent doc stays, so every open device can show the result, before the client
  /// deletes it.
  public static let sentKeepMs: Int64 = 2 * 60_000

  /// whether a client should delete a sent doc now: two minutes after sending, and for Resend
  /// once filed in Sent.
  public static func readyToDelete(_ doc: OutboxDoc, now: Int64) -> Bool {
    doc.status == .sent && (doc.sentAt ?? 0) <= now - sentKeepMs
      && (doc.via != .resend || doc.filed == true)
  }

  // a message as said: trimmed, nil when nothing is left.
  private static func reason(_ message: String?) -> String? {
    if let trimmed = message.map(JavaScriptText.trim), !trimmed.isEmpty {
      return trimmed
    } else {
      return nil
    }
  }

  // the reason and the advice, each once, joined by a space.
  private static func joined(_ reason: String?, _ advice: String?) -> String {
    var parts: [String] = []
    for part in [reason, advice].compactMap({ $0 }) where !parts.contains(part) {
      parts.append(part)
    }
    return parts.joined(separator: " ")
  }

  /// what to tell the user about a failed send: what happened and what to do.
  ///
  /// a refusal's own message says both, as does the server's for a code this app doesn't know;
  /// for the others it's said here.
  public static func failureText(_ code: String?, _ message: String?) -> String {
    let known: String? =
      switch code {
      case "draft-missing":
        "The draft was deleted before it could go. Dismiss this and write it again."
      case "from-mismatch":
        "The draft's sender was changed somewhere else. Edit it to check the From address, then send again."
      case "not-owned":
        "You can't send from this address anymore. Edit it and pick another From address."
      case "rejected": "It was refused. Edit it to check the addresses, then send again."
      case "uncertain":
        "It may have gone already. Check Sent first, since sending again may send it twice."
      case "unavailable", nil:
        "It kept failing, so it stopped trying. Send it again to try once more."
      default: nil
      }
    if code != "rejected", let known {
      return known
    } else {
      return reason(message) ?? known ?? "It couldn't be sent. Send it again to try once more."
    }
  }

  /// whether sending a failed message again can help: not when the draft is gone or the address
  /// isn't the user's.
  public static func canSendAgain(_ code: String?) -> Bool {
    code != "draft-missing" && code != "not-owned"
  }

  /// what a blocked send waits for, in plain words; it goes by itself once that is fixed.
  public static func blockedText(_ blockedOn: BlockedOn?) -> String {
    switch blockedOn {
    case .signIn: "Waiting for you to sign in again"
    case .resend: "Sending from @hafa.cc isn't set up yet"
    case nil: "Waiting until it can be sent"
    }
  }

  /// the line for a send the server is retrying: not sent yet, and when it tries next (24-hour).
  public static func retryingText(_ nextAttemptAt: Int64?, timeZone: TimeZone = .current)
    -> String
  {
    if let nextAttemptAt {
      "Not sent yet · trying again at \(TimeFormat.formatClock(nextAttemptAt, timeZone: timeZone))"
    } else {
      "Not sent yet · trying again soon"
    }
  }

  /// the quiet line under a retrying send: why the last attempt didn't go.
  public static func retryingDetail(_ code: String?, _ message: String?) -> String? {
    let advice: String? = code == "rate-limited" ? "Sending limit reached." : nil
    let text = joined(reason(message), advice)
    return text.isEmpty ? nil : text
  }

  /// whether canceling may come too late: a retrying send whose last attempt's outcome was
  /// unknown.
  public static func mayHaveGone(_ doc: OutboxDoc) -> Bool {
    doc.status == .retrying && doc.lastErrorCode == "network"
  }
}
