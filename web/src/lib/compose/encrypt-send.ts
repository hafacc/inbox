// Encrypting outgoing mail (docs/pgp-contract.md "Sending", docs/compose-contract.md "Encrypted
// sends with Bcc"): whether a message goes encrypted, the messages it becomes, and the outbox ids
// of a send split for Bcc.

import {
  addressKey,
  buildMime,
  type ComposeInput,
  type Mailbox,
  randomBoundary,
} from "@inbox/shared/compose";
import { parseAddressList } from "@inbox/shared/mime";
import type { PlainReason } from "@inbox/shared/pgp/plain-reason";
import { ADDRESS_DOMAIN } from "../address/address-model";
import type { PgpModule } from "../pgp/load";

/** How a message in the composer will go. */
export type SendEncryption =
  /** encrypted: from @hafa.cc, every recipient has a key, and this device holds ours */
  | { kind: "encrypted" }
  /** some recipients have no key; `warn` when others have one */
  | { kind: "missing"; missing: Mailbox[]; warn: boolean }
  /** everyone has a key, but this device hasn't unlocked the account's */
  | { kind: "locked" }
  /** still looking up keys */
  | { kind: "pending" }
  /** everyone has a key, but the account has none of its own yet */
  | { kind: "no-own-key" }
  /** not from @hafa.cc, or no recipients yet */
  | { kind: "plain" };

/** Whether an address is on the domain whose mail is encrypted. */
export function isEncryptingAddress(address: string): boolean {
  return addressKey(address).endsWith(`@${ADDRESS_DOMAIN}`);
}

/**
 * How the composer's message will go. `keys` maps lower-cased addresses to a key, null for none,
 * and leaves out those still being looked up. Agrees with `encryptionDecision`.
 */
export function sendEncryption(
  from: string,
  recipients: readonly Mailbox[],
  keys: ReadonlyMap<string, string | null>,
  accountHasKey: boolean,
  unlocked: boolean,
): SendEncryption {
  if (!isEncryptingAddress(from) || recipients.length === 0) {
    return { kind: "plain" };
  }
  const seen = new Set<string>();
  const missing: Mailbox[] = [];
  let keyed = 0;
  let pending = false;
  for (const mailbox of recipients) {
    const key = addressKey(mailbox.email);
    if (seen.has(key)) continue;
    seen.add(key);
    const found = keys.get(key);
    if (found === undefined) pending = true;
    else if (found === null) missing.push(mailbox);
    else keyed++;
  }
  if (missing.length > 0) {
    return { kind: "missing", missing, warn: keyed > 0 };
  }
  if (pending) return { kind: "pending" };
  if (!accountHasKey) return { kind: "no-own-key" };
  return unlocked ? { kind: "encrypted" } : { kind: "locked" };
}

/**
 * How the composer's message will go as the composer shows it: always plain while encryption isn't
 * `available` to the account (for now only admins see it; `EncryptionState.available`), else
 * `sendEncryption`.
 */
export function composerEncryption(
  available: boolean | null,
  from: string,
  recipients: readonly Mailbox[],
  keys: ReadonlyMap<string, string | null>,
  accountHasKey: boolean,
  unlocked: boolean,
): SendEncryption {
  return available === true
    ? sendEncryption(from, recipients, keys, accountHasKey, unlocked)
    : { kind: "plain" };
}

/**
 * Whether a message from `from` has to wait before it is built: it could go encrypted, but whether
 * encryption is `available` to the account isn't known yet, and built now it would go plain.
 */
export function waitsForAvailable(
  available: boolean | null,
  from: string,
): boolean {
  return available === null && isEncryptingAddress(from);
}

/**
 * The mark on the send button and on recipients with a key: a lock when the message goes
 * encrypted (a locked device asks to unlock first), a warning when it goes as is though someone
 * has a key, else none. `sendPlain`: the user chose to send without encryption.
 */
export function encryptionMark(
  state: SendEncryption,
  sendPlain = false,
): "lock" | "warning" | null {
  switch (state.kind) {
    case "encrypted":
      return "lock";
    case "locked":
      return sendPlain ? "warning" : "lock";
    case "missing":
      return state.warn ? "warning" : null;
    case "no-own-key":
      return "warning";
    default:
      return null;
  }
}

/** The mark on a recipient's chip: the message's mark when they have a key, `no-key` as a warning's reason. */
export type RecipientMark = "lock" | "warning" | "no-key" | null;

/** Why a message with a warning mark goes as is, for its `X-Inbox-Unencrypted` header and labels. */
export function plainReason(
  state: SendEncryption,
  sendPlain = false,
): PlainReason | null {
  if (state.kind === "locked" && sendPlain) return "chosen";
  if (state.kind === "missing" && state.warn) return "missing-keys";
  if (state.kind === "no-own-key") return "no-own-key";
  return null;
}

