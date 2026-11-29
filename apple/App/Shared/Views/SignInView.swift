import AuthenticationServices
import SwiftUI

/// signed out: the app mark, "Email & Todos", Google sign-in (or why this build can't), the demo
/// in debug builds, and the project's links.
struct SignInView: View {
  @Bindable var app: AppModel
  @Environment(\.paper) private var paper
  @Environment(\.webAuthenticationSession) private var webAuthenticationSession

  var body: some View {
    ZStack {
      paper.page.ignoresSafeArea()
      VStack(spacing: 16) {
        AppLogo().frame(width: 56, height: 56)
        Text("Inbox").font(AppFont.title)
        Text("Email & Todos")
          .font(.subheadline)
          .foregroundStyle(paper.textSecondary)
          .multilineTextAlignment(.center)
        if app.canSignIn {
          Button {
            app.signIn { consent in try await webAuthenticationSession.googleCode(consent: consent)
            }
          } label: {
            Text(app.signingIn ? "Signing in…" : "Sign in with Google")
              .fontWeight(.semibold)
              .foregroundStyle(paper.onAccent)
              .frame(maxWidth: .infinity)
          }
          .buttonStyle(.borderedProminent)
          .controlSize(.large)
          .tint(paper.accent)
          .disabled(app.signingIn)
        } else {
          Text(
            "Sign-in isn't set up in this build yet: the iOS app's Google and Firebase ids in "
              + "apple/Config/Google.xcconfig are still placeholders."
          )
          .font(.footnote)
          .foregroundStyle(paper.danger)
          .multilineTextAlignment(.center)
        }
        if let error = app.signInError {
          Text(error).font(.footnote).foregroundStyle(paper.danger).multilineTextAlignment(
            .center)
        }
        #if DEBUG
          Button("Try the demo") { app.startDemo() }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .tint(paper.accent)
        #endif
        ProjectLinks()
          .padding(.top, 8)
      }
      .frame(maxWidth: 360)
      .padding(24)
    }
  }
}
