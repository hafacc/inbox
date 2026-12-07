import { describe, expect, it } from "bun:test";
import type { ThreadDetail } from "../thread-detail";
import {
  clickPlan,
  functionUrl,
  headerParticipants,
  notificationAnswer,
  notificationContent,
  type PushPayload,
  parsePush,
  savedParticipants,
  threadUrl,
} from "./push";

const SCOPE = "https://inbox.hafa.cc/";

const PAYLOAD: PushPayload = {
  kind: "message",
  threadId: "t1",
  messageId: "m1",
  sender: "Ana",
  senderAddress: "ana@example.com",
  subject: "Lunch?",
  snippet: "Are you free on Friday",
  account: "me@gmail.example.com",
  actionToken: "token",
  sentAt: "1800000000000",
  signInCode: "",
  encrypted: false,
};

describe("parsePush", () => {
  it("reads FCM's data envelope", () => {
    expect(parsePush({ data: PAYLOAD, from: "123" })).toEqual(PAYLOAD);
  });

  it("fills missing fields with empty text", () => {
    expect(
      parsePush({ data: { kind: "message", threadId: "t" } }),
    ).toMatchObject({
      kind: "message",
      threadId: "t",
      subject: "",
      actionToken: "",
    });
  });

  it("ignores pushes that aren't ours", () => {
    expect(parsePush(null)).toBeNull();
    expect(parsePush({ data: { kind: "other", threadId: "t" } })).toBeNull();
    expect(parsePush({ data: { kind: "message" } })).toBeNull();
  });
});

describe("encrypted pushes", () => {
  it("reads the encrypted flag", () => {
    expect(
      parsePush({ data: { ...PAYLOAD, subject: "", encrypted: "true" } })
        ?.encrypted,
    ).toBe(true);
    expect(
      parsePush({ data: { ...PAYLOAD, encrypted: "false" } })?.encrypted,
    ).toBe(false);
  });

  it("says who sent it when it couldn't be decrypted", () => {
    const content = notificationContent(
      { ...PAYLOAD, subject: "", snippet: "", encrypted: true },
      2,
      SCOPE,
    );
    expect(content.title).toBe("Ana");
    expect(content.options.body).toBe("Encrypted message from Ana");
  });

  it("shows the decrypted subject and text like any message", () => {
    const content = notificationContent(
      { ...PAYLOAD, encrypted: true },
      2,
      SCOPE,
    );
    expect(content.options.body).toBe("Lunch?\nAre you free on Friday");
  });
});

describe("notificationContent", () => {
  it("shows the sender and the message", () => {
    const content = notificationContent(PAYLOAD, 3, SCOPE);
    expect(content.options.icon).toBe("https://inbox.hafa.cc/icon-192.png");
    expect(content.options.badge).toBe("https://inbox.hafa.cc/badge-96.png");
    expect(content.title).toBe("Ana");
    expect(content.options.body).toBe("Lunch?\nAre you free on Friday");
    expect(content.options.tag).toBe("thread:t1");
    expect(content.options.timestamp).toBe(1_800_000_000_000);
    expect(content.options.actions).toEqual([
      { action: "done", title: "Done" },
      { action: "reply", title: "Reply" },
    ]);
  });

  it("keeps only the buttons the platform shows", () => {
    expect(
      notificationContent(PAYLOAD, 2, SCOPE).options.actions.map(
        (entry) => entry.action,
      ),
    ).toEqual(["done", "reply"]);
  });

  it("names the reply button Reply all when it starts one", () => {
    expect(
      notificationContent(PAYLOAD, 2, SCOPE, "replyAll").options.actions,
    ).toEqual([
      { action: "done", title: "Done" },
      { action: "replyAll", title: "Reply all" },
    ]);
  });

  it("puts a sign-in code in the title and keeps Done", () => {
    const content = notificationContent(
      { ...PAYLOAD, signInCode: "482910" },
      2,
      SCOPE,
    );
    expect(content.title).toBe("Code 482910 · Ana");
    expect(content.options.actions[0]).toEqual({
      action: "done",
      title: "Done",
    });
  });

  it("names a sender without a display name by address", () => {
    expect(
      notificationContent({ ...PAYLOAD, sender: "" }, 2, SCOPE).title,
    ).toBe("ana@example.com");
  });
});