/** The short reason a message in the composer goes as is. */
export const PLAIN_REASON_TEXT: Record<PlainReason, string> = {
  "no-own-key": "Not encrypted — encryption isn't set up",
  "missing-keys": "Not encrypted — not everyone has a key",
  chosen: "Not encrypted — you chose to send without encryption",
};

/** Why a send stopped: a recipient's key couldn't be looked up in time (offline, a slow network). */
export const UNKNOWN_KEYS_TEXT =
  "Couldn't check who can get encrypted mail. Try again once you're online.";

/** The short reason a sent message went as is, for its note in the thread. */
export const SENT_PLAIN_TEXT: Record<PlainReason, string> = {
  "no-own-key": "Sent unencrypted — encryption wasn't set up",
  "missing-keys": "Sent unencrypted — not everyone had a key",
  chosen: "Sent unencrypted — you chose to",
};

function firstName(mailbox: Mailbox): string {
  const name = mailbox.name.trim();
  return name === "" ? mailbox.email : (name.split(/\s+/)[0] ?? name);
}

/**
 * The line under the recipients on a device that hasn't unlocked the account's key, or null.
 * `sendPlain`: the user chose to send without encryption though everyone has a key.
 */
export function encryptionNote(
  state: SendEncryption,
  sendPlain = false,
): string | null {
  if (state.kind !== "locked") return null;
  return sendPlain
    ? PLAIN_REASON_TEXT.chosen
    : "Encrypted once you unlock this device; Send asks";
}

/** Why a message with a warning mark goes as is, naming who has no key; null without one. */
export function warningText(
  state: SendEncryption,
  sendPlain = false,
): string | null {
  if (encryptionMark(state, sendPlain) !== "warning") return null;
  if (state.kind !== "missing") {
    return PLAIN_REASON_TEXT[plainReason(state, sendPlain) ?? "chosen"];
  }
  const names = state.missing.map(firstName);
  if (names.length === 1) return `Not encrypted — ${names[0]} has no key`;
  if (names.length === 2) {
    return `Not encrypted — ${names[0]} and ${names[1]} have no key`;
  }
  return `Not encrypted — ${names.length} people have no key`;
}

/** What encrypting needs: every recipient's key, the account's public key, and its private key. */
export type EncryptKeys = {
  /** armored keys by lower-cased address */
  recipients: ReadonlyMap<string, string>;
  /** the account's public key */
  own: string;
  /** the unlocked private key, for signing */
  signing: string;
};

/**
 * The messages to save for a composer's content, each whole as text. Without `keys` it is the one
 * message as built. With them, a draft is one message encrypted to everyone with Bcc outside;
 * a send (`split`) is `planEncryptedSends`'s messages, the main one first.
 */
export async function outgoingMessages(
  input: ComposeInput,
  keys: EncryptKeys | null,
  split: boolean,
  pgp: Pick<PgpModule, "encryptMime" | "planEncryptedSends">,
): Promise<string[]> {
  if (keys === null) return [buildMime(input)];
  const keyOf = (address: string) => {
    const key = keys.recipients.get(addressKey(address));
    if (key === undefined) throw new Error(`no key for ${address}`);
    return key;
  };
  if (!split || input.bcc.length === 0) {
    const everyone = [...input.to, ...input.cc, ...input.bcc].map((mailbox) =>
      keyOf(mailbox.email),
    );
    return [
      await pgp.encryptMime(buildMime(input), {
        encryptionKeys: [...new Set([...everyone, keys.own])],
        signingKey: keys.signing,
        boundary: randomBoundary(),
      }),
    ];
  }
  const plan = pgp.planEncryptedSends({
    from: input.from.email,
    to: input.to,
    cc: input.cc,
    bcc: input.bcc,
  });
  const messages: string[] = [];
  for (const planned of plan) {
    const mime = buildMime({
      ...input,
      to: planned.to,
      cc: planned.cc,
      bcc: planned.bcc,
      boundary: randomBoundary(),
    });
    messages.push(
      await pgp.encryptMime(mime, {
        encryptionKeys: [
          ...new Set([...planned.encryptTo.map(keyOf), keys.own]),
        ],
        signingKey: keys.signing,
        boundary: randomBoundary(),
        bccCopy: planned.kind === "bcc",
      }),
    );
  }
  return messages;
}

/** The one recipient on the outside of a split send's Bcc copy (lower-cased), or null. */
export function copyRecipient(mime: string): string | null {
  const head = mime.split(/\r?\n\r?\n/, 1)[0] ?? "";
  const match = /^Bcc:[ \t]*(.*(?:\r?\n[ \t].*)*)/im.exec(head);
  if (match === null) return null;
  const [first] = parseAddressList(match[1]?.replace(/\r?\n[ \t]/g, " ") ?? "");
  return first === undefined ? null : addressKey(first.email);
}
