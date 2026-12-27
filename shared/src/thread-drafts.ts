/** A message of a Gmail thread as the draft rule sees it. */
export type GmailThreadMessage = {
  /** Gmail message id */
  id: string;
  /** whether Gmail has it as a draft (the `DRAFT` label) */
  draft: boolean;
};

/** Where a draft this device holds stands. */
export type LocalDraftState =
  /** being written, or kept to finish later */
  | "draft"
  /** thrown away; Gmail's copy may not be deleted yet */
  | "deleted"
  /** sent from this device; Gmail hasn't shown the sent message yet */
  | "sending"
  /** its send scheduled from this device; Gmail may not show its last save yet */
  | "scheduled"
  /** sent from this device and gone; a thread or listing read before may still hold its draft */
  | "sent";

/** A draft of the thread this device holds. */
export type LocalThreadDraft = {
  /** the draft's id on this device */
  localId: string;
  /** Gmail message id of the draft as last saved there; null before it reaches Gmail */
  messageId: string | null;
  /** Gmail message ids of its earlier saves, which a thread read before its last save still holds */
  formerMessageIds?: readonly string[];
  /** where it stands */
  state: LocalDraftState;
  /** when it last changed, epoch milliseconds */
  updatedAt: number;
};

/** One entry of a thread as it shows. */
export type ThreadEntry =
  /** a sent or received message, Gmail's copy */
  | { kind: "message"; id: string }
  /** a draft only Gmail has */
  | { kind: "draft"; id: string }
  /** a draft (or a message being sent) as this device holds it */
  | { kind: "local"; localId: string; sending: boolean }
  /**
   * a send the Outbox holds: its draft's Gmail message id (null before it reaches Gmail) and this
   * device's copy of it, when it holds one
   */
  | { kind: "scheduled"; id: string | null; localId: string | null };

/**
 * The entries a thread shows, in order, from Gmail's messages and this device's drafts.
 *
 * Gmail's messages keep their order (`messages` oldest first). A Gmail draft that a local draft
 * saved (its message id, or one of its earlier saves') shows the local one in its place, or nothing
 * when it was deleted or sent. A sent message Gmail has is shown as Gmail's, whatever the device
 * holds for it. Local drafts Gmail doesn't have yet (not deleted or sent) go at the end, oldest
 * change first. A draft in the Outbox (its Gmail message id in `outbox`, see `outboxDrafts`) is a
 * scheduled entry instead, Gmail's copy or the device's, unless the device holds it as sending,
 * threw it away or sent it; so is a draft the device holds as scheduled, before Gmail has it or
 * shows its last save. Scheduled entries come last, each once, in the order their drafts would
 * have shown.
 */
export function threadEntries(
  messages: readonly GmailThreadMessage[],
  local: readonly LocalThreadDraft[],
  outbox: ReadonlySet<string> = new Set(),
): ThreadEntry[] {
  const byMessage = new Map<string, LocalThreadDraft>();
  for (const draft of local) {
    for (const id of draft.formerMessageIds ?? []) byMessage.set(id, draft);
  }
  for (const draft of local) {
    if (draft.messageId !== null) byMessage.set(draft.messageId, draft);
  }
  const placed = new Set<string>();
  const entries: ThreadEntry[] = [];
  const scheduled: ThreadEntry[] = [];
  const seen = new Set<string>();
  const schedule = (id: string | null, held: LocalThreadDraft | null) => {
    const key = held === null ? `message:${id}` : `local:${held.localId}`;
    if (seen.has(key)) return;
    seen.add(key);
    scheduled.push({
      kind: "scheduled",
      id: held?.messageId ?? id,
      localId: held?.localId ?? null,
    });
  };
  for (const message of messages) {
    const held = byMessage.get(message.id);
    if (held !== undefined) placed.add(held.localId);
    if (!message.draft) {
      entries.push({ kind: "message", id: message.id });
    } else if (held === undefined) {
      if (outbox.has(message.id)) schedule(message.id, null);
      else entries.push({ kind: "draft", id: message.id });
    } else if (shows(held, outbox)) {
      entries.push(localEntry(held));
    } else if (held.state !== "deleted" && held.state !== "sent") {
      schedule(message.id, held);
    }
  }
  const unplaced = local
    .filter((draft) => !placed.has(draft.localId))
    .sort(
      (left, right) =>
        left.updatedAt - right.updatedAt ||
        (left.localId < right.localId
          ? -1
          : left.localId > right.localId
            ? 1
            : 0),
    );
  for (const draft of unplaced) {
    if (shows(draft, outbox)) {
      entries.push(localEntry(draft));
    } else if (
      draft.state === "scheduled" ||
      (draft.state === "draft" && draft.messageId !== null)
    ) {
      schedule(draft.messageId, draft);
    }
  }
  return [...entries, ...scheduled];
}

