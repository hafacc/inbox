import FirebaseAuth
import Foundation
import InboxCore
import Observation

#if canImport(UIKit)
  import UIKit
#endif

/// whether the app shows light, dark, or follows the phone; kept on the device.
enum Appearance: String, CaseIterable, Identifiable {
  case system
  case light
  case dark

  var id: String { rawValue }

  /// the name shown in Settings.
  var title: String {
    switch self {
    case .system: "System"
    case .light: "Light"
    case .dark: "Dark"
    }
  }
}

/// a shortcut of the app's icon, by its shortcut type (Android's intent actions).
enum QuickAction: String, Sendable {
  /// a new message in the composer.
  case newEmail = "cc.hafa.inbox.action.NEW_EMAIL"
  /// a new todo at the top of the inbox, open to edit.
  case newTodo = "cc.hafa.inbox.action.NEW_TODO"
  /// search, open to type.
  case search = "cc.hafa.inbox.action.SEARCH"
}

/// a screen the demo opens at launch (`-demoScreen <name>`), for checking and screenshots.
enum DemoScreen: String {
  case inbox
  case more
  case moreLabel = "more-label"
  case thread
  case letter
  case wide
  case invite
  case snooze
  case snoozeDate = "snooze-date"
  case snoozeTime = "snooze-time"
  case snoozeTodo = "snooze-todo"
  case snoozeRepeat = "snooze-repeat"
  case done
  case todoEdit = "todo-edit"
  case todoTags = "todo-tags"
  case emailTodo = "email-todo"
  case todoHighlight = "todo-highlight"
  case compose
  case composeParked = "compose-parked"
  case composeSuggest = "compose-suggest"
  case composePhoto = "compose-photo"
  case reply
  case forward
  case schedule
  case search
  case searchKeyboard = "search-keyboard"
  case searchEncrypted = "search-encrypted"
  case searchTag = "search-tag"
  case searchOperator = "search-operator"
  case searchSelect = "search-select"
  case settings
  case todos
  case snoozed
  case outbox
  case drafts
  case draft
  case bundle
  case bundleMore = "bundle-more"
  case bundleEnd = "bundle-end"
  case emptyInbox = "empty-inbox"
  case addressNotice = "address-notice"
  case undoBar = "undo-bar"
  case signin
  case focus
  case imagesBlocked = "images-blocked"
  case unsubscribe
  case older
  case select
  case selectEnd = "select-end"
  case selectTodos = "select-todos"
  case filter
  case filters
  case labels
  case labelSheet = "label-sheet"
  case labelSettings = "label-settings"
  case address
  case addressPick = "address-pick"
  case signature
  case privacy
  case encryption
  case encryptionSetup = "encryption-setup"
  case encryptionLocked = "encryption-locked"
  case encrypted
  case encryptedLocked = "encrypted-locked"
  case composeEncrypted = "compose-encrypted"
  case composeLocked = "compose-locked"
  case composeWarning = "compose-warning"
  case composeNoKey = "compose-no-key"
  case composeGmail = "compose-gmail"
  case sentPlain = "sent-plain"
  case offline
  case offlineThread = "offline-thread"
  case attachments

  #if DEBUG
    /// how the demo's encrypted mail starts for this screen.
    var pgpState: DemoPgpState {
      switch self {
      case .encryptionSetup, .composeNoKey: .off
      case .encryptionLocked, .encryptedLocked, .composeLocked: .locked
      default: .unlocked
      }
    }
  #endif
}

/// the app's session: signed out, or signed in (or in the demo) with a mail model.
@MainActor
@Observable
final class AppModel {
  /// where the session stands.
  enum Phase {
    case signedOut
    case signedIn(MailModel)
  }

