import { describe, expect, it } from "bun:test";
import type { MulticastMessage } from "firebase-admin/messaging";
import { newActionToken } from "./action-token.js";
import type { GmailMessage } from "./gmail-api.js";
import {
  APNS_CODE_CATEGORY,
  APNS_MESSAGE_CATEGORY,
  apnsAlert,
  apnsBackground,
  clearData,
  fcmMessage,
  MAX_CLEARED_THREADS,
  notificationData,
  parseSender,
  staleTokens,
} from "./notification.js";

// FCM's documented limits: https://firebase.google.com/docs/cloud-messaging/concept-options
const FCM_DATA_LIMIT_BYTES = 4096;
// APNs' limit on a notification's JSON, `aps` and the data keys beside it, less room for the keys
// FCM adds (`gcm.message_id`, `google.c.*`).
const APNS_PAYLOAD_LIMIT_BYTES = 4096 - 400;
const FCM_MAX_TTL_MS = 28 * 24 * 60 * 60 * 1000;
const RESERVED_KEYS: ReadonlySet<string> = new Set([
  "from",
  "notification",
  "message_type",
  "collapse_key",
]);
const URGENCIES: ReadonlySet<string> = new Set([
  "very-low",
  "low",
  "normal",
  "high",
]);

/** What FCM would refuse in a multicast message, as readable problems; empty when it is valid. */
function fcmProblems(message: MulticastMessage): string[] {
  const problems: string[] = [];
  const data: Record<string, unknown> = message.data ?? {};
  let bytes = 0;
  for (const [key, value] of Object.entries(data)) {
    const lower = key.toLowerCase();
    if (
      RESERVED_KEYS.has(lower) ||
      lower.startsWith("google") ||
      lower.startsWith("gcm")
    ) {
      problems.push(`reserved data key ${key}`);
    }
    if (typeof value !== "string") {
      problems.push(`non-string data value at ${key}`);
    } else {
      bytes += Buffer.byteLength(key) + Buffer.byteLength(value);
    }
  }
  if (bytes > FCM_DATA_LIMIT_BYTES) {
    problems.push(`data is ${bytes} bytes`);
  }
  if (message.tokens.length === 0 || message.tokens.length > 500) {
    problems.push(`${message.tokens.length} tokens`);
  }
  const { android, webpush } = message;
  if (android?.priority !== undefined) {
    if (!["high", "normal"].includes(android.priority)) {
      problems.push(`android priority ${android.priority}`);
    }
  }
  if (android?.ttl !== undefined) {
    if (
      !Number.isInteger(android.ttl) ||
      android.ttl < 0 ||
      android.ttl > FCM_MAX_TTL_MS
    ) {
      problems.push(`android ttl ${android.ttl}`);
    }
  }
  const headers = webpush?.headers ?? {};
  if (headers.Urgency !== undefined && !URGENCIES.has(headers.Urgency)) {
    problems.push(`webpush urgency ${headers.Urgency}`);
  }
  if (headers.TTL !== undefined && !/^[0-9]+$/.test(headers.TTL)) {
    problems.push(`webpush TTL ${headers.TTL}`);
  }
  if (message.notification !== undefined || android?.notification) {
    problems.push("notification payload: clients build their own");
  }
  return problems;
}

describe("parseSender", () => {
  it("splits name and address", () => {
    expect(parseSender('"Ana Lima" <ana@example.com>')).toEqual({
      name: "Ana Lima",
      address: "ana@example.com",
    });
    expect(parseSender("Bo <bo@example.com>")).toEqual({
      name: "Bo",
      address: "bo@example.com",
    });
  });

  it("falls back to the address", () => {
    expect(parseSender("<x@example.com>")).toEqual({
      name: "x@example.com",
      address: "x@example.com",
    });
    expect(parseSender("plain@example.com")).toEqual({
      name: "plain@example.com",
      address: "plain@example.com",
    });
    expect(parseSender(undefined)).toEqual({ name: "", address: "" });
  });
});

