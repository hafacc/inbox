import Foundation

/// "Send & done": sends a reply, or a forward within a thread, and marks its thread done at once.
///
/// Send does what the "Send marks the thread done" setting says and the menu beside it offers the
/// other; a scheduled send marks the thread done when the menu's toggle is on, which starts as the
/// setting. A new message only ever sends. Ported from `shared/src/send-done.ts`, with its fixtures
/// in `shared/testdata/send-done-fixtures.json`.
public enum SendDone {
  /// plain Send's label.
  public static let sendLabel = "Send"
  /// the label of sending and marking the thread done.
  public static let sendDoneLabel = "Send & done"
  /// the schedule menu's toggle that marks the thread done when the message is scheduled.
  public static let scheduleDoneLabel = "Mark the thread done"

  /// what a composer's Send and its menu do: `inThread` for a reply or a forward within a thread,
  /// `sendMarksDone` the setting.
  public static func choices(inThread: Bool, sendMarksDone: Bool) -> SendChoices {
    let send = SendChoice(label: sendLabel, done: false)
    guard inThread else { return SendChoices(primary: send, other: nil, scheduleDone: nil) }
    let sendDone = SendChoice(label: sendDoneLabel, done: true)
    if sendMarksDone {
      return SendChoices(primary: sendDone, other: send, scheduleDone: true)
    } else {
      return SendChoices(primary: send, other: sendDone, scheduleDone: false)
    }
  }
}

/// one way to send: its label and whether it marks the thread done.
public struct SendChoice: Sendable, Hashable {
  /// what its button or menu row says.
  public let label: String
  /// whether it marks the thread done as it sends.
  public let done: Bool

  /// a choice with this label.
  public init(label: String, done: Bool) {
    self.label = label
    self.done = done
  }
}

/// what a composer offers: Send's own action, the menu's other one, and how scheduling starts.
public struct SendChoices: Sendable, Hashable {
  /// what Send (and ⌘↵) does.
  public let primary: SendChoice
  /// the other way, in Send's menu (⇧⌘↵); nil for a new message.
  public let other: SendChoice?
  /// whether a scheduled send marks the thread done until changed; nil for a new message.
  public let scheduleDone: Bool?

  /// choices with these parts.
  public init(primary: SendChoice, other: SendChoice?, scheduleDone: Bool?) {
    self.primary = primary
    self.other = other
    self.scheduleDone = scheduleDone
  }
}