  /// where the session stands.
  var phase: Phase = .signedOut
  /// why the last sign-in ended or failed, for the sign-in screen.
  var signInError: String?
  /// whether a sign-in is under way.
  var signingIn = false
  /// light, dark or the phone's choice.
  var appearance: Appearance {
    didSet { SharedLook.defaults.set(appearance.rawValue, forKey: SharedLook.appearanceKey) }
  }
  /// the color theme shown: the account's once it loads, kept on the device so the first frame
  /// and the sign-in screen have it before then, as Android's `ThemeStore`.
  private(set) var shownTheme: String
  /// the demo screen asked for at launch, until shown.
  var demoScreen: DemoScreen?
  /// the app icon's shortcut picked, until the mail screen takes it.
  var quickAction: QuickAction?
  /// the new message another app asked for, kept until the mail screen opens it.
  ///
  /// a mail link or a share; it lasts across sign-in, as Android's. A newer one takes the place of
  /// one still waiting.
  private(set) var inbound: InboundCompose? {
    didSet {
      if !takingInbound, let folder = oldValue?.folder, folder != inbound?.folder {
        ShareInbox.remove(folder)
      }
    }
  }
  // set while the mail screen takes the waiting message, whose files it reads after.
  @ObservationIgnored private var takingInbound = false
  // share folders already taken this run, so a share isn't opened twice.
  @ObservationIgnored private var takenShares: Set<String> = []
  /// runs when a session starts, with its mail, for the phone's notifications.
  var onSessionStart: ((MailModel) -> Void)?
  /// runs when the session ends, for the phone's notifications.
  var onSessionEnd: (() -> Void)?

  private let auth: GoogleAuth?
  // waits for Firebase to read the signed-in user, which a launch before the first unlock can't.
  private var userWatch: AuthStateDidChangeListenerHandle?
  // tells the session when the device is unlocked.
  private var unlockWatch: (any NSObjectProtocol)?
  // the sign-out under way (or the sweep at a launch signed out), which a new session waits for.
  private var signingOut: Task<Void, Never>?

  /// open the new message `request` once the mail screen is up.
  func receive(_ request: InboundCompose) {
    inbound = request
  }

  /// the new message waiting, taken for the mail screen to open; nil when none.
  func takeInbound() -> InboundCompose? {
    let request = inbound
    takingInbound = true
    inbound = nil
    takingInbound = false
    return request
  }

  /// take the shares the share extension left in `root` since the last look.
  ///
  /// `root` is the App Group's by default. The newest opens and older ones are dropped, as Android
  /// keeps only the last request. Folders of shares cut off long ago are removed.
  func takeShares(in root: URL? = ShareInbox.root()) {
    guard let root else { return }
    ShareInbox.removeAbandoned(in: root)
    for (folder, handoff) in ShareInbox.waiting(in: root)
    where takenShares.insert(folder.lastPathComponent).inserted {
      receive(InboundCompose.share(handoff, folder: folder))
    }
  }

  /// whether this build can sign in: its Google and Firebase ids are set.
  var canSignIn: Bool { auth != nil }

  /// the session at launch: the demo when asked for, else the signed-in account, else signed out.
  init(arguments: [String] = ProcessInfo.processInfo.arguments) {
    appearance =
      SharedLook.defaults.string(forKey: SharedLook.appearanceKey).flatMap(
        Appearance.init(rawValue:))
      ?? .system
    shownTheme =
      SharedLook.defaults.string(forKey: SharedLook.themeKey).flatMap {
        AccountSettings.themes.contains($0) ? $0 : nil
      } ?? Themes.defaultTheme.rawValue
    auth = FirebaseConfig.hasPlaceholders ? nil : GoogleAuth()
    // gmail access was lost: the device is cleared as on any sign-out, but changes still waiting
    // for Gmail stay for the account's next sign-in.
    auth?.onReauth = { [weak self] reason in
      self?.finish(forced: true)
      self?.signInError = reason
    }
    #if DEBUG
      if let index = arguments.firstIndex(of: "-demoScreen"), index + 1 < arguments.count {
        demoScreen = DemoScreen(rawValue: arguments[index + 1])
      }
      if arguments.contains("-demo") || demoScreen != nil {
        // a share an earlier run left waiting would open over the demo.
        if let root = ShareInbox.root() { ShareInbox.remove(root) }
        if demoScreen != .signin { startDemo() }
        return
      }
    #endif
    #if canImport(UIKit)
      unlockWatch = NotificationCenter.default.addObserver(
        forName: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil,
        queue: .main
      ) { [weak self] _ in
        MainActor.assumeIsolated { self?.mail?.deviceUnlocked() }
      }
    #endif
    if let auth, let uid = auth.uid {
      begin(GoogleBackend(auth: auth, uid: uid))
    } else if auth != nil, Self.deviceUnlocked {
      // signed out at launch: whatever a sign-out cut short left goes now.
      signingOut = Task { await GoogleBackend.clearLeftovers() }
    } else if let auth {
      // the Keychain hid the user; Firebase reads it again once the device is unlocked.
      userWatch = auth.watchUser { [weak self] uid in
        guard let self, let uid, case .signedOut = self.phase, !self.signingIn,
          self.signingOut == nil
        else { return }
        self.stopWatchingUser()
        self.begin(GoogleBackend(auth: auth, uid: uid))
      }
    }
  }