/**
 * Whether a thread's row says it has a draft: what its open thread shows (`threadEntries`) holds a
 * draft, Gmail's or this device's, and not one being sent.
 */
export function hasDraft(
  messages: readonly GmailThreadMessage[],
  local: readonly LocalThreadDraft[],
  outbox: ReadonlySet<string> = new Set(),
): boolean {
  return threadEntries(messages, local, outbox).some(
    (entry) =>
      entry.kind === "draft" || (entry.kind === "local" && !entry.sending),
  );
}

/**
 * whether a thread Gmail's listing puts in Drafts shows there: it holds a draft its open thread
 * would show as one (`hasDraft`), so not one whose every draft is being sent, sent, scheduled or
 * thrown away here, or held by the Outbox. A thread whose messages hold no draft at all (read
 * before the draft Gmail listed it for) shows, as nothing says otherwise.
 */
export function draftsListShows(
  messages: readonly GmailThreadMessage[],
  local: readonly LocalThreadDraft[],
  outbox: ReadonlySet<string> = new Set(),
): boolean {
  return (
    !messages.some((message) => message.draft) ||
    hasDraft(messages, local, outbox)
  );
}

/** What a thread's row says of its mail not sent yet: Not sent, Draft, Scheduled, or nothing. */
export type RowDraftMark = "notSent" | "draft" | "scheduled" | null;

/**
 * What a thread's row says of its mail not sent yet. Not sent when a send of it failed (`failed`:
 * a failed outbox doc names its thread, see `OutboxDrafts.failedThreadIds`), else Draft when it
 * has a draft (`hasDraft`), else
 * Scheduled when it has a send the Outbox holds: `scheduled` (an outbox doc, Gmail's listing or a
 * send queued here names its thread, see `OutboxDrafts.sendThreadIds`), or its entries
 * (`threadEntries`) hold a scheduled one. A thread this device is sending a message of says neither, so
 * a send with undo isn't Scheduled while its undo lasts.
 */
export function rowDraftMark(
  messages: readonly GmailThreadMessage[],
  local: readonly LocalThreadDraft[],
  outbox: ReadonlySet<string> = new Set(),
  scheduled = false,
  failed = false,
): RowDraftMark {
  if (failed) return "notSent";
  if (hasDraft(messages, local, outbox)) return "draft";
  if (local.some((draft) => draft.state === "sending")) return null;
  const held =
    scheduled ||
    threadEntries(messages, local, outbox).some(
      (entry) => entry.kind === "scheduled",
    );
  return held ? "scheduled" : null;
}

function shows(draft: LocalThreadDraft, outbox: ReadonlySet<string>): boolean {
  if (
    draft.state === "deleted" ||
    draft.state === "scheduled" ||
    draft.state === "sent"
  ) {
    return false;
  } else {
    return (
      draft.state === "sending" ||
      draft.messageId === null ||
      !outbox.has(draft.messageId)
    );
  }
}

function localEntry(draft: LocalThreadDraft): ThreadEntry {
  return {
    kind: "local",
    localId: draft.localId,
    sending: draft.state === "sending",
  };
}

