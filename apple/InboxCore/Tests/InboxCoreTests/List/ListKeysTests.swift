import Testing

@testable import InboxCore

/// the list's hardware keys, as Android's `listKeyEvent` maps them.
@Suite struct ListKeysTests {
  private func event(_ key: ListKeys.Key, modified: Bool = false) -> String? {
    let found: ListEvent<String, String>? = ListKeys.event(key, modified: modified)
    return switch found {
    case .next: "next"
    case .previous: "previous"
    case .enter: "enter"
    case .back: "back"
    case .select: "select"
    case .command(let action): "command:\(action)"
    case nil: nil
    default: "other"
    }
  }

  @Test func movesOpensAndStepsBack() {
    #expect(event(.text("j")) == "next")
    #expect(event(.down) == "next")
    #expect(event(.text("k")) == "previous")
    #expect(event(.up) == "previous")
    #expect(event(.text("o")) == "enter")
    #expect(event(.enter) == "enter")
    #expect(event(.escape) == "back")
    #expect(event(.text("x")) == "select")
  }

  @Test func actionKeysNameAndroidsCommands() {
    #expect(event(.text("e")) == "command:done")
    #expect(event(.text("b")) == "command:snooze")
    #expect(event(.text("p")) == "command:pin")
    #expect(event(.text("l")) == "command:label")
    #expect(event(.text("!")) == "command:spam")
    #expect(event(.text("I")) == "command:read")
    #expect(event(.text("U")) == "command:unread")
  }

  @Test func otherKeysAndModifiedOnesAreNone() {
    #expect(event(.text("i")) == nil)
    #expect(event(.text("u")) == nil)
    #expect(event(.text("J")) == nil)
    #expect(event(.text("c")) == nil)
    #expect(event(.text("j"), modified: true) == nil)
    #expect(event(.escape, modified: true) == nil)
  }

  @Test func everyShortcutIsAKey() {
    for shortcut in ListKeys.shortcuts {
      #expect(event(shortcut.key) != nil, Comment(rawValue: shortcut.title))
    }
    #expect(Set(ListKeys.shortcuts.compactMap { ListKeys.command($0.key) }).count == 7)
  }
}