describe("notificationData", () => {
  it("builds string fields from the message", () => {
    const message: GmailMessage = {
      id: "m1",
      threadId: "t1",
      snippet: "Tom &amp; Jerry&#39;s plan",
      internalDate: "1700000000000",
      payload: {
        headers: [
          { name: "from", value: "Ana <ana@example.com>" },
          { name: "Subject", value: "Lunch?" },
        ],
      },
    };
    expect(notificationData(message, "me@gmail.example.com", "tok")).toEqual({
      kind: "message",
      threadId: "t1",
      messageId: "m1",
      sender: "Ana",
      senderAddress: "ana@example.com",
      subject: "Lunch?",
      snippet: "Tom & Jerry's plan",
      encrypted: "false",
      account: "me@gmail.example.com",
      actionToken: "tok",
      sentAt: "1700000000000",
      signInCode: "",
    });
  });

  it("leaves out the subject and text of PGP/MIME mail", () => {
    const message: GmailMessage = {
      id: "m2",
      threadId: "t2",
      snippet: "This is an OpenPGP/MIME encrypted message",
      internalDate: "1700000000000",
      payload: {
        mimeType: "multipart/encrypted",
        headers: [
          { name: "From", value: "Ana <ana@proton.example.net>" },
          { name: "Subject", value: "..." },
          {
            name: "Content-Type",
            value:
              'multipart/encrypted; protocol="application/pgp-encrypted"; boundary="x"',
          },
        ],
      },
    };
    expect(notificationData(message, "user@hafa.cc", "tok")).toEqual({
      kind: "message",
      threadId: "t2",
      messageId: "m2",
      sender: "Ana",
      senderAddress: "ana@proton.example.net",
      subject: "",
      snippet: "",
      encrypted: "true",
      account: "user@hafa.cc",
      actionToken: "tok",
      sentAt: "1700000000000",
      signInCode: "",
    });
  });

  it("treats an inline PGP block as encrypted", () => {
    const data = notificationData(
      {
        id: "m",
        threadId: "t",
        snippet: "-----BEGIN PGP MESSAGE----- wcBMA…",
        payload: { headers: [{ name: "Subject", value: "Secret plans" }] },
      },
      "me@gmail.example.com",
      "tok",
    );
    expect(data).toMatchObject({ encrypted: "true", subject: "", snippet: "" });
  });

  it("doesn't take S/MIME or signed mail for OpenPGP-encrypted", () => {
    for (const value of [
      'multipart/signed; protocol="application/pgp-signature"; boundary=x',
      "application/pkcs7-mime; smime-type=enveloped-data",
      'multipart/encrypted; protocol="application/pkcs7-mime"',
    ]) {
      const data = notificationData(
        {
          id: "m",
          threadId: "t",
          snippet: "hi",
          payload: {
            headers: [
              { name: "Subject", value: "S" },
              { name: "Content-Type", value },
            ],
          },
        },
        "me@gmail.example.com",
        "tok",
      );
      expect(data).toMatchObject({ encrypted: "false", subject: "S" });
    }
  });

  it("carries the sign-in code the subject and text show", () => {
    const data = notificationData(
      {
        id: "m",
        threadId: "t",
        snippet: "Use 482 910 to sign in. It expires in 10 minutes.",
        payload: { headers: [{ name: "Subject", value: "Your Acme code" }] },
      },
      "me@gmail.example.com",
      "tok",
    );
    expect(data.signInCode).toBe("482910");
  });

  it("finds no sign-in code in encrypted mail", () => {
    const data = notificationData(
      {
        id: "m",
        threadId: "t",
        snippet: "-----BEGIN PGP MESSAGE----- code 482910",
        payload: { headers: [{ name: "Subject", value: "Your code 482910" }] },
      },
      "me@gmail.example.com",
      "tok",
    );
    expect(data.signInCode).toBe("");
  });

  it("clips long snippets", () => {
    const data = notificationData(
      { id: "m", threadId: "t", snippet: "x".repeat(1000) },
      "me@gmail.example.com",
      "tok",
    );
    expect(data.snippet.length).toBe(240);
    expect(data.snippet.endsWith("…")).toBe(true);
  });
});

