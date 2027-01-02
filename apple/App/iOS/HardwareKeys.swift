import InboxCore
import SwiftUI
import UIKit

/// the list's hardware keys (`ListKeys`) as key commands, which `KeyCatcherView` offers and passes
/// to `handler`.
@MainActor
final class HardwareKeys {
  /// the one instance, which the catcher asks.
  static let shared = HardwareKeys()

  /// takes a key; set by the screen that has keys while it shows, nil while none does.
  var handler: ((ListKeys.Key) -> Void)?
  /// ends typing in search's field, for Escape (`SearchEscape`); nil while search isn't shown.
  var endSearchTyping: (() -> Void)?

  // the responder `UIApplication.sendAction` last reached.
  fileprivate weak var reached: UIResponder?

  /// the key commands: each shortcut, and its other spellings hidden from the key list.
  let commands: [UIKeyCommand] = ListKeys.shortcuts.enumerated().flatMap { index, shortcut in
    HardwareKeys.spellings(shortcut.key).enumerated().map { spelling, entry in
      let (input, flags) = entry
      let command = UIKeyCommand(
        title: shortcut.title, action: #selector(KeyCatcherView.listKey(_:)), input: input,
        modifierFlags: flags, propertyList: index)
      command.discoverabilityTitle = shortcut.title
      // arrows and Return move or act in a scroll view first otherwise.
      command.wantsPriorityOverSystemBehavior = true
      if !HardwareKeys.repeats { command.repeatBehavior = .nonRepeatable }
      if spelling > 0 { command.attributes = .hidden }
      return command
    }
  }

  // whether a held key repeats, as a keyboard's do; the UI tests' `-noKeyRepeat` turns it off,
  // as a key-up a busy simulator delivers late otherwise lets one press repeat.
  #if DEBUG
    private static let repeats = !ProcessInfo.processInfo.arguments.contains("-noKeyRepeat")
  #else
    private static let repeats = true
  #endif

  // how UIKit may name a key: the first is the one shown.
  private static func spellings(_ key: ListKeys.Key) -> [(String, UIKeyModifierFlags)] {
    switch key {
    case .down: [(UIKeyCommand.inputDownArrow, [])]
    case .up: [(UIKeyCommand.inputUpArrow, [])]
    case .enter: [("\r", [])]
    case .escape: [(UIKeyCommand.inputEscape, [])]
    case .text("!"): [("!", []), ("!", .shift), ("1", .shift)]
    case .text(let text) where text != text.lowercased():
      [(text.lowercased(), .shift), (text, .shift), (text, [])]
    case .text(let text): [(text, [])]
    }
  }

  /// whether `command` may fire now: a screen takes keys.
  func takes(_ command: UIKeyCommand) -> Bool {
    handler != nil && key(command) != nil
  }

  /// passes the key of `command` to the screen.
  func press(_ command: UIKeyCommand) {
    if let key = key(command) { handler?(key) }
  }

  private func key(_ command: UIKeyCommand) -> ListKeys.Key? {
    guard let index = command.propertyList as? Int, ListKeys.shortcuts.indices.contains(index)
    else { return nil }
    return ListKeys.shortcuts[index].key
  }

  /// the first responder, if any.
  var firstResponder: UIResponder? {
    reached = nil
    UIApplication.shared.sendAction(
      #selector(UIResponder.reportToHardwareKeys), to: nil, from: nil, for: nil)
    return reached
  }
}

extension UIResponder {
  // sent to the first responder to learn which it is.
  @objc fileprivate func reportToHardwareKeys() {
    HardwareKeys.shared.reached = self
  }
}

/// an invisible view that holds the first responder whenever no text takes typing.
///
/// as Android's `ListKeys` holds the keyboard's focus whenever nothing inside does, so the keys
/// reach the list first and never a field being typed in. The app's own responders above it in
/// the chain keep their keys.
final class KeyCatcherView: UIView {
  private var observers: [NSObjectProtocol] = []

  override var canBecomeFirstResponder: Bool { true }

  override var keyCommands: [UIKeyCommand]? { HardwareKeys.shared.commands }

