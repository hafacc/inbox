import Foundation

/// the addresses compose sends from, as Android core's `compose/Senders.kt`.
public enum SenderList {
  /// whether Gmail lets the account send as `sendAs` (the server checks the same).
  public static func usable(_ sendAs: GmailSendAs) -> Bool {
    sendAs.isPrimary == true || sendAs.verificationStatus == "accepted"
  }

  /// the From list, in web's order (`fromOptions` in web/src/lib/compose/send-as.ts): the
  /// @hafa.cc address once it is active (`activeAddress`), then Gmail's verified send-as
  /// addresses with the account's own first; without a send-as list, the account's address alone.
  public static func senders(
    _ sendAs: [GmailSendAs], accountEmail: String, activeAddress: String?
  ) -> [Mailbox] {
    let primaryName = sendAs.first { $0.isPrimary == true }?.displayName ?? ""
    let usable = sendAs.filter(usable)
    let ordered = usable.filter { $0.isPrimary == true } + usable.filter { $0.isPrimary != true }
    let listed = ordered.map { Mailbox(name: $0.displayName ?? "", email: $0.sendAsEmail) }
    let base = listed.isEmpty ? [Mailbox(name: primaryName, email: accountEmail)] : listed
    if let activeAddress {
      let key = PlainAddress.addressKey(activeAddress)
      return [Mailbox(name: primaryName, email: activeAddress)]
        + base.filter { PlainAddress.addressKey($0.email) != key }
    } else {
      return base
    }
  }

  /// the sender to use for `email`: the one of `senders` with that address (its display name
  /// with it), else `fallback`, as Android core's `senderFor`.
  public static func sender(for email: String, in senders: [Mailbox], fallback: Mailbox)
    -> Mailbox
  {
    let key = PlainAddress.addressKey(email)
    return senders.first { PlainAddress.addressKey($0.email) == key } ?? fallback
  }

  /// the sender a new message starts from, as Android's `defaultFrom`: the one of `senders`
  /// with the address picked in Settings (`savedDefault`), else Gmail's default send-as address
  /// when it is usable and listed, else the first sender; nil when there are none.
  public static func defaultSender(
    _ senders: [Mailbox], sendAs: [GmailSendAs], savedDefault: String?
  ) -> Mailbox? {
    if let savedDefault,
      let saved = senders.first(where: {
        PlainAddress.addressKey($0.email) == PlainAddress.addressKey(savedDefault)
      })
    {
      return saved
    } else if let gmailDefault = sendAs.first(where: { $0.isDefault == true && usable($0) }),
      let listed = senders.first(where: { $0.email == gmailDefault.sendAsEmail })
    {
      return listed
    } else {
      return senders.first
    }
  }
}
