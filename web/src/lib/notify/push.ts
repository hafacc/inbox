import { offersReplyAll, type ReplyParticipants } from "@inbox/shared/compose";
import { parseAddressList } from "@inbox/shared/mime";
import { firebaseConfig } from "../firebase-config";
import type { ThreadDetail } from "../thread-detail";

/** The FCM data a notification carries; see `functions/src/lib/notification.ts`. */
export type PushPayload = {
  kind: "message";
  threadId: string;
  messageId: string;
  sender: string;
  senderAddress: string;
  subject: string;
  snippet: string;
  account: string;
  actionToken: string;
  sentAt: string;
  // The sign-in code the server found in the subject and text, without separators; empty when none.
  signInCode: string;
  // OpenPGP-encrypted: subject and snippet are empty, and the device decrypts the message to fill them.
  encrypted: boolean;
};

/** A notification ready for `showNotification`. */
export type NotificationContent = {
  title: string;
  options: {
    body: string;
    /** the app's icon, shown beside the text */
    icon: string;
    /** the white-on-clear mark the status bar shows */
    badge: string;
    tag: string;
    renotify: boolean;
    timestamp?: number;
    data: PushPayload;
    actions: { action: NotificationAction; title: string }[];
  };
};

/** The answer a notification's Reply starts. */
export type ReplyAnswer = "reply" | "replyAll";

/** The buttons a notification offers. */
export type NotificationAction = "done" | ReplyAnswer;

/** What tapping a notification or one of its buttons does. */
export type ClickPlan =
  | {
      kind: "open";
      threadId: string;
      /** the answer to start in the thread, or null to only open it */
      answer: ReplyAnswer | null;
      /** the notified message, which the answer waits for */
      messageId: string;
    }
  | {
      kind: "call";
      threadId: string;
      body: { data: { token: string; action: "done" } };
    };

const REGION = "us-central1";

/** How long a notification waits to learn whether its Reply is a Reply all. */
export const REPLY_ANSWER_TIMEOUT_MS = 3_000;

/** Key in the cache's `meta` store of the user's own addresses, which the app keeps for the service worker. */
export const OWN_ADDRESSES_KEY = "ownAddresses";

/** Address parameter naming the answer a notification's Reply starts. */
export const ANSWER_PARAM = "answer";
/** Address parameter naming the notified message that answer waits for. */
export const ANSWER_MESSAGE_PARAM = "message";

const PAYLOAD_KEYS = [
  "threadId",
  "messageId",
  "sender",
  "senderAddress",
  "subject",
  "snippet",
  "account",
  "actionToken",
  "sentAt",
  "signInCode",
] as const;

/** Read a push message body: FCM wraps the data under `data`. Null when it isn't ours. */
export function parsePush(body: unknown): PushPayload | null {
  if (typeof body !== "object" || body === null) return null;
  const record = body as Record<string, unknown>;
  const data = (
    typeof record.data === "object" && record.data !== null
      ? record.data
      : record
  ) as Record<string, unknown>;
  if (data.kind !== "message") return null;
  if (typeof data.threadId !== "string" || data.threadId === "") return null;
  const fields: Record<string, string> = {};
  for (const key of PAYLOAD_KEYS) {
    const value = data[key];
    fields[key] = typeof value === "string" ? value : "";
  }
  return {
    ...(fields as Omit<PushPayload, "kind" | "encrypted">),
    kind: data.kind,
    encrypted: data.encrypted === "true" || data.encrypted === true,
  };
}

/**
 * Build the notification for a push, with as many buttons as the platform shows; icons come from
 * `scope`, the app's base URL, and the reply button starts `answer`. A browser can't copy from a
 * notification, so a sign-in code shows in the title, before the sender.
 */
