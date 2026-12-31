import FirebaseAuth
import FirebaseCore
import FirebaseFunctions
import Foundation
import InboxCore
import UserNotifications

/// rewrites a new-mail notification before it shows, as Android's `PushService` does on the phone.
///
/// an encrypted message's push carries only who sent it, so the extension fetches the message raw
/// and decrypts it with the key the app unlocked (the shared Keychain group), and shows its subject
/// and text. When it can't (no key here, signed out, offline, out of time) the server's "Encrypted
/// message from …" stands. It keeps the server's grouping by thread, offers Done only when the push
/// carries an action token, Reply all instead of Reply when the message reaches more than one other
/// person, as Android's `Notifier`, and for a sign-in code (`signInCode`) a "Copy 123456" button in
/// Snooze's place, in a category it registers for that code. New mail in a thread also takes back
/// the reminder the phone set for that thread's snooze, as the mail woke it. A push for another
/// account than the one signed in here (or while signed out) still shows, as iOS lets an extension
/// drop a notification only with an entitlement Apple grants on request, but with no buttons and
/// nothing done for it; Android drops it.
final class NotificationService: UNNotificationServiceExtension {
  private let delivery = Delivery()

  override func didReceive(
    _ request: UNNotificationRequest,
    withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void
  ) {
    guard let content = request.content.mutableCopy() as? UNMutableNotificationContent else {
      return contentHandler(request.content)
    }
    delivery.start(content, contentHandler)
    let info = request.content.userInfo
    let account = info["account"] as? String ?? ""
    guard let user = EncryptedPreview.signedIn(account) else {
      content.categoryIdentifier = ""
      return delivery.finish()
    }
    let threadId = info["threadId"] as? String ?? ""
    if !threadId.isEmpty {
      UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [
        SnoozeReminderIds.request(threadId)
      ])
    }
    let messageId = info["messageId"] as? String ?? ""
    let canDone = !(info["actionToken"] as? String ?? "").isEmpty
    let code = info["signInCode"] as? String ?? ""
    // until the code's own category is registered, the starting one names the button "Copy code".
    content.categoryIdentifier =
      code.isEmpty
      ? NotificationKinds.message(canDone: canDone, replyAll: false)
      : NotificationKinds.messageCode(canDone: canDone)
    guard !messageId.isEmpty else { return delivery.finish() }
    let encrypted = info["encrypted"] as? String == "true"
    let delivery = delivery
    let uid = user.uid
    let email = user.email ?? account
    delivery.work = Task {
      let gmail = GmailClient(tokens: TokenCache { try await EncryptedPreview.gmailToken() })
      async let offersReplyAll = ReplyKind.replyAll(
        messageId: messageId, uid: uid, email: email, gmail: gmail)
      if encrypted,
        let preview = await EncryptedPreview.read(messageId: messageId, uid: uid, gmail: gmail)
      {
        delivery.update { content in
          let body = [preview.subject, preview.snippet].filter { !$0.isEmpty }
          if !body.isEmpty { content.body = body.joined(separator: "\n") }
        }
      }
      let replyAll = await offersReplyAll
      if !code.isEmpty {
        let category = await NotificationKinds.registerCode(
          code, canDone: canDone, replyAll: replyAll)
        delivery.update { content in content.categoryIdentifier = category }
      } else if replyAll {
        delivery.update { content in
          content.categoryIdentifier = NotificationKinds.message(canDone: canDone, replyAll: true)
        }
      }
      delivery.finish()
    }
  }

  override func serviceExtensionTimeWillExpire() {
    delivery.work?.cancel()
    delivery.finish()
  }
}

/// the notification being rewritten and its handler, which is called once.
private final class Delivery: @unchecked Sendable {
  private let lock = NSLock()
  private var content: UNMutableNotificationContent?
  private var handler: ((UNNotificationContent) -> Void)?
  private var running: Task<Void, Never>?

