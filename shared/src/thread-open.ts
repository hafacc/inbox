/** A message of an opened thread as the opening rule sees it. */
export type OpeningMessage = {
  /** message id */
  id: string;
  /** whether it is unread */
  unread: boolean;
};

/** How a thread first shows when it opens. */
export type ThreadOpenState = {
  /** ids of the messages that start expanded, in thread order */
  expanded: string[];
  /** id of the message the view scrolls to, or null for an empty thread */
  scrollTo: string | null;
};

/**
 * How a thread opens: which messages start expanded and where the view scrolls.
 *
 * Every unread message and the last message start expanded. The view scrolls to the first unread
 * message, or to the last message when none is unread. `messages` are oldest first.
 */
export function threadOpenState(
  messages: readonly OpeningMessage[],
): ThreadOpenState {
  const last = messages.at(-1);
  const expanded = messages
    .filter((message) => message.unread || message === last)
    .map((message) => message.id);
  const firstUnread = messages.find((message) => message.unread);
  return { expanded, scrollTo: (firstUnread ?? last)?.id ?? null };
}

/** The fewest read messages in a row that fold into one "N older messages" row. */
export const OLDER_RUN_MIN = 3;

/** How many of a thread's last messages always show as their own rows. */
export const OLDER_KEPT_LAST = 3;

/**
 * The runs of messages that fold into one "N older messages" row when a thread opens, oldest first.
 *
 * The first message, the last {@link OLDER_KEPT_LAST}, every unread one, and every one
 * {@link threadOpenState} expands or scrolls to keep their own rows. The rest form runs between them, and a
 * run folds only when it holds at least {@link OLDER_RUN_MIN} messages, so a thread needs 7 messages before
 * any fold. `messages` are oldest first, as the thread opens; the folds hold while it stays open.
 */
export function olderRuns(messages: readonly OpeningMessage[]): string[][] {
  const opening = threadOpenState(messages);
  const kept = new Set<string | null>([...opening.expanded, opening.scrollTo]);
  const runs: string[][] = [];
  let run: string[] = [];
  const close = () => {
    if (run.length >= OLDER_RUN_MIN) runs.push(run);
    run = [];
  };
  messages.forEach((message, index) => {
    const keep =
      index === 0 ||
      index >= messages.length - OLDER_KEPT_LAST ||
      message.unread ||
      kept.has(message.id);
    if (keep) close();
    else run.push(message.id);
  });
  close();
  return runs;
}

/** A row of an open thread's card: one of its items, or a run of messages folded into one row. */
export type ThreadRow<T> =
  | { kind: "item"; item: T }
  | { kind: "older"; ids: string[] };

/**
 * An open thread's items with each of `runs` (from {@link olderRuns}) folded into one row where its first
 * message was.
 *
 * `messageId` gives an item's message id, or null for a draft or scheduled line, which always shows. A run
 * folds only while at least {@link OLDER_RUN_MIN} of its messages are still among the items; else they show
 * as their own rows.
 */
export function foldOlder<T>(
  items: readonly T[],
  messageId: (item: T) => string | null,
  runs: readonly (readonly string[])[],
): ThreadRow<T>[] {
  const present = new Set(
    items.map(messageId).filter((id): id is string => id !== null),
  );
  const runOf = new Map<string, string[]>();
  for (const run of runs) {
    const ids = run.filter((id) => present.has(id));
    if (ids.length >= OLDER_RUN_MIN) for (const id of ids) runOf.set(id, ids);
  }
  return items.flatMap((item): ThreadRow<T>[] => {
    const id = messageId(item);
    const ids = id === null ? undefined : runOf.get(id);
    if (ids === undefined) return [{ kind: "item", item }];
    else return ids[0] === id ? [{ kind: "older", ids }] : [];
  });
}
