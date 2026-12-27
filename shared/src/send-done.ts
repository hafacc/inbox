/**
 * "Send & done": a reply, or a forward within a thread, can send and mark its thread done (archive
 * it, as Done does) in one step. Send does what the "Send marks the thread done" setting says, and
 * the menu beside it offers the other; scheduling marks the thread done when the menu's "Mark the
 * thread done" is ticked, which starts as the setting. A new message only ever sends. Both apps
 * follow these rules; fixtures in `shared/testdata/send-done-fixtures.json`, which Android's
 * `:core` `SendDone.kt` also runs.
 */

/** plain Send's label. */
export const SEND_LABEL = "Send";

/** the label of sending and marking the thread done. */
export const SEND_DONE_LABEL = "Send & done";

/** the label of the schedule menu's choice to mark the thread done when the message is scheduled. */
export const SCHEDULE_DONE_LABEL = "Mark the thread done";

/** one way to send: its label and whether it marks the thread done. */
export type SendChoice = {
  /** what its button or menu row says */
  label: string;
  /** whether it marks the thread done as it sends */
  done: boolean;
};

/** what a composer offers: Send's own action, the menu's other one, and how scheduling starts. */
export type SendChoices = {
  /** what Send (and ⌘/Ctrl+Enter) does */
  primary: SendChoice;
  /** the other way, in the menu beside Send (⌘/Ctrl+Shift+Enter); null for a new message */
  other: SendChoice | null;
  /** whether a scheduled send marks the thread done until changed; null when it can't (a new message) */
  scheduleDone: boolean | null;
};

/**
 * what a composer's Send and its menu do: `inThread` for a reply or a forward within a thread,
 * `sendMarksDone` the setting.
 */
export function sendChoices(
  inThread: boolean,
  sendMarksDone: boolean,
): SendChoices {
  const send: SendChoice = { label: SEND_LABEL, done: false };
  if (inThread) {
    const sendDone: SendChoice = { label: SEND_DONE_LABEL, done: true };
    return sendMarksDone
      ? { primary: sendDone, other: send, scheduleDone: true }
      : { primary: send, other: sendDone, scheduleDone: false };
  } else {
    return { primary: send, other: null, scheduleDone: null };
  }
}
