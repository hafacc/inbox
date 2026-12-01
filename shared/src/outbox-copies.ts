// The outbox docs of one send: an encrypted send with Bcc recipients writes its first message's doc
// `{id}` and one doc per Bcc copy, `{id}-bcc-{n}`. Web, Android (:core send/OutboxCopies.kt) and
// InboxCore (Compose/OutboxCopies.swift) all run shared/testdata/outbox-copy-fixtures.json.

import { addressKey, formatAddressList, type Mailbox } from "./compose/address";
import { CRLF, foldHeader } from "./compose/encoding";

// A copy's id: the send's id, `-bcc-`, and its number.
const COPY_ID = /^(.+)-bcc-([1-9]\d*)$/;

/** The outbox doc id of a split send's copy number `copy` (from 1). */
export function copyOutboxId(baseId: string, copy: number): string {
  return `${baseId}-bcc-${copy}`;
}

/** A Bcc copy's number, or null for a send's first doc. */
export function copyNumber(id: string): number | null {
  const match = COPY_ID.exec(id);
  return match === null ? null : Number(match[2]);
}

/** Whether an outbox doc id is a Bcc copy's. */
export function isCopyId(id: string): boolean {
  return COPY_ID.test(id);
}

/** The id of the send a doc belongs to: its own, or the first message's for a copy. */
export function baseOutboxId(id: string): string {
  return COPY_ID.exec(id)?.[1] ?? id;
}

/** The docs of one send, in the order given: the first message's and its copies'. */
export function sendGroup<Doc extends { id: string }>(
  docs: Iterable<Doc>,
  baseId: string,
): Doc[] {
  return [...docs].filter((entry) => baseOutboxId(entry.id) === baseId);
}

/** `count` copy numbers not used by any doc of the send yet, ascending. */
export function nextCopyNumbers(
  ids: Iterable<string>,
  baseId: string,
  count: number,
): number[] {
  let highest = 0;
  for (const id of ids) {
    const copy = baseOutboxId(id) === baseId ? copyNumber(id) : null;
    if (copy !== null && copy > highest) highest = copy;
  }
  return Array.from({ length: count }, (_, index) => highest + index + 1);
}

/**
 * The Bcc list a split send's draft gets back when the send is canceled: the draft's own Bcc
 * (`draftBcc`; an only-Bcc send's first message names its recipient), then each copy's recipients
 * (its draft's outer `Bcc`) in copy order, each address once.
 */
export function restoredBcc(
  draftBcc: readonly Mailbox[],
  copies: readonly { id: string; bcc: readonly Mailbox[] }[],
): Mailbox[] {
  const ordered = [...copies].sort(
    (first, second) =>
      (copyNumber(first.id) ?? 0) - (copyNumber(second.id) ?? 0),
  );
  const seen = new Set<string>();
  const result: Mailbox[] = [];
  for (const mailbox of [...draftBcc, ...ordered.flatMap((copy) => copy.bcc)]) {
    const key = addressKey(mailbox.email);
    if (seen.has(key)) continue;
    seen.add(key);
    result.push(mailbox);
  }
  return result;
}

// Where a message's header block ends: its first empty line.
const HEADER_END = /\r?\n\r?\n/;
// Fields after which a new Bcc field goes.
const ADDRESS_FIELDS = new Set(["from", "to", "cc"]);

/**
 * `message` (MIME text) with its top-level `Bcc` field set to `bcc`, or removed when `bcc` is
 * empty; the rest is kept byte for byte, so an encrypted draft gets its Bcc list back without
 * being decrypted. The new field takes the old one's place, else follows the last From, To or Cc,
 * else ends the header block, with the message's first line ending (CRLF when it has none).
 */
export function withBccHeader(
  message: string,
  bcc: readonly Mailbox[],
): string {
  const end =
    HEADER_END.exec(message)?.index ??
    /\r?\n$/.exec(message)?.index ??
    message.length;
  const head = message.slice(0, end);
  const rest = message.slice(end);
  const newline = /\r?\n/.exec(message)?.[0] ?? CRLF;
  const fields: string[][] = [];
  for (const line of head === "" ? [] : head.split(/\r?\n/)) {
    const last = fields.at(-1);
    if (/^[ \t]/.test(line) && last !== undefined) last.push(line);
    else fields.push([line]);
  }
  const nameOf = (field: string[]): string =>
    (field[0] ?? "").split(":", 1)[0]?.trim().toLowerCase() ?? "";
  const old = fields.findIndex((field) => nameOf(field) === "bcc");
  const after = fields.findLastIndex((field) =>
    ADDRESS_FIELDS.has(nameOf(field)),
  );
  const at = old !== -1 ? old : after === -1 ? fields.length : after + 1;
  const kept = fields.flatMap((field, index) =>
    nameOf(field) === "bcc" ? [] : [{ field, index }],
  );
  const lines: string[] = [];
  let placed = bcc.length === 0;
  const place = () => {
    if (placed) return;
    lines.push(...foldHeader("Bcc", formatAddressList(bcc)).split(CRLF));
    placed = true;
  };
  for (const { field, index } of kept) {
    if (index >= at) place();
    lines.push(...field);
  }
  place();
  return lines.join(newline) + rest;
}