const SNIPPET_LENGTH = 200;

/** A draft's first words for its line in the thread: its markdown body as plain text. */
export function draftSnippet(markdown: string): string {
  return markdown
    .replace(/!\[[^\]]*\]\([^)]*\)/g, " ")
    .replace(/\[([^\]]*)\]\([^)]*\)/g, "$1")
    .replace(/[*_~`#>\\]/g, "")
    .replace(/\s+/g, " ")
    .trim()
    .slice(0, SNIPPET_LENGTH);
}

/**
 * The thread whose draft opens in place of a thread a tap on its row, or Enter on it, just opened:
 * in Drafts a row opens its draft in the composer, a reply's too, and the thread stays closed. Null
 * outside Drafts, for any other step (a thread opened from outside the list opens as usual), or
 * when the step opened nothing new.
 */
export function draftsOpening(
  inDrafts: boolean,
  event: { type: string },
  openBefore: string | null,
  openAfter: string | null,
): string | null {
  const fromRow = event.type === "tap" || event.type === "enter";
  return inDrafts && fromRow && openAfter !== null && openAfter !== openBefore
    ? openAfter
    : null;
}

/** What the device knows of its drafts, for `heldDraftStates`. */
export type HeldDraftsInput = {
  /** drafts the device keeps a record of, with whether the record is a delete waiting for Gmail */
  kept: readonly { localId: string; deleted: boolean }[];
  /** drafts thrown away here: in their undo window, or their delete in Gmail not done */
  thrown: readonly string[];
  /** drafts being sent from here, until Gmail shows the sent message */
  sending: readonly string[];
  /** drafts whose send was scheduled here, until their thread shows Gmail's copy (absent: none) */
  scheduled?: readonly string[];
  /** drafts sent from here whose send went, for the rest of the session (absent: none) */
  sent?: readonly string[];
};

/** A draft the device holds, as `heldDraftStates` gives it. */
export type HeldDraftState = {
  /** the draft's id on this device */
  localId: string;
  /** where it stands */
  state: LocalDraftState;
  /** whether the device keeps a record of it (else only this session's memory knows it) */
  kept: boolean;
};

/**
 * The drafts this device holds and where each stands. Every kept record is one: deleted when it
 * is a delete or was thrown away here, else sending when it is being sent, else sent when its send
 * went, else scheduled when its send was scheduled here, else a draft. A draft with no record is
 * held only while thrown away (deleted), sending, sent or scheduled, so it is never a draft: only a
 * draft whose record the device still keeps can be listed and opened. Kept records come first in
 * their order, then the rest, thrown away before sending before sent before scheduled, each once.
 */
export function heldDraftStates(input: HeldDraftsInput): HeldDraftState[] {
  const thrown = new Set(input.thrown);
  const sending = new Set(input.sending);
  const scheduled = new Set(input.scheduled ?? []);
  const sent = new Set(input.sent ?? []);
  const seen = new Set<string>();
  const held: HeldDraftState[] = [];
  for (const record of input.kept) {
    if (seen.has(record.localId)) continue;
    seen.add(record.localId);
    const state: LocalDraftState =
      record.deleted || thrown.has(record.localId)
        ? "deleted"
        : sending.has(record.localId)
          ? "sending"
          : sent.has(record.localId)
            ? "sent"
            : scheduled.has(record.localId)
              ? "scheduled"
              : "draft";
    held.push({ localId: record.localId, state, kept: true });
  }
  for (const localId of [
    ...input.thrown,
    ...input.sending,
    ...sent,
    ...scheduled,
  ]) {
    if (seen.has(localId)) continue;
    seen.add(localId);
    const state: LocalDraftState = thrown.has(localId)
      ? "deleted"
      : sending.has(localId)
        ? "sending"
        : sent.has(localId)
          ? "sent"
          : "scheduled";
    held.push({ localId, state, kept: false });
  }
  return held;
}