describe("staleTokens", () => {
  it("picks tokens FCM says are gone", () => {
    expect(
      staleTokens(
        ["a", "b", "c", "d"],
        [
          { success: true },
          {
            success: false,
            error: { code: "messaging/registration-token-not-registered" },
          },
          { success: false, error: { code: "messaging/internal-error" } },
          {
            success: false,
            error: { code: "messaging/invalid-registration-token" },
          },
        ],
      ),
    ).toEqual(["b", "d"]);
  });
});

describe("clearData", () => {
  it("names the threads, at most MAX_CLEARED_THREADS a push", () => {
    expect(clearData(["t1", "t2"], "me@gmail.example.com")).toEqual([
      { kind: "clear", account: "me@gmail.example.com", threadIds: "t1,t2" },
    ]);
    const many = Array.from(
      { length: MAX_CLEARED_THREADS + 1 },
      (_, index) => `t${index}`,
    );
    const payloads = clearData(many, "me@gmail.example.com");
    expect(payloads.map((entry) => entry.threadIds.split(",").length)).toEqual([
      MAX_CLEARED_THREADS,
      1,
    ]);
    expect(clearData([], "me@gmail.example.com")).toEqual([]);
  });
});

describe("fcmMessage", () => {
  const tokens = ["a".repeat(163), "b".repeat(163)];

  it("sends the longest new-mail data FCM takes", () => {
    const wide = "語";
    const message: GmailMessage = {
      id: "18c2f0a1b2c3d4e5",
      threadId: "18c2f0a1b2c3d4e5",
      snippet: wide.repeat(1000),
      internalDate: "1700000000000",
      payload: {
        headers: [
          {
            name: "From",
            value: `"${wide.repeat(1000)}" <${"x".repeat(240)}@${wide.repeat(500)}>`,
          },
          { name: "Subject", value: wide.repeat(1000) },
        ],
      },
    };
    const { token } = newActionToken(`google:${"1".repeat(21)}`);
    const data = notificationData(message, "m".repeat(254), token);
    for (const priority of ["high", "normal"] as const) {
      expect(fcmProblems(fcmMessage(tokens, { ...data }, priority))).toEqual(
        [],
      );
    }
    const { aps } = apnsAlert(data, 0).payload ?? { aps: {} };
    // what APNs gets: FCM writes `aps` in APNs' own key names and puts the data keys beside it.
    const sent = JSON.stringify({
      aps: {
        alert: aps.alert,
        sound: aps.sound,
        "mutable-content": 1,
        category: aps.category,
        "thread-id": aps.threadId,
      },
      ...data,
    });
    expect(Buffer.byteLength(sent)).toBeLessThanOrEqual(
      APNS_PAYLOAD_LIMIT_BYTES,
    );
  });

  it("sends the largest clear push FCM takes", () => {
    const threadIds = Array.from({ length: MAX_CLEARED_THREADS }, (_, index) =>
      index.toString(16).padStart(16, "f"),
    );
    for (const data of clearData(threadIds, "m".repeat(254))) {
      expect(fcmProblems(fcmMessage(tokens, { ...data }, "normal"))).toEqual(
        [],
      );
    }
  });

  it("sends the snooze ping FCM takes", () => {
    expect(fcmProblems(fcmMessage(tokens, { kind: "snooze" }, "high"))).toEqual(
      [],
    );
  });

  it("would catch a reserved key", () => {
    expect(
      fcmProblems(fcmMessage(tokens, { kind: "message", from: "Ana" }, "high")),
    ).toEqual(["reserved data key from"]);
  });
});

