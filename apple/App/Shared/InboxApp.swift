import InboxCore
import SwiftUI

/// the app: the sign-in screen while signed out, else the mail.
@main
struct InboxApp: App {
  #if os(iOS)
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
  #endif
  @State private var app: AppModel
  @Environment(\.scenePhase) private var scenePhase

  init() {
    let app = AppModel()
    _app = State(initialValue: app)
    #if os(iOS)
      PushCenter.shared.attach(app)
      SavedMailRefresh.shared.attach(app)
      ChangeFlush.shared.attach(app)
      QuickActions.shared.attach(app)
    #endif
  }

  var body: some Scene {
    WindowGroup {
      RootView(app: app)
        .onOpenURL { url in
          if let request = InboundCompose.link(url) { app.receive(request) }
        }
    }
    .onChange(of: scenePhase) { _, phase in
      // typing waiting to pause is saved now, as the app may not run again until relaunched.
      if phase == .background { app.mail?.flushTodoTyping() }
      // the share extension can't bring the app up; what it left opens when the app next does.
      if phase == .active { app.takeShares() }
      #if os(iOS)
        if phase != .inactive { PushCenter.shared.registerCategories() }
      #endif
    }
  }
}

/// the session's screen in the theme's colors.
struct RootView: View {
  @Bindable var app: AppModel
  @Environment(\.colorScheme) private var systemScheme

  private var scheme: ColorScheme {
    switch app.appearance {
    case .system: systemScheme
    case .light: .light
    case .dark: .dark
    }
  }

  private var themeId: String { app.shownTheme }

  // the account's theme once its settings are read, nil before.
  private var accountTheme: String? {
    guard let mail = app.mail, mail.account.profileLoaded else { return nil }
    return mail.account.settings.theme
  }

  var body: some View {
    let paper = Paper(themeId: themeId, mode: scheme == .dark ? .dark : .light)
    Group {
      switch app.phase {
      case .signedOut:
        SignInView(app: app)
      case .signedIn(let mail):
        MailScreen(app: app, model: mail).environment(\.labelTagTones, mail.labelTagTones)
      }
    }
    .environment(\.paper, paper)
    .tint(paper.accent)
    .foregroundStyle(paper.text, paper.textSecondary, paper.faint)
    .preferredColorScheme(app.appearance == .system ? nil : scheme)
    // colors ease over when the theme or light and dark change, as Android's.
    .animation(.easeInOut(duration: 0.2), value: themeId)
    .animation(.easeInOut(duration: 0.2), value: scheme)
    .onChange(of: accountTheme, initial: true) { _, theme in
      if let theme { app.showTheme(theme) }
    }
    .alert(
      "Sign out anyway?",
      isPresented: Binding(
        get: { app.signOutQuestion != nil }, set: { if !$0 { app.signOutQuestion = nil } }),
      presenting: app.signOutQuestion
    ) { _ in
      Button("Sign out", role: .destructive) { app.signOut() }
      Button("Cancel", role: .cancel) {}
    } message: { warning in
      Text(warning)
    }
  }
}
