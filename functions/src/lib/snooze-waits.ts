import {
  type DocumentReference,
  FieldPath,
  FieldValue,
} from "firebase-admin/firestore";

/**
 * One phone's entry in `users/{uid}/meta/snoozeWaits`, keyed by its push token: the snooze it waits
 * on (both fields missing when none) and when it worked that out.
 */
export interface SnoozeWait {
  /** the snoozed item it waits on: a Gmail thread id, or a todo's {@link todoItemId} */
  itemId?: string;
  /** when that snooze ends, a local wall time (`YYYY-MM-DDTHH:mm:ss`) */
  snoozeUntil?: string;
  /** the latest snooze end the phone set an alarm for ahead of time (iOS books several), a local wall time; missing when it sets one alarm only */
  scheduledThrough?: string;
  /** when the phone wrote this, in epoch milliseconds (server time); it reads the snoozes again after, so the entry accounts for every snooze written before it */
  updatedAt: number;
}

/** Whether a stored entry looks like a {@link SnoozeWait}, before reading it as one. */
function isWait(value: unknown): value is {
  updatedAt: { toMillis(): number };
  itemId?: unknown;
  snoozeUntil?: unknown;
  scheduledThrough?: unknown;
} {
  const updatedAt = (value as { updatedAt?: { toMillis?: unknown } } | null)
    ?.updatedAt;
  return typeof updatedAt?.toMillis === "function";
}

/** Read the `waits` map of a stored `snoozeWaits` doc; entries of another shape are left out. */
export function readWaits(
  data: { waits?: unknown } | undefined,
): Map<string, SnoozeWait> {
  const waits = new Map<string, SnoozeWait>();
  for (const [token, value] of Object.entries(data?.waits ?? {})) {
    if (!isWait(value)) continue;
    const { itemId, snoozeUntil, scheduledThrough } = value;
    waits.set(token, {
      ...(typeof itemId === "string" && typeof snoozeUntil === "string"
        ? { itemId, snoozeUntil }
        : {}),
      ...(typeof scheduledThrough === "string" ? { scheduledThrough } : {}),
      updatedAt: value.updatedAt.toMillis(),
    });
  }
  return waits;
}

/** how far the furthest-behind time zone (UTC−12) trails UTC. */
const LATEST_ZONE_LAG_MS = 12 * 60 * 60 * 1000;

/**
 * the phones (push tokens) to ping after `itemId`'s snooze went from `before` to `snoozeUntil` (null:
 * none) in a write at `writtenAt`: one waiting on that item whose time no longer matches; one that,
 * when it last worked out its wait, hadn't seen this write and waits on something later or on
 * nothing; and one with alarms set through `scheduledThrough` when the old or new time is at or
 * before it, as an alarm it set may have to move or go (whenever the write was, since it may have
 * set them from an earlier read), or when it hadn't seen this write and the new time is any other,
 * as it has no alarm for it. A time already past in every time zone at `writtenAt` books nothing,
 * as its alarm has gone off. Local wall times compare as strings; the phone's zone isn't known.
 */
export function phonesToPing(
  waits: ReadonlyMap<string, SnoozeWait>,
  itemId: string,
  before: string | null,
  snoozeUntil: string | null,
  writtenAt: number,
): string[] {
  const tokens: string[] = [];
  const lapsedBefore = new Date(writtenAt - LATEST_ZONE_LAG_MS)
    .toISOString()
    .slice(0, 19);
  for (const [token, wait] of waits) {
    const through = wait.scheduledThrough;
    const booked =
      through !== undefined &&
      [before, snoozeUntil].some(
        (until) => until !== null && until >= lapsedBefore && until <= through,
      );
    const unseen = snoozeUntil !== null && writtenAt > wait.updatedAt;
    const ping =
      booked ||
      (through !== undefined && unseen) ||
      (wait.itemId === itemId
        ? wait.snoozeUntil !== snoozeUntil
        : unseen &&
          (wait.snoozeUntil === undefined || snoozeUntil < wait.snoozeUntil));
    if (ping) tokens.push(token);
  }
  return tokens;
}

/** The tokens of `waits` with no device doc among `deviceTokens`: phones that signed out or were dropped. */
export function orphanWaits(
  waits: ReadonlyMap<string, SnoozeWait>,
  deviceTokens: readonly string[],
): string[] {
  const devices = new Set(deviceTokens);
  return [...waits.keys()].filter((token) => !devices.has(token));
}

/** The snooze item id of a todo: `todo:` and its id, apart from Gmail's thread ids. */
export function todoItemId(todoId: string): string {
  return `todo:${todoId}`;
}

/**
 * A stored todo's snooze as phones wait on it: its `snoozeUntil`, or null when it is deleted,
 * done or not snoozed.
 */
export function todoSnoozeUntil(
  data:
    | { snoozeUntil?: unknown; deleted?: unknown; state?: unknown }
    | undefined,
): string | null {
  if (data === undefined || data.deleted === true || data.state === "DONE") {
    return null;
  } else {
    return typeof data.snoozeUntil === "string" ? data.snoozeUntil : null;
  }
}

/**
 * Drop the entries of `tokens` from a `snoozeWaits` doc (a transaction), leaving a doc the owner
 * deleted meanwhile deleted.
 */
export async function dropWaits(
  waitsRef: DocumentReference,
  tokens: readonly string[],
): Promise<void> {
  const [firstToken, ...otherTokens] = tokens;
  if (firstToken === undefined) return;
  await waitsRef.firestore.runTransaction(async (transaction) => {
    if (!(await transaction.get(waitsRef)).exists) return;
    transaction.update(
      waitsRef,
      new FieldPath("waits", firstToken),
      FieldValue.delete(),
      ...otherTokens.flatMap((token) => [
        new FieldPath("waits", token),
        FieldValue.delete(),
      ]),
    );
  });
}