  override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
    if action == #selector(listKey(_:)) {
      if let command = sender as? UIKeyCommand {
        return HardwareKeys.shared.takes(command)
      } else {
        return false
      }
    } else {
      return super.canPerformAction(action, withSender: sender)
    }
  }

  /// pass a hardware key to the screen that takes keys.
  @objc func listKey(_ command: UIKeyCommand) {
    HardwareKeys.shared.press(command)
  }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    for observer in observers { NotificationCenter.default.removeObserver(observer) }
    observers = []
    guard window != nil else { return }
    // typing ends, a sheet's keyboard goes or the app comes back: take the keys again.
    let names: [Notification.Name] = [
      UITextField.textDidEndEditingNotification, UITextView.textDidEndEditingNotification,
      UIResponder.keyboardDidHideNotification, UIApplication.didBecomeActiveNotification,
    ]
    observers = names.map { name in
      NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) {
        [weak self] _ in
        MainActor.assumeIsolated { self?.reclaimSoon() }
      }
    }
    reclaimSoon()
  }

  /// reclaim once the change under way has settled, so a field taking over from another keeps it.
  func reclaimSoon() {
    DispatchQueue.main.async { [weak self] in self?.reclaim() }
  }

  /// become the first responder unless a view that takes typing is.
  func reclaim() {
    guard window != nil, !isFirstResponder else { return }
    if let view = HardwareKeys.shared.firstResponder as? UITextView {
      if view.isEditable { return }
    } else if HardwareKeys.shared.firstResponder is UITextInput {
      return
    }
    becomeFirstResponder()
  }
}

/// `KeyCatcherView` in SwiftUI, put behind the screen whose keys it catches.
///
/// it takes the keys again each time `refocus` changes.
struct KeyCatcher<Refocus: Equatable>: UIViewRepresentable {
  /// what, changed, has the catcher take the keys again.
  var refocus: Refocus

  func makeUIView(context: Context) -> KeyCatcherView {
    let view = KeyCatcherView()
    view.isUserInteractionEnabled = false
    view.isAccessibilityElement = false
    return view
  }

  func updateUIView(_ view: KeyCatcherView, context: Context) {
    guard context.coordinator.refocus != refocus else { return }
    context.coordinator.refocus = refocus
    view.reclaimSoon()
  }

  func makeCoordinator() -> Coordinator { Coordinator(refocus: refocus) }

  /// the last `refocus` the catcher took the keys for.
  final class Coordinator {
    /// that value.
    var refocus: Refocus

    init(refocus: Refocus) { self.refocus = refocus }
  }
}

/// escape for search's field in the tab bar, which no system responder takes there.
///
/// put in search's screen, it gives the tab bar's controller an Escape command while the screen
/// shows, which runs `onEscape`. Without a field being typed in, the list's keys take Escape
/// first.
struct SearchEscape: UIViewControllerRepresentable {
  /// ends typing in the field.
  var onEscape: () -> Void

  func makeUIViewController(context: Context) -> Controller { Controller() }

  func updateUIViewController(_ controller: Controller, context: Context) {
    controller.onEscape = onEscape
  }

  /// adds the command to the tab bar's controller while shown.
  final class Controller: UIViewController {
    /// ends typing in the field.
    var onEscape: () -> Void = {}
    private let command = UIKeyCommand(
      input: UIKeyCommand.inputEscape, modifierFlags: [],
      action: #selector(UIViewController.endSearchTyping(_:)))
    private weak var holder: UIViewController?

    override func viewDidAppear(_ animated: Bool) {
      super.viewDidAppear(animated)
      // the field sits in the tab bar, so the key passes the tab bar's controller, not the stack's.
      guard let holder = tabBarController ?? navigationController else { return }
      self.holder = holder
      holder.addKeyCommand(command)
      HardwareKeys.shared.endSearchTyping = { [weak self] in self?.onEscape() }
    }

    override func viewWillDisappear(_ animated: Bool) {
      super.viewWillDisappear(animated)
      holder?.removeKeyCommand(command)
      HardwareKeys.shared.endSearchTyping = nil
    }
  }
}

extension UIViewController {
  /// ends typing in search's field (`SearchEscape`).
  @objc fileprivate func endSearchTyping(_ command: UIKeyCommand) {
    HardwareKeys.shared.endSearchTyping?()
  }
}