  /// the fetch and decryption under way.
  var work: Task<Void, Never>? {
    get { lock.withLock { running } }
    set { lock.withLock { running = newValue } }
  }

  /// begin with the server's `content`, to be handed to `handler`.
  func start(
    _ content: UNMutableNotificationContent, _ handler: @escaping (UNNotificationContent) -> Void
  ) {
    lock.withLock {
      self.content = content
      self.handler = handler
    }
  }

  /// change the content, unless it was already handed over.
  func update(_ change: (UNMutableNotificationContent) -> Void) {
    lock.withLock {
      if let content, handler != nil { change(content) }
    }
  }

  /// hand the content over, once.
  func finish() {
    let (content, handler) = lock.withLock {
      let pair = (self.content, self.handler)
      self.handler = nil
      return pair
    }
    if let content, let handler { handler(content) }
  }
}

/// an encrypted message's subject and text, read on the phone for its notification.
enum EncryptedPreview {
  /// fetch message `messageId` of the signed-in account `uid` raw through `gmail`, decrypt it
  /// with the key this phone unlocked and return its subject and the start of its text; nil when
  /// it can't be opened here.
  static func read(messageId: String, uid: String, gmail: GmailClient) async -> DecryptedPreview? {
    guard let key = try? KeychainVault(account: uid).load() else { return nil }
    do {
      let raw = try await gmail.getRawMessage(id: messageId)
      let bytes = Mime.decodeBase64Url(raw.raw ?? "")
      let mail = try Pgp.decryptedRawMail(
        id: messageId, threadId: raw.threadId, labelIds: raw.labelIds, bytes: bytes,
        decryptionKeys: [key], verificationKeys: [])
      return DecryptedPreview(
        subject: mail.message.payload?.header("Subject") ?? "", snippet: mail.snippet)
    } catch {
      return nil
    }
  }

  /// the signed-in user, when the push is for them (`account`, their Gmail address; InboxCore's
  /// `Push.isForAccount`).
  static func signedIn(_ account: String) -> User? {
    FirebaseConfig.configure()
    guard FirebaseApp.app() != nil, let user = Auth.auth().currentUser,
      Push.isForAccount(account, signedInEmail: user.email)
    else { return nil }
    return user
  }

  /// a Gmail access token from the `gmailToken` callable, as the app's `GoogleAuth` gets one.
  static func gmailToken() async throws -> AccessToken {
    let result = try await Functions.functions(region: FirebaseConfig.functionsRegion)
      .httpsCallable("gmailToken").call()
    let data = result.data as? [String: Any]
    guard let token = data?["accessToken"] as? String else { throw URLError(.badServerResponse) }
    let expiresAt = (data?["expiresAt"] as? NSNumber)?.int64Value ?? 0
    return AccessToken(token: token, expiresAt: expiresAt)
  }
}

/// whether a notification's answer is Reply all, as Android's `Notifier.replyKind`.
enum ReplyKind {
  /// how long the answer waits to learn whom the message reaches, as the app's
  /// `MailModel.notificationReplyWait`.
  static let wait: Duration = .seconds(3)

  /// whether message `messageId` of the signed-in account `uid` (Gmail address `email`) reaches
  /// more than one other person, by its recipient headers read through `gmail` and the account's
  /// own addresses the app keeps; false (Reply) when that can't be learned within ``wait``.
  static func replyAll(messageId: String, uid: String, email: String, gmail: GmailClient) async
    -> Bool
  {
    let own = OwnAddresses.load(uid: uid) + [email]
    let ask = Task { () -> Bool in
      if let message = try? await gmail.getMessageRecipients(id: messageId) {
        return Compose.offersReplyAll(Compose.replyParticipants(message), ownAddresses: own)
      } else {
        return false
      }
    }
    let timer = Task {
      try? await Task.sleep(for: wait)
      ask.cancel()
    }
    let learned = await ask.value
    timer.cancel()
    return learned
  }
}