describe("apnsAlert", () => {
  const plain: GmailMessage = {
    id: "m1",
    threadId: "t1",
    snippet: "See you at 18:00 &amp; bring cake",
    internalDate: "1700000000000",
    payload: {
      headers: [
        { name: "From", value: "Ana Lima <ana@example.com>" },
        { name: "Subject", value: "Dinner" },
      ],
    },
  };

  it("shows the sender, subject and text, grouped by thread", () => {
    const apns = apnsAlert(notificationData(plain, "user@hafa.cc", "tok"), 0);
    expect(apns.payload?.aps).toEqual({
      alert: {
        title: "Ana Lima",
        body: "Dinner\nSee you at 18:00 & bring cake",
      },
      sound: "default",
      mutableContent: true,
      category: APNS_MESSAGE_CATEGORY,
      threadId: "t1",
    });
  });

  it("names the code category when the mail carries a sign-in code", () => {
    const coded: GmailMessage = {
      ...plain,
      snippet: "Your verification code is 731204.",
    };
    const apns = apnsAlert(notificationData(coded, "user@hafa.cc", "tok"), 0);
    expect(apns.payload?.aps.category).toBe(APNS_CODE_CATEGORY);
  });

  it("names only the sender of encrypted mail", () => {
    const encrypted: GmailMessage = {
      ...plain,
      snippet: "-----BEGIN PGP MESSAGE----- hQIMA",
    };
    const apns = apnsAlert(
      notificationData(encrypted, "user@hafa.cc", "tok"),
      0,
    );
    expect(apns.payload?.aps.alert).toEqual({
      title: "Ana Lima",
      body: "Encrypted message from Ana Lima",
    });
    expect(JSON.stringify(apns)).not.toContain("Dinner");
  });

  it("falls back to the address, then to Someone", () => {
    const bare = notificationData(
      { ...plain, payload: { headers: [] } },
      "user@hafa.cc",
      "tok",
    );
    expect(apnsAlert(bare, 0).payload?.aps.alert).toEqual({
      title: "Someone",
      body: "See you at 18:00 & bring cake",
    });
    expect(
      apnsAlert({ ...bare, senderAddress: "ana@example.com" }, 0).payload?.aps
        .alert,
    ).toEqual({
      title: "ana@example.com",
      body: "See you at 18:00 & bring cake",
    });
  });

  it("is sent at once as an alert and kept as long as Android's", () => {
    const now = 1_700_000_000_000;
    const headers =
      apnsAlert(notificationData(plain, "user@hafa.cc", "tok"), now).headers ??
      {};
    expect(headers).toEqual({
      "apns-priority": "10",
      "apns-push-type": "alert",
      "apns-expiration": String((now + 24 * 60 * 60 * 1000) / 1000),
    });
  });

  it("leaves the Android and web parts as they were", () => {
    const data = { ...notificationData(plain, "user@hafa.cc", "tok") };
    const apns = apnsAlert(notificationData(plain, "user@hafa.cc", "tok"), 0);
    const { apns: sent, ...rest } = fcmMessage(["a"], data, "high", apns);
    expect(sent).toBe(apns);
    expect(rest).toEqual(fcmMessage(["a"], data, "high"));
    expect("apns" in fcmMessage(["a"], data, "high")).toBe(false);
  });
});

describe("apnsBackground", () => {
  it("wakes the iPhone app without an alert, kept as long as Android's", () => {
    const now = 1_700_000_000_000;
    expect(apnsBackground(now)).toEqual({
      headers: {
        "apns-priority": "5",
        "apns-push-type": "background",
        "apns-expiration": String((now + 24 * 60 * 60 * 1000) / 1000),
      },
      payload: { aps: { contentAvailable: true } },
    });
  });

  it("leaves the Android and web parts of a clear push as they were", () => {
    const [data] = clearData(["t1", "t2"], "user@hafa.cc");
    const plain = { ...data };
    const apns = apnsBackground(0);
    const { apns: sent, ...rest } = fcmMessage(["a"], plain, "normal", apns);
    expect(sent).toBe(apns);
    expect(rest).toEqual(fcmMessage(["a"], plain, "normal"));
    expect(fcmProblems(fcmMessage(["a"], plain, "normal", apns))).toEqual([]);
  });
});
