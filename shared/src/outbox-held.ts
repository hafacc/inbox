// A send made on the device gets its outbox doc only once Gmail has saved its draft, so offline it
// has none yet. Until then the Outbox lists it as held on the device, "Waiting for a connection",
// and counts it; whether the Outbox is listed in the menu treats it as a `waiting` doc due when
// it was meant to go (send-suggest.ts outboxShownAt). Once its doc is written the device keeps
// the draft, naming the doc, until it sees the doc sent; a doc deleted first (by another device)
// leaves the draft for `goneSendDrafts` to drop. Web uses it directly; Android ports it to :core
// (OutboxHeld.kt) and Apple to InboxCore (OutboxHeld.swift). All run
// shared/testdata/outbox-held-fixtures.json.

import { baseOutboxId } from "./outbox-copies";

/** A send queued on the device, as this rule sees it. */
export type QueuedSend = {
  /** the draft's id on this device */
  localId: string;
  /** the outbox doc it writes or rewrites, once it has an id */
  outboxId: string | null;
  /** whether this device has written its outbox doc already */
  docWritten: boolean;
};

/** What a held send's row says in place of its time or status. */
export const HELD_SEND_STATUS = "Waiting for a connection";

/**
 * The local ids of queued sends the Outbox lists as held on the device: those with no outbox doc
 * yet, neither written by this device nor among the docs (`docIds`) it has heard of.
 */
export function heldSendIds(
  sends: Iterable<QueuedSend>,
  docIds: Iterable<string>,
): string[] {
  const known = new Set(docIds);
  const held: string[] = [];
  for (const send of sends) {
    if (send.docWritten) continue;
    if (send.outboxId !== null && known.has(send.outboxId)) continue;
    held.push(send.localId);
  }
  return held;
}

/** A draft kept on the device, as `goneSendDrafts` sees it. */
export type KeptSendDraft = {
  /** the draft's id on this device */
  localId: string;
  /** the outbox doc its send was written as, once written */
  outboxId: string | null;
  /** whether a send is waiting to write (or rewrite) its doc */
  sendWaiting: boolean;
  /** whether it changed since Gmail last got it */
  dirty: boolean;
  /** whether it was discarded, Gmail's copy still to be deleted */
  deleted: boolean;
};

/**
 * The local ids of kept drafts whose send is over though this device never saw it sent: each
 * names an outbox doc of which no doc, nor a Bcc copy's, is left among `docIds` (deleted by
 * another device once sent, or canceled there), has no send waiting and owes Gmail nothing, so
 * Gmail holds all there is of it. A doc this device wrote and hasn't heard back from yet
 * (`unheard`) doesn't count as gone. Asked only once the outbox has loaded from the server.
 */
export function goneSendDrafts(
  drafts: Iterable<KeptSendDraft>,
  docIds: Iterable<string>,
  unheard: Iterable<string>,
): string[] {
  const sends = new Set([...docIds].map(baseOutboxId));
  const waiting = new Set(unheard);
  const gone: string[] = [];
  for (const draft of drafts) {
    if (
      draft.outboxId === null ||
      draft.sendWaiting ||
      draft.dirty ||
      draft.deleted
    )
      continue;
    if (sends.has(draft.outboxId) || waiting.has(draft.outboxId)) continue;
    gone.push(draft.localId);
  }
  return gone;
}
