# apple/ — Inbox for iPhone

- xcodegen: `project.yml` is the source; `Inbox.xcodeproj` is generated and committed. Run
  `make generate` after adding, moving or deleting a file or editing `project.yml`.
- One app target and scheme, `Inbox`, with `InboxTests` (app-hosted unit tests) and `InboxUITests`
  (the demo driven by real key presses; Return is a typed `"\n"` and Escape a private
  `XCDeviceEvent`, as XCTest's own Return and Escape send nothing). iOS 26, iPhone
  only, Swift 6, warnings are errors. `App/Shared` compiles for every platform, `App/iOS` only for
  iOS (a `destinationFilters` entry), so a macOS destination can be added later with its own
  `App/macOS`.
- Once Apple approves the default mail app request
  (https://developer.apple.com/contact/request/default-mail-client), add
  `com.apple.developer.mail-client = true` to `Config/Inbox-iOS.entitlements`.
- Bundle id `cc.hafa.inbox`; team in `Config/Signing.xcconfig`; version in
  `Config/Versions.xcconfig`.
- Package pins: the app's whole graph is pinned in
  `Inbox.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved`, InboxCore's own
  (SwiftSoup only, as `swift test` writes it) in `InboxCore/Package.resolved`; commit both. Without
  the first, Xcode writes the app's graph into InboxCore's file instead. After changing a package
  in `project.yml` or `Package.swift`, build once and commit what changed. `make generate` uses
  xcodegen's cache, so it leaves the project untouched (and an open Xcode doesn't reload it) unless
  `project.yml` or the file list changed.
- OpenPGP: `InboxCore/PGP` (GopenPGP for gomobile) is built by the hand-started pgp-release
  workflow into a GitHub release; `InboxCore/Package.swift`'s `binaryTarget` names its URL and
  checksum. After changing `InboxCore/PGP`, run the workflow and update both.
- Google and Firebase ids live in `Config/Google.xcconfig` and reach the app through
  `Info-iOS.plist`. A value starting `PLACEHOLDER_` means it isn't set; `FirebaseConfig.hasPlaceholders`
  then turns sign-in off and the sign-in screen says so.
- Firebase is configured in code (`GoogleAuth.configureFirebase`), not from a
  `GoogleService-Info.plist`. Functions run in `us-central1`.
- Sign-in: Google's OAuth page in a `WebAuthenticationSession` gives an authorization code issued to
  the Web client, redirected to `https://inbox.hafa.cc/oauth/ios` (`GoogleOAuthRequest`); the
  `signIn` callable exchanges it, keeps the grant and returns Google's id and access tokens, which
  sign in to Firebase through its Google provider (`SignInResult`). As Android:
  `prompt=consent` on a device's first sign-in (`linkedBefore`, cleared on every sign-out), and once
  more with consent when the server answers `reauth` (`SignInConsent`). Gmail tokens come from the
  `gmailToken` callable through InboxCore's `TokenCache`. A `reauth` failure from `gmailToken`
  signs out.
- All mail and account access goes through the `MailBackend` protocol: `GoogleBackend` for a real
  account, `DemoBackend` (debug only) for the demo. Views talk to `MailModel`, never to a backend
  type.
- Firestore shapes follow `firebase/firestore.rules`; whole numbers are written as `Int64`.
- Shared rules (sections, snooze, send times, time formats, MIME, reply start, todos, label icons,
  theme tokens) live in InboxCore, ported from `shared/` with its fixtures. The app only calls them
  and adapts their types to its views (`ListLayout`, `RowSnooze`, `TimeChoices`, `GmailReading`,
  `ComposeStart`); never copy a rule into the app. A rule with no port yet is ported to InboxCore
  first.
- `InboxCore`'s `Generated*.swift` files come from data in `shared/` (reserved names, themes, label
  icons, CSS colors, the EFF wordlist): after changing one, run `make generate-shared-data`. Tests
  fail while they differ.
- Resources come from the repo, not copies: `docs/privacy.md`, `docs/support.md`
  and `shared/themes/*.json` are referenced from `project.yml`.
- The demo uses only made-up people at `example` domains, plus the demo account's own
  `example@hafa.cc` (a reserved name, so no one can hold it). Never put a real address or account in it.
- Behavior matches Android: rightward swipe snoozes, leftward marks done; the menu's order; 24-hour
  times everywhere.
- Formatting: `swift format` with `.swift-format` (2 spaces, 100 columns); `make lint` must be
  clean. `make test` runs InboxCore's tests and `InboxTests`.
- Test files from `shared/` reach the tests through their bundles, because Xcode Cloud runs the
  tests on a machine without the repo: InboxCore's `address`, `testdata`, `themes` and `wordlists`
  are links beside its tests, copied as resources (`sharedFolder` in `Fixtures.swift`), and
  `InboxTests` gets `rich-fixtures.json` from `project.yml`. Never read a file through `#filePath`.
- CI: the tests run in Xcode Cloud, in a workflow named `tests` with one Test action, scheme
  `Inbox`, platform iOS (the scheme's Test action runs `InboxCoreTests`, `InboxTests` and
  `InboxUITests`). It starts on every pull request change and every change to main, with no file
  filter, and by hand (Manual Start); auto-cancel is off for main, so that each of its commits gets
  a result. `.github/workflows/apple-tests.yml`'s `xcode-cloud` job waits for its check on the
  exact commit and fails if it fails, never starts within 30 minutes or doesn't finish within 90;
  its `lint` job runs `make lint`'s command on Linux.
- Release: run the `cut ios` GitHub workflow (`cut-ios.yml`) from main with a patch, minor or major
  bump. It waits for `apple-tests.yml` on main's tip, rewrites the line in `Config/Versions.xcconfig`,
  commits `ios-v<version>` to main, pushes the tag `ios-v<version>` and fails if Xcode Cloud hasn't
  started on it within 30 minutes. Xcode Cloud's `release` workflow starts on tags beginning `ios-v`:
  one Archive action, platform iOS, scheme `Inbox`, Release, with a TestFlight Internal Testing
  post-action. Xcode Cloud supplies the build number, so `CURRENT_PROJECT_VERSION` stays `1`. App
  Store submission is done from App Store Connect.
- Check a change on the iPhone 18 Pro simulator with `-demoScreen <name>` and a screenshot
  (`xcrun simctl io booted screenshot`).