  private func stopWatchingUser() {
    if let userWatch { auth?.stopWatchingUser(userWatch) }
    userWatch = nil
  }

  // whether files and Keychain items can be read: not before the first unlock after a restart,
  // when a launch can't tell a signed-in account from none.
  private static var deviceUnlocked: Bool {
    #if canImport(UIKit)
      UIApplication.shared.isProtectedDataAvailable
    #else
      true
    #endif
  }

  /// show the account's theme `id` and remember it on this device.
  func showTheme(_ id: String) {
    guard id != shownTheme, AccountSettings.themes.contains(id) else { return }
    shownTheme = id
    SharedLook.defaults.set(id, forKey: SharedLook.themeKey)
  }

  /// the mail model while signed in.
  var mail: MailModel? {
    if case .signedIn(let model) = phase { model } else { nil }
  }

  private func begin(_ backend: any MailBackend) {
    let model = MailModel(backend: backend)
    phase = .signedIn(model)
    model.start()
    onSessionStart?(model)
  }

  private func endSession() {
    mail?.stop()
    phase = .signedOut
    onSessionEnd?()
  }

  #if DEBUG
    /// open the demo's made-up mail.
    func startDemo() {
      signInError = nil
      let offline = demoScreen == .offline || demoScreen == .offlineThread
      begin(DemoBackend(pgpState: demoScreen?.pgpState ?? .unlocked, offline: offline))
    }
  #endif

  /// sign in with Google and get a Firebase session.
  ///
  /// `authorize` shows Google's sign-in (its argument forcing the consent screen) and returns an
  /// authorization code; the server keeps the grant and hands back a Firebase session. The consent
  /// screen comes first on a device that never linked Gmail, and again when the server got no
  /// refresh token (`SignInConsent`).
  func signIn(authorize: @escaping @MainActor (_ consent: Bool) async throws -> String) {
    guard let auth, !signingIn else { return }
    stopWatchingUser()
    signingIn = true
    signInError = nil
    Task {
      defer { signingIn = false }
      await signingOut?.value
      do {
        try await SignInConsent.run(
          linkedBefore: auth.linkedBefore, authorize: authorize,
          complete: { code in try await auth.completeSignIn(code: code) })
        if let uid = auth.uid {
          begin(GoogleBackend(auth: auth, uid: uid))
        }
      } catch is CancellationError {
        return
      } catch {
        signInError = "Sign-in didn't finish. Try again."
      }
    }
  }

  /// what signing out would lose, while sign-out asks first.
  var signOutQuestion: String?

  /// sign out, first asking when changes haven't reached Gmail yet (`MailModel.signOutWarning`).
  func askSignOut() {
    if let warning = mail?.signOutWarning {
      signOutQuestion = warning
    } else {
      signOut()
    }
  }

  /// sign out of the account (or leave the demo).
  func signOut() {
    finish(forced: false)
  }

  // ends the session at once and signs out behind it, once the changes and drafts it kept are
  // written; `forced` (Gmail access lost) keeps its unsent work for the account's next sign-in.
  // A sign-in waits for it.
  private func finish(forced: Bool) {
    let model = mail
    endSession()
    let previous = signingOut
    let auth = auth
    signingOut = Task {
      await previous?.value
      if let model {
        await model.stopped()
        await model.backend.signOut(forced: forced)
      } else if let auth, let uid = auth.uid {
        await auth.signOut(uid: uid)
      }
    }
  }

  /// delete the account on the server, then sign out as ``signOut()`` does, clearing the device
  /// once the session's writes are done.
  func deleteAccount() async throws {
    guard let model = mail else { return }
    try await model.backend.deleteAccount()
    endSession()
    let previous = signingOut
    signingOut = Task {
      await previous?.value
      await model.stopped()
      await model.backend.clearDeletedAccount()
    }
  }
}
