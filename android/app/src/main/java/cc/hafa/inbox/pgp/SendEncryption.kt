package cc.hafa.inbox.pgp

import cc.hafa.inbox.core.compose.addressKey
import cc.hafa.inbox.core.mail.Person
import cc.hafa.inbox.core.pgp.ENCRYPTING_DOMAIN
import cc.hafa.inbox.core.pgp.EncryptionReason
import cc.hafa.inbox.core.pgp.PlainReason
import cc.hafa.inbox.core.pgp.encryptionDecision
import cc.hafa.inbox.core.pgp.splitAddress

/** How a message in the composer goes out, as the composer shows it (web's `SendEncryption`). */
sealed interface SendEncryption {
    /** from @hafa.cc, every recipient has a key, and this phone holds the account's */
    data object Encrypted : SendEncryption

    /**
     * Some recipients ([missing]) were found to have no key; [warn] when others have one, [quiet]
     * when the account has no key of its own (so nothing is said about who lacks one).
     */
    data class Missing(
        /** recipients found to have no key */
        val missing: List<Person>,
        /** some other recipient has a key */
        val warn: Boolean,
        /** the account has no key, so the composer's line stays away */
        val quiet: Boolean,
    ) : SendEncryption

    /** everyone has a key, but this phone hasn't unlocked the account's */
    data object Locked : SendEncryption

    /** still looking up keys */
    data object Pending : SendEncryption

    /** everyone has a key, but the account has none of its own yet */
    data object NoOwnKey : SendEncryption

    /** not from @hafa.cc, or no recipients yet */
    data object Plain : SendEncryption
}

/** Whether [address] is on the domain whose mail is encrypted. */
fun isEncryptingAddress(address: String): Boolean =
    runCatching { splitAddress(address).domain }.getOrDefault("") == ENCRYPTING_DOMAIN

/**
 * Where a message stands as the composer shows it: [SendEncryption.Plain] while encryption isn't
 * [available] to the account (for now only admins see it; [Encryption.available]) or [status] is
 * still loading, else [sendEncryption].
 */
fun composerEncryption(
    available: Boolean?,
    status: EncryptionStatus,
    from: String,
    recipients: List<Person>,
    keys: Map<String, String?>,
    accountHasKey: Boolean,
): SendEncryption =
    if (available != true || status == EncryptionStatus.LOADING) {
        SendEncryption.Plain
    } else {
        sendEncryption(from, recipients, keys, accountHasKey, status == EncryptionStatus.UNLOCKED)
    }

/** The mark on the send button and on recipients with a key. */
enum class EncryptionMark {
    /** the message goes encrypted (a locked phone asks to unlock first) */
    LOCK,

    /** it goes as is though someone has a key */
    WARNING,
}

/**
 * Where a message from [from] to [recipients] stands: [keys] maps lower-cased addresses to a key,
 * or null when a lookup found none (absent while it is pending); [accountHasKey] whether the
 * account has set up encryption, [unlocked] whether this phone holds its key.
 */
fun sendEncryption(
    from: String,
    recipients: List<Person>,
    keys: Map<String, String?>,
    accountHasKey: Boolean,
    unlocked: Boolean,
): SendEncryption {
    val decision = encryptionDecision(from, recipients.map { it.email }, keys, accountHasKey)
    val found = recipients.distinctBy { addressKey(it.email) }
        .filter { addressKey(it.email) in keys && keys[addressKey(it.email)].isNullOrEmpty() }
    return when {
        decision.reason == EncryptionReason.NOT_ENCRYPTING_SENDER || decision.reason == EncryptionReason.NO_RECIPIENTS ->
            SendEncryption.Plain
        found.isNotEmpty() -> SendEncryption.Missing(found, warn = decision.warn, quiet = !accountHasKey)
        decision.missing.isNotEmpty() -> SendEncryption.Pending
        decision.reason == EncryptionReason.NO_OWN_KEY -> SendEncryption.NoOwnKey
        unlocked -> SendEncryption.Encrypted
        else -> SendEncryption.Locked
    }
}

