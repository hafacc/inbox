# Inbox for iPhone

The native iOS app: SwiftUI, iOS 26, iPhone only, on the same Gmail account, Firebase project and
synced settings as the web app and Android.

```
App/Shared/         Views, models and Google glue, compiled for every platform
App/Shared/Demo/    The debug-only demo account (made-up mail)
App/iOS/            iOS-only code: app delegate, the HTML web view, the thread page swipe
App/Share/          The share sheet's extension: saves what's shared for the app to open as an email
App/Resources/      Asset catalog and privacy manifest
Config/             Info.plist, entitlements, xcconfigs (versions, signing, Google ids), icon script
InboxCore/          Swift package: the shared rules and the Gmail, People, Calendar and Firestore code
project.yml         xcodegen spec → Inbox.xcodeproj (committed)
```

Package versions are pinned by the committed `Package.resolved` files (the app's in
`Inbox.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/`, InboxCore's in `InboxCore/`), so a
clean checkout builds the same versions.

## Build

```sh
cd apple
make generate   # after adding, moving or deleting files, or editing project.yml
make build      # or open Inbox.xcodeproj and run the Inbox scheme
make test       # InboxCore's tests and the app's (InboxTests)
make lint       # swift format, strict
```

The OpenPGP framework (GopenPGP bound with gomobile, from `InboxCore/PGP`) comes prebuilt from a
GitHub release, which SwiftPM downloads; building the app needs no Go. To change `InboxCore/PGP`,
run the pgp-release workflow, then point the `binaryTarget` in `InboxCore/Package.swift` at the new
release's URL and checksum.

## Try it without an account

Debug builds have a demo: tap **Try the demo** on the sign-in screen, or launch with `-demo`. A
second argument, `-demoScreen <name>`, opens a screen straight away (`inbox`, `more`,
`more-label`, `thread`, `letter`, `invite`, `snooze`, `compose`, `reply`, `schedule`, `search`,
`search-keyboard`, `search-encrypted`, `settings`, `todos`, `snoozed`, `outbox`, `drafts`, `draft`,
`bundle`, `signin`, `select`, `select-todos`, `filter`, `encryption`, `encryption-setup`,
`encryption-locked`, `encrypted`, `encrypted-locked`, `compose-encrypted`, `compose-locked`):

```sh
xcrun simctl launch booted cc.hafa.inbox -demoScreen thread
```

## Sign-in setup

Sign-in needs the iOS app's own ids in `Config/Google.xcconfig`; until they are filled in, the app
says sign-in isn't set up and offers only the demo.

Sign-in itself is Google's OAuth page in the system's sign-in sheet, asking for a code issued to
the **Web** client (the one the `signIn` function exchanges with its secret). Google sends it to
`https://inbox.hafa.cc/oauth/ios`, which the sheet catches through the app's `webcredentials`
associated domain, so that URI must be listed under the Web client's Authorized redirect URIs.

1. Google Cloud console → APIs & Services → Credentials → Create OAuth client ID → iOS, bundle id
   `cc.hafa.inbox`. Put the part of its client id before `.apps.googleusercontent.com` in
   `GOOGLE_IOS_CLIENT_PREFIX`.
2. Firebase console → Project settings → Add app → iOS, bundle id `cc.hafa.inbox`. From its
   `GoogleService-Info.plist`, put `GOOGLE_APP_ID` in `FIREBASE_IOS_APP_ID` and `API_KEY` in
   `FIREBASE_IOS_API_KEY`. The plist itself isn't used; the app configures Firebase in code.
3. Push: the APNs key is uploaded in Firebase → Project settings → Cloud Messaging. The app
   saves its token as `users/{uid}/devices/{token}` with `platform: "ios"`, but iOS shows nothing
   for a data-only push, so the server's message (`fcmMessage` in `functions/src/lib/notification.ts`) also needs an
   `apns` block: `headers: { "apns-priority": "10", "apns-push-type": "alert" }` and
   `payload.aps`: `alert: { title: sender, body: subject + "\n" + snippet }` (for encrypted mail,
   `"Encrypted message from <sender>"`), `sound: "default"`, `"mutable-content": 1`,
   `category: "message"`, `"thread-id": threadId`, and the `apns-collapse-id` header set to the
   thread id; FCM puts the data keys beside `aps`. Other kinds (`snooze`, `clear`) get
   `apns-priority: 5`, `apns-push-type: background` and `aps: { "content-available": 1 }`. The
   Done, Snooze and Reply buttons come from the `message` category the app registers.
