import InboxCore
import Testing
import UIKit

@testable import Inbox

/// the list's hardware keys as key commands: one shown per shortcut, each reaching the screen.
@MainActor
@Suite(.serialized) struct HardwareKeysTests {
  private let keys = HardwareKeys.shared

  private func command(_ input: String, _ flags: UIKeyModifierFlags = []) throws -> UIKeyCommand {
    try #require(keys.commands.first { $0.input == input && $0.modifierFlags == flags })
  }

  @Test func eachShortcutIsShownOnce() {
    let shown = keys.commands.filter { !$0.attributes.contains(.hidden) }
    #expect(shown.count == ListKeys.shortcuts.count)
    #expect(Set(shown.map(\.title)) == Set(ListKeys.shortcuts.map(\.title)))
  }

  @Test func theCatcherHoldsTheKeysButNotFromTyping() throws {
    let window = try #require(
      UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        .flatMap(\.windows).first { $0.isKeyWindow })
    let catcher = KeyCatcherView()
    let field = UITextField()
    window.addSubview(catcher)
    window.addSubview(field)
    defer {
      catcher.removeFromSuperview()
      field.removeFromSuperview()
    }
    keys.handler = { _ in }
    defer { keys.handler = nil }
    catcher.reclaim()
    #expect(catcher.isFirstResponder)
    let target = UIResponder.target(catcher)(
      forAction: #selector(KeyCatcherView.listKey(_:)), withSender: try command("j"))
    #expect(target as? KeyCatcherView === catcher)
    #expect(catcher.keyCommands?.count == keys.commands.count)
    field.becomeFirstResponder()
    catcher.reclaim()
    #expect(field.isFirstResponder)
    field.resignFirstResponder()
    catcher.reclaim()
    #expect(catcher.isFirstResponder)
    catcher.resignFirstResponder()
  }

  @Test func keysReachTheScreenOnlyWhileOneTakesThem() throws {
    var pressed: [ListKeys.Key] = []
    keys.handler = nil
    #expect(!keys.takes(try command("j")))
    keys.handler = { pressed.append($0) }
    defer { keys.handler = nil }
    let presses: [(String, UIKeyModifierFlags)] = [
      ("j", []), (UIKeyCommand.inputDownArrow, []), ("i", .shift), ("1", .shift),
      (UIKeyCommand.inputEscape, []),
    ]
    for (input, flags) in presses {
      let found = try command(input, flags)
      #expect(keys.takes(found), Comment(rawValue: input))
      keys.press(found)
    }
    #expect(pressed == [.text("j"), .down, .text("I"), .text("!"), .escape])
  }
}