describe("clickPlan", () => {
  it("sends done to the server", () => {
    expect(clickPlan("done", PAYLOAD)).toEqual({
      kind: "call",
      threadId: "t1",
      body: { data: { token: "token", action: "done" } },
    });
  });

  it("opens the thread answering the notified message for Reply or Reply all", () => {
    expect(clickPlan("reply", PAYLOAD)).toEqual({
      kind: "open",
      threadId: "t1",
      answer: "reply",
      messageId: "m1",
    });
    expect(clickPlan("replyAll", PAYLOAD)).toMatchObject({
      kind: "open",
      answer: "replyAll",
    });
  });

  it("only opens the thread for snooze, the body, or a missing token", () => {
    expect(clickPlan("snooze", PAYLOAD)).toMatchObject({ answer: null });
    expect(clickPlan("", PAYLOAD)).toMatchObject({
      kind: "open",
      answer: null,
    });
    expect(clickPlan("done", { ...PAYLOAD, actionToken: "" }).kind).toBe(
      "open",
    );
  });
});

describe("reply or reply all", () => {
  const ana = { name: "Ana", email: "ana@example.com" };
  const bo = { name: "Bo", email: "bo@example.com" };
  const me = { name: "", email: "me@gmail.example.com" };
  const own = ["me@gmail.example.com", "me@hafa.cc"];

  it("offers Reply all only when the answer reaches more than one other person", () => {
    const toMe = { from: [ana], replyTo: [], to: [me], cc: [] };
    expect(notificationAnswer(toMe, own)).toBe("reply");
    expect(notificationAnswer({ ...toMe, cc: [bo] }, own)).toBe("replyAll");
    expect(
      notificationAnswer(
        { ...toMe, cc: [{ name: "", email: "Me@hafa.cc" }] },
        own,
      ),
    ).toBe("reply");
  });

  it("settles on Reply without the message or the user's addresses", () => {
    expect(notificationAnswer(null, own)).toBe("reply");
    expect(
      notificationAnswer({ from: [ana], replyTo: [], to: [me], cc: [bo] }, []),
    ).toBe("reply");
  });

  it("reads the saved copy's headers of the notified message", () => {
    const headers = {
      messageId: "<m1@x>",
      references: null,
      inReplyTo: null,
      subject: "Lunch?",
      from: [ana],
      replyTo: [],
      to: [me],
      cc: [bo],
    };
    const message = {
      id: "m1",
      threadId: "t1",
      from: ana,
      to: [me],
      date: 0,
      snippet: "",
      unread: true,
      body: { text: null, html: null },
      headers,
    } as unknown as ThreadDetail["messages"][number];
    const saved: ThreadDetail = {
      id: "t1",
      historyId: "1",
      subject: "Lunch?",
      messages: [message],
      drafts: [],
    };
    expect(savedParticipants(saved, "m1")).toEqual({
      from: [ana],
      replyTo: [],
      to: [me],
      cc: [bo],
    });
    expect(savedParticipants(saved, "m2")).toBe(null);
    expect(savedParticipants(undefined, "m1")).toBe(null);
    const { headers: _, ...bare } = message;
    expect(
      savedParticipants({ ...saved, messages: [bare as typeof message] }, "m1"),
    ).toBe(null);
  });

  it("reads Gmail's metadata headers", () => {
    expect(
      headerParticipants([
        { name: "From", value: "Ana <ana@example.com>" },
        { name: "To", value: "me@gmail.example.com" },
        { name: "cc", value: "Bo <bo@example.com>, Cy <cy@example.com>" },
      ]),
    ).toEqual({
      from: [ana],
      replyTo: [],
      to: [me],
      cc: [bo, { name: "Cy", email: "cy@example.com" }],
    });
  });
});

describe("urls", () => {
  it("calls the emulator locally and Cloud Functions otherwise", () => {
    expect(functionUrl("notificationAction", "localhost")).toBe(
      "http://localhost:5001/hafa-inbox/us-central1/notificationAction",
    );
    expect(functionUrl("notificationAction", "inbox.hafa.cc")).toBe(
      "https://us-central1-hafa-inbox.cloudfunctions.net/notificationAction",
    );
  });

  it("opens a thread through a query parameter", () => {
    expect(threadUrl("https://inbox.hafa.cc/", "t 1")).toBe(
      "https://inbox.hafa.cc/?thread=t+1",
    );
  });

  it("names the answer to start and the message it waits for", () => {
    expect(threadUrl("https://inbox.hafa.cc/", "t1", "replyAll", "m1")).toBe(
      "https://inbox.hafa.cc/?thread=t1&answer=replyAll&message=m1",
    );
  });
});