export function notificationContent(
  payload: PushPayload,
  maxActions: number,
  scope: string,
  answer: ReplyAnswer = "reply",
): NotificationContent {
  const sender = payload.sender || payload.senderAddress || "Someone";
  const body =
    payload.encrypted && !payload.subject && !payload.snippet
      ? `Encrypted message from ${sender}`
      : [payload.subject, payload.snippet].filter(Boolean).join("\n");
  const sentAt = Number(payload.sentAt);
  const actions: { action: NotificationAction; title: string }[] = [
    { action: "done", title: "Done" },
    { action: answer, title: answer === "replyAll" ? "Reply all" : "Reply" },
  ];
  return {
    title: payload.signInCode
      ? `Code ${payload.signInCode} · ${sender}`
      : sender,
    options: {
      body,
      icon: new URL("icon-192.png", scope).href,
      badge: new URL("badge-96.png", scope).href,
      tag: `thread:${payload.threadId}`,
      renotify: true,
      ...(Number.isFinite(sentAt) && sentAt > 0 ? { timestamp: sentAt } : {}),
      data: payload,
      actions: actions.slice(0, Math.max(0, maxActions)),
    },
  };
}

/**
 * Decide what a tap does: Done goes to the server, Reply or Reply all opens the thread with that
 * answer started, anything else opens the thread.
 */
export function clickPlan(action: string, payload: PushPayload): ClickPlan {
  const { threadId, messageId, actionToken: token } = payload;
  if (action === "done" && token) {
    return {
      kind: "call",
      threadId,
      body: { data: { token, action: "done" } },
    };
  }
  return { kind: "open", threadId, answer: answerOf(action), messageId };
}

/** The answer an action or address parameter names, or null. */
export function answerOf(value: unknown): ReplyAnswer | null {
  return value === "reply" || value === "replyAll" ? value : null;
}

/** Reply all when answering the notified message would reach more than one other person, else Reply. */
export function notificationAnswer(
  participants: ReplyParticipants | null,
  ownAddresses: readonly string[],
): ReplyAnswer {
  return participants !== null &&
    ownAddresses.length > 0 &&
    offersReplyAll(participants, ownAddresses)
    ? "replyAll"
    : "reply";
}

/** Who message `messageId` of a saved thread was from and to, or null when the saved copy doesn't say. */
export function savedParticipants(
  saved: ThreadDetail | undefined,
  messageId: string,
): ReplyParticipants | null {
  const headers = saved?.messages.find(
    (message) => message.id === messageId,
  )?.headers;
  if (!headers) return null;
  const { from, replyTo, to, cc } = headers;
  return { from, replyTo, to, cc };
}

/** Who a message was from and to, read from the headers of a Gmail `format=metadata` fetch. */
export function headerParticipants(
  headers: readonly { name: string; value: string }[],
): ReplyParticipants {
  const header = (name: string) =>
    headers.find((entry) => entry.name.toLowerCase() === name.toLowerCase())
      ?.value ?? null;
  return {
    from: parseAddressList(header("From")),
    replyTo: parseAddressList(header("Reply-To")),
    to: parseAddressList(header("To")),
    cc: parseAddressList(header("Cc")),
  };
}

/** Whether a host is this machine, where the app talks to the Firebase emulators. */
export function isLocalHost(hostname: string): boolean {
  return hostname === "localhost" || hostname === "127.0.0.1";
}

/** URL of a callable function: the emulator on this machine, Cloud Functions otherwise. */
export function functionUrl(name: string, hostname: string): string {
  const project = firebaseConfig.projectId;
  return isLocalHost(hostname)
    ? `http://localhost:5001/${project}/${REGION}/${name}`
    : `https://${REGION}-${project}.cloudfunctions.net/${name}`;
}

/** The app URL that opens a thread, with `answer` started once message `messageId` shows, if given. */
export function threadUrl(
  scope: string,
  threadId: string,
  answer: ReplyAnswer | null = null,
  messageId = "",
): string {
  const url = new URL(scope);
  url.searchParams.set("thread", threadId);
  if (answer !== null) {
    url.searchParams.set(ANSWER_PARAM, answer);
    if (messageId) url.searchParams.set(ANSWER_MESSAGE_PARAM, messageId);
  }
  return url.href;
}
