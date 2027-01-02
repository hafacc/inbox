import FirebaseFirestore
import FirebaseFunctions
import FirebaseMessaging
import Foundation
import InboxCore

/// this phone's FCM token in `users/{uid}/devices/{token}`, so the server notifies it.
///
/// it matches Android's `Devices`. FCM runs on Firebase installation ids, as on Android (the Info
/// plist's `FirebaseMessagingInstallationIdEnabled`), so the token is the id `register()` hands the
/// delegate. Only a real account's session registers; the demo never does.
@MainActor
final class PushDevices {
  /// the app's one instance.
  static let shared = PushDevices()

  private static let tokenKey = "push.token"
  // a device doc a sign-out couldn't delete (offline), tried again at the account's next sign-in.
  private static let pendingUidKey = "push.pendingUid"
  private static let pendingTokenKey = "push.pendingToken"
  private static let deleteWait: Duration = .seconds(5)
  private let defaults = UserDefaults.standard
  // the signed-in account this phone's device doc belongs to; nil while signed out or in the demo.
  private var uid: String?

  private static func savedKey(_ uid: String) -> String { "push.saved.\(uid)" }

  private func user(_ uid: String) -> DocumentReference {
    Firestore.firestore().collection("users").document(uid)
  }

  /// ask FCM for a token and save the one already known for `uid`; a new one arrives through
  /// `tokenIssued`.
  func register(uid: String) async {
    self.uid = uid
    await finishForget(uid: uid)
    if let token = defaults.string(forKey: Self.tokenKey) {
      await save(uid: uid, token: token)
    }
    try? await Messaging.messaging().register()
  }

  /// called once this phone's token is saved on the signed-in account.
  var onSaved: (@MainActor () -> Void)?

  /// remember a token FCM issued, and save it while an account is signed in.
  func tokenIssued(_ token: String) async {
    defaults.set(token, forKey: Self.tokenKey)
    if let uid { await save(uid: uid, token: token) }
  }

  private func save(uid: String, token: String) async {
    guard self.uid == uid else { return }
    let previous = defaults.string(forKey: Self.savedKey(uid))
    if let previous, previous != token { await removeDevice(uid: uid, token: previous) }
    do {
      try await user(uid).collection("devices").document(token).setData([
        "platform": "ios", "lastSeen": FieldValue.serverTimestamp(),
      ])
      // the account signed out meanwhile: the doc goes now, or at its next sign-in.
      guard self.uid == uid else {
        if !(await removeDevice(uid: uid, token: token)) {
          defaults.set(uid, forKey: Self.pendingUidKey)
          defaults.set(token, forKey: Self.pendingTokenKey)
        }
        return
      }
      defaults.set(token, forKey: Self.savedKey(uid))
      onSaved?()
    } catch {
      return
    }
  }

  // deletes the device doc and its `meta/snoozeWaits` entry (by field path, leaving other phones'
  // entries alone) as separate writes, each waiting at most `deleteWait`: offline Firestore never
  // answers.
  @discardableResult
  private func removeDevice(uid: String, token: String) async -> Bool {
    let device = user(uid).collection("devices").document(token)
    let waits = user(uid).collection("meta").document("snoozeWaits")
    async let waitGone = Self.finishes(within: Self.deleteWait) {
      try await waits.setData(
        ["waits": [token: FieldValue.delete()]], mergeFields: [FieldPath(["waits", token])])
    }
    async let deviceGone = Self.finishes(within: Self.deleteWait) { try await device.delete() }
    let (waitRemoved, deviceRemoved) = await (waitGone, deviceGone)
    return waitRemoved && deviceRemoved
  }

  // deletes the device doc a sign-out of `uid` left, now that `uid` is signed in again (the rules
  // allow it only then); another account's is left for the server, which drops it once FCM
  // refuses the token.
  private func finishForget(uid: String) async {
    guard let pendingUid = defaults.string(forKey: Self.pendingUidKey) else { return }
    if pendingUid == uid, let token = defaults.string(forKey: Self.pendingTokenKey),
      !(await removeDevice(uid: uid, token: token))
    {
      return
    }
    defaults.removeObject(forKey: Self.pendingUidKey)
    defaults.removeObject(forKey: Self.pendingTokenKey)
  }

  /// take this phone off `uid` as sign-out does, while still signed in (the rules need it): its
  /// device doc and snooze wait go, then FCM gives up the token.
  func forget(uid: String) async {
    self.uid = nil
    let saved = defaults.string(forKey: Self.savedKey(uid))
    defaults.removeObject(forKey: Self.savedKey(uid))
    defaults.removeObject(forKey: Self.tokenKey)
    if let saved, !(await removeDevice(uid: uid, token: saved)) {
      defaults.set(uid, forKey: Self.pendingUidKey)
      defaults.set(saved, forKey: Self.pendingTokenKey)
    }
    try? await Messaging.messaging().unregister()
  }

  /// give up the token and forget every saved one, leaving Firestore alone: the account is gone.
  func release() async {
    if let uid { defaults.removeObject(forKey: Self.savedKey(uid)) }
    uid = nil
    defaults.removeObject(forKey: Self.tokenKey)
    try? await Messaging.messaging().unregister()
  }

  /// record under this phone's token the next snooze it waits on.
  ///
  /// the record, in `users/{uid}/meta/snoozeWaits`, holds `wait` (nil when none) and the latest end
  /// it set a reminder for ahead of time (`scheduledThrough`), stamped with the server's time, so
  /// the server pings it only for snooze changes that concern it, as Android's
  /// `Devices.setSnoozeWait`; a change at or before `scheduledThrough` does, since a reminder set
  /// may have to move. Returns whether the server took it within a few seconds (false before the
  /// token is saved, offline, or refused).
  func setSnoozeWait(uid: String, wait: SnoozeEnd?, scheduledThrough: String?) async -> Bool {
    guard let token = defaults.string(forKey: Self.savedKey(uid)) else { return false }
    var entry: [String: Any] = ["updatedAt": FieldValue.serverTimestamp()]
    if let wait {
      entry["itemId"] = wait.itemId
      entry["snoozeUntil"] = wait.until
    }
    if let scheduledThrough { entry["scheduledThrough"] = scheduledThrough }
    let waits = user(uid).collection("meta").document("snoozeWaits")
    return await Self.finishes(within: .seconds(10)) {
      try await waits.setData(
        ["waits": [token: entry]], mergeFields: [FieldPath(["waits", token])])
    }
  }

  /// whether this phone's token is saved on the device docs of `uid`.
  func hasSavedToken(uid: String) -> Bool {
    defaults.string(forKey: Self.savedKey(uid)) != nil
  }

  // whether `work` succeeded within `limit`; work still running then is left to finish alone.
  private static func finishes(
    within limit: Duration, _ work: @escaping @MainActor () async throws -> Void
  ) async -> Bool {
    await withCheckedContinuation { continuation in
      let once = ResumeOnce(continuation)
      Task { @MainActor in
        let succeeded = (try? await work()) != nil
        once.resume(succeeded)
      }
      Task {
        try? await Task.sleep(for: limit)
        once.resume(false)
      }
    }
  }
}

/// resumes a continuation with the first answer only.
private final class ResumeOnce: @unchecked Sendable {
  private let lock = NSLock()
  private var continuation: CheckedContinuation<Bool, Never>?

  init(_ continuation: CheckedContinuation<Bool, Never>) {
    self.continuation = continuation
  }

  /// resume with `value`, unless already resumed.
  func resume(_ value: Bool) {
    let pending = lock.withLock {
      let pending = continuation
      continuation = nil
      return pending
    }
    pending?.resume(returning: value)
  }
}
