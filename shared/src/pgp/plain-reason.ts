// Why mail from @hafa.cc went as is, kept on the message itself; no OpenPGP dependency, so the
// apps' main code can read it without loading openpgp.js.

/**
 * The header a message from @hafa.cc carries when it went as is though a recipient had a key, so
 * its thread can say so later; its value is a `PlainReason`.
 */
export const PLAIN_REASON_HEADER = "X-Inbox-Unencrypted";

/**
 * Why such a message went as is: the account had no key (`no-own-key`), someone had no key
 * (`missing-keys`), or the sender chose to send without encryption (`chosen`).
 */
export type PlainReason = "no-own-key" | "missing-keys" | "chosen";

const PLAIN_REASONS: readonly PlainReason[] = [
  "no-own-key",
  "missing-keys",
  "chosen",
];

/** The reason in a `PLAIN_REASON_HEADER` value (trimmed, any case), or null when it names none. */
export function plainReasonOf(value: string): PlainReason | null {
  const reason = value.trim().toLowerCase();
  return PLAIN_REASONS.find((known) => known === reason) ?? null;
}