/**
 * The mark for [state]: a lock when the message goes encrypted (a locked phone asks to unlock
 * first), a warning when it goes as is though someone has a key, else none. [sendPlain]: the user
 * chose to send without encryption.
 */
fun encryptionMark(state: SendEncryption, sendPlain: Boolean): EncryptionMark? = when (state) {
    SendEncryption.Encrypted -> EncryptionMark.LOCK
    SendEncryption.Locked -> if (sendPlain) EncryptionMark.WARNING else EncryptionMark.LOCK
    is SendEncryption.Missing -> if (state.warn) EncryptionMark.WARNING else null
    SendEncryption.NoOwnKey -> EncryptionMark.WARNING
    else -> null
}

/** Why a message with a warning mark goes as is. */
fun plainReason(state: SendEncryption, sendPlain: Boolean): PlainReason? = when {
    state == SendEncryption.Locked && sendPlain -> PlainReason.CHOSEN
    state is SendEncryption.Missing && state.warn -> PlainReason.MISSING_KEYS
    state == SendEncryption.NoOwnKey -> PlainReason.NO_OWN_KEY
    else -> null
}

/** The short reason a message in the composer goes as is. */
fun plainReasonText(reason: PlainReason): String = when (reason) {
    PlainReason.NO_OWN_KEY -> "Not encrypted — encryption isn't set up"
    PlainReason.MISSING_KEYS -> "Not encrypted — not everyone has a key"
    PlainReason.CHOSEN -> "Not encrypted — you chose to send without encryption"
}

/** The short reason a sent message went as is, for its note in the thread. */
fun sentPlainText(reason: PlainReason): String = when (reason) {
    PlainReason.NO_OWN_KEY -> "Sent unencrypted — encryption wasn't set up"
    PlainReason.MISSING_KEYS -> "Sent unencrypted — not everyone had a key"
    PlainReason.CHOSEN -> "Sent unencrypted — you chose to"
}

private fun firstName(person: Person): String =
    person.name.trim().split(Regex("\\s+")).firstOrNull()?.takeIf { it.isNotEmpty() } ?: person.email

/** The line under the recipients, only on a phone that hasn't unlocked the account's key; else null. */
fun encryptionNote(state: SendEncryption, sendPlain: Boolean): String? = when {
    state != SendEncryption.Locked -> null
    sendPlain -> plainReasonText(PlainReason.CHOSEN)
    else -> "Encrypted once you unlock this phone; Send asks"
}

/** Why a message with a warning mark goes as is, naming who has no key; null without one. */
fun warningText(state: SendEncryption, sendPlain: Boolean): String? {
    if (encryptionMark(state, sendPlain) != EncryptionMark.WARNING) return null
    return if (state is SendEncryption.Missing) {
        val names = state.missing.map(::firstName)
        when (names.size) {
            1 -> "Not encrypted — ${names[0]} has no key"
            2 -> "Not encrypted — ${names[0]} and ${names[1]} have no key"
            else -> "Not encrypted — ${names.size} people have no key"
        }
    } else {
        plainReasonText(plainReason(state, sendPlain) ?: PlainReason.CHOSEN)
    }
}

/** The mark on one recipient's chip. */
enum class ChipMark {
    /** they have a key and get it encrypted */
    LOCK,

    /** they have a key but get it as is */
    WARNING,

    /** they have no key, which is why the message goes as is */
    NO_KEY,
}

/**
 * The chip mark for a recipient whose lookup gave [key] ([lookedUp] once it is in): a key carries
 * the message's [mark]; no key shows only when the message has a warning mark.
 */
fun chipMark(mark: EncryptionMark?, key: String?, lookedUp: Boolean): ChipMark? = when {
    mark == null -> null
    !key.isNullOrEmpty() -> if (mark == EncryptionMark.LOCK) ChipMark.LOCK else ChipMark.WARNING
    lookedUp && mark == EncryptionMark.WARNING -> ChipMark.NO_KEY
    else -> null
}
