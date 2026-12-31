import Foundation

/// the hardware keys of the list and the open thread, as Android's `listKeyEvent`
/// (`android/app/src/main/java/cc/hafa/inbox/ui/ListKeys.kt`).
///
/// j and k or the arrows move, Enter or o opens, Escape steps back, x selects, and the action keys
/// act on what the list says they act on (``ListState/target``). A key held with ⌘, Control or
/// Option is never one of them; Shift is, as it makes `I`, `U` and `!`.
public enum ListKeys {
  /// a key as the list reads it.
  public enum Key: Sendable, Hashable {
    /// down arrow.
    case down
    /// up arrow.
    case up
    /// return or Enter.
    case enter
    /// escape.
    case escape
    /// a key that types `text` (with Shift for a capital or `!`).
    case text(String)
  }

  /// what an action key asks for, by the names Android's `ListCommands` gives them.
  public enum Command: String, Sendable, Hashable, CaseIterable {
    /// done, or Move to inbox when already done (e).
    case done
    /// snooze, which opens the snooze menu (b).
    case snooze
    /// pin or unpin (p).
    case pin
    /// labels, which opens the label menu (l).
    case label
    /// report spam, or not spam (!).
    case spam
    /// mark read (Shift+I).
    case read
    /// mark unread (Shift+U).
    case unread
  }

  /// one shortcut as a key list shows it.
  public struct Shortcut: Sendable, Hashable {
    /// the key.
    public let key: Key
    /// what it does, in a few words.
    public let title: String
  }

  /// every shortcut, in the order a key list shows them.
  public static let shortcuts: [Shortcut] = [
    Shortcut(key: .text("j"), title: "Next"),
    Shortcut(key: .text("k"), title: "Previous"),
    Shortcut(key: .down, title: "Next"),
    Shortcut(key: .up, title: "Previous"),
    Shortcut(key: .text("o"), title: "Open"),
    Shortcut(key: .enter, title: "Open"),
    Shortcut(key: .escape, title: "Back"),
    Shortcut(key: .text("x"), title: "Select"),
    Shortcut(key: .text("e"), title: "Done"),
    Shortcut(key: .text("b"), title: "Snooze"),
    Shortcut(key: .text("p"), title: "Pin"),
    Shortcut(key: .text("l"), title: "Label"),
    Shortcut(key: .text("!"), title: "Report spam"),
    Shortcut(key: .text("I"), title: "Mark read"),
    Shortcut(key: .text("U"), title: "Mark unread"),
  ]

  /// the command an action key stands for, or nil for any other key.
  public static func command(_ key: Key) -> Command? {
    guard case .text(let text) = key else { return nil }
    return switch text {
    case "e": .done
    case "b": .snooze
    case "p": .pin
    case "l": .label
    case "!": .spam
    case "I": .read
    case "U": .unread
    default: nil
    }
  }

  /// the list event `key` asks for; nil when it is held with ⌘, Control or Option (`modified`) or
  /// isn't a shortcut.
  public static func event<ThreadData, TodoData>(_ key: Key, modified: Bool = false)
    -> ListEvent<ThreadData, TodoData>?
  {
    if modified { return nil }
    switch key {
    case .down, .text("j"): return .next
    case .up, .text("k"): return .previous
    case .enter, .text("o"): return .enter
    case .escape: return .back
    case .text("x"): return .select
    default: return command(key).map { command in .command(action: command.rawValue) }
    }
  }
}
