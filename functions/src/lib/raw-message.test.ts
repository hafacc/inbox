import { describe, expect, it } from "bun:test";
import {
  addressesIn,
  decodeRaw,
  decodeWords,
  encodeRaw,
  fromAddress,
  headerProblem,
  headerValue,
  ownAddressProblem,
  prepareForSending,
  rfc5322Date,
  splitMessage,
} from "./raw-message.js";

const MESSAGE = [
  "From: =?UTF-8?B?QW5hIEzDs3Bleg==?= <Test@Hafa.cc>",
  "To: Bob <bob@example.com>,",
  ' "Lopez, Cat" <cat@example.com>',
  "Cc: team: dan@example.com, eve@example.com;",
  "Bcc: secret@example.com",
  "Subject: Hi",
  "MIME-Version: 1.0",
  "Content-Type: text/plain; charset=UTF-8",
  "",
  "Body line",
  "",
  "Second: not a header",
  "",
].join("\r\n");

describe("splitMessage", () => {
  it("unfolds headers and keeps the body untouched", () => {
    const { headers, body, newline } = splitMessage(Buffer.from(MESSAGE));
    expect(newline).toBe("\r\n");
    expect(headerValue(headers, "to")).toBe(
      'Bob <bob@example.com>, "Lopez, Cat" <cat@example.com>',
    );
    expect(headers.find((header) => header.name === "To")?.text).toBe(
      'To: Bob <bob@example.com>,\r\n "Lopez, Cat" <cat@example.com>',
    );
    expect(body.toString()).toBe("Body line\r\n\r\nSecond: not a header\r\n");
  });

  it("reads LF-only messages", () => {
    const { headers, body, newline } = splitMessage(
      Buffer.from("From: a@b.c\nSubject: x\n\nhi\n"),
    );
    expect(newline).toBe("\n");
    expect(headerValue(headers, "Subject")).toBe("x");
    expect(body.toString()).toBe("hi\n");
  });

  it("keeps 8-bit body bytes", () => {
    const bytes = Buffer.concat([
      Buffer.from("From: a@b.c\r\n\r\n"),
      Buffer.from([0xc3, 0xa9, 0xff]),
    ]);
    expect([...splitMessage(bytes).body]).toEqual([0xc3, 0xa9, 0xff]);
  });

  it("flags a bare CR or LF in the header block, and only there", () => {
    const stray = (text: string) =>
      splitMessage(Buffer.from(text)).strayLineBreak;
    expect(stray(MESSAGE)).toBe(false);
    expect(stray("From: a@b.c\nSubject: x\n\nhi\r\n")).toBe(false);
    expect(stray("From: a@b.c\r\nSubject: x\nBcc: z@d.e\r\n\r\nhi")).toBe(true);
    expect(stray("From: a@b.c\r\nSubject: x\rBcc: z@d.e\r\n\r\nhi")).toBe(true);
    expect(stray("From: a@b.c\nSubject: x\r\nBcc: z\n\nhi")).toBe(true);
    expect(stray("From: a@b.c\r\n\r\nline\nbare\rbody")).toBe(false);
  });
});

describe("addresses", () => {
  it("finds From lower-cased and every recipient, groups flattened", () => {
    const { headers } = splitMessage(Buffer.from(MESSAGE));
    expect(fromAddress(headers)).toBe("test@hafa.cc");
    expect(addressesIn(headers, ["To", "Cc", "Bcc"])).toEqual([
      "bob@example.com",
      "cat@example.com",
      "dan@example.com",
      "eve@example.com",
      "secret@example.com",
    ]);
  });

  it("takes From only from exactly one header holding exactly one mailbox", () => {
    const from = (header: string) =>
      fromAddress(splitMessage(Buffer.from(`${header}\r\n\r\nhi`)).headers);
    expect(from("From: Ana <test@hafa.cc>")).toBe("test@hafa.cc");
    expect(from("from: test@hafa.cc")).toBe("test@hafa.cc");
    expect(from("To: bob@example.com")).toBeUndefined();
    expect(from("From: test@hafa.cc\r\nFrom: staging@hafa.cc")).toBeUndefined();
    expect(from("From: test@hafa.cc, staging@hafa.cc")).toBeUndefined();
    expect(from("From: team: test@hafa.cc;")).toBeUndefined();
    expect(from("From: Ana")).toBeUndefined();
  });
});

describe("prepareForSending", () => {
  const sentAt = Date.UTC(2026, 10, 4, 13, 5, 0);

  it("sets Date and drops Bcc and Message-ID from what goes out", () => {
    const prepared = prepareForSending(Buffer.from(MESSAGE), sentAt);
    const outgoing = prepared.outgoing.toString();
    expect(
      outgoing.startsWith("Date: Wed, 04 Nov 2026 13:05:00 +0000\r\nFrom: "),
    ).toBe(true);
    expect(outgoing).not.toContain("Bcc:");
    expect(outgoing).not.toContain("Message-ID:");
    expect(outgoing).toContain(' "Lopez, Cat" <cat@example.com>\r\nCc:');
    expect(
      outgoing.endsWith(
        "Content-Type: text/plain; charset=UTF-8\r\n\r\nBody line\r\n\r\nSecond: not a header\r\n",
      ),
    ).toBe(true);
    const copy = prepared.sentCopy("<id@us-east-2.amazonses.com>").toString();
    expect(copy).toContain("Bcc: secret@example.com\r\n");
    expect(
      copy.startsWith(
        "Date: Wed, 04 Nov 2026 13:05:00 +0000\r\nMessage-ID: <id@us-east-2.amazonses.com>\r\nFrom: ",
      ),
    ).toBe(true);
  });

  it("splits the envelope by header, each address once", () => {
    const prepared = prepareForSending(
      Buffer.from(
        "From: test@hafa.cc\r\nTo: a@x.com, b@x.com\r\nCc: b@x.com, c@x.com\r\nBcc: a@x.com, d@x.com\r\n\r\nhi",
      ),
      sentAt,
    );
    expect(prepared.envelope).toEqual({
      from: "test@hafa.cc",
      to: ["a@x.com", "b@x.com"],
      cc: ["c@x.com"],
      bcc: ["d@x.com"],
    });
  });

  it("keeps X-Inbox-Unencrypted on the Sent copy only", () => {
    const prepared = prepareForSending(
      Buffer.from(`X-Inbox-Unencrypted: missing-keys\r\n${MESSAGE}`),
      sentAt,
    );
    expect(prepared.outgoing.toString()).not.toContain("X-Inbox-Unencrypted");
    expect(prepared.sentCopy("<x@y>").toString()).toContain(
      "X-Inbox-Unencrypted: missing-keys\r\n",
    );
  });

  it("files the copy under the given Message-ID, not the draft's, and replaces its Date", () => {
    const withIds = `Message-ID: <draft@mail.gmail.com>\r\nDate: Thu, 1 Jan 2026 00:00:00 +0000\r\n${MESSAGE}`;
    const prepared = prepareForSending(Buffer.from(withIds), sentAt);
    const outgoing = prepared.outgoing.toString();
    expect(outgoing).not.toContain("Message-ID:");
    expect(outgoing.match(/^Date:/gm)).toHaveLength(1);
    expect(outgoing).not.toContain("2026 00:00:00");
    const copy = prepared.sentCopy("<id@us-east-2.amazonses.com>").toString();
    expect(copy.match(/^Message-ID:/gm)).toHaveLength(1);
    expect(copy).toContain("Message-ID: <id@us-east-2.amazonses.com>\r\n");
  });

  it("keeps line breaks out of the Message-ID it writes", () => {
    const copy = prepareForSending(Buffer.from(MESSAGE), sentAt)
      .sentCopy("<id@x>\r\nBcc: eve@example.com")
      .toString();
    expect(copy).not.toMatch(/^Bcc: eve@example\.com/m);
    expect(copy).toContain("Message-ID: <id@x>Bcc: eve@example.com\r\n");
  });

  it("refuses a message without a From", () => {
    expect(() =>
      prepareForSending(Buffer.from("To: a@b.c\r\n\r\nhi"), sentAt),
    ).toThrow();
  });
});

describe("helpers", () => {
  it("round-trips base64url", () => {
    const bytes = Buffer.from([0xfb, 0xff, 0x00, 0x41]);
    expect(encodeRaw(bytes)).toBe("-_8AQQ");
    expect([...decodeRaw(encodeRaw(bytes))]).toEqual([...bytes]);
  });

  it("formats dates in UTC with a numeric zone", () => {
    expect(rfc5322Date(0)).toBe("Thu, 01 Jan 1970 00:00:00 +0000");
  });
});

describe("headerProblem", () => {
  const problem = (lines: string[]) =>
    headerProblem(
      splitMessage(Buffer.from(`${lines.join("\r\n")}\r\n\r\nhi`)).headers,
    );

  it("passes what a client writes, Gmail's own headers included", () => {
    expect(problem(MESSAGE.split("\r\n\r\n")[0]!.split("\r\n"))).toBeNull();
    expect(
      problem([
        "From: a@b.c",
        "In-Reply-To: <a2@x>",
        "References: <a1@x>",
        " <a2@x>",
        "In-Reply-To:",
        "X-Note: tab\there",
        "Message-ID: <draft1@mail.gmail.com>",
        "Date: Fri, 15 Jan 2027 08:00:00 +0000",
      ]),
    ).toBeNull();
  });

  it("refuses control characters, ids that aren't, and repeated recipient lines", () => {
    expect(problem(["From: a@b.c", "Subject: a\u007fb"])).toContain(
      "Subject line holds a hidden control character",
    );
    expect(problem(["From: a@b.c", "References: <a1@x> a2@x"])).toContain(
      "References line holds something other than message ids",
    );
    expect(problem(["From: a@b.c", "In-Reply-To: <a<b>"])).not.toBeNull();
    expect(problem(["From: a@b.c", "To: x@y.z", "to: w@y.z"])).toBe(
      "The draft has more than one To line, so it can't be sent safely. Edit it, then send again.",
    );
    expect(problem(["From: a@b.c", "Cc: x@y.z", "Cc: w@y.z"])).toContain(
      "more than one Cc line",
    );
  });
});

describe("ownAddressProblem", () => {
  const problem = (lines: string[]) =>
    ownAddressProblem(
      splitMessage(Buffer.from(`${lines.join("\r\n")}\r\n\r\nhi`)).headers,
      "test@hafa.cc",
      "hafa.cc",
    );

  it("passes plain names, an @ among words, and replies to the sender or elsewhere", () => {
    expect(problem(["From: Ana <test@hafa.cc>"])).toBeNull();
    expect(problem(["From: test@hafa.cc"])).toBeNull();
    expect(problem(['From: "Ana @ Home" <Test@Hafa.cc>'])).toBeNull();
    expect(
      problem([
        "From: Ana <test@hafa.cc>",
        "Reply-To: test@hafa.cc, a@gmail.example.com",
      ]),
    ).toBeNull();
  });

  it("refuses an address in the name and another @hafa.cc reply address", () => {
    expect(problem(['From: "bob@x.example.com" <test@hafa.cc>'])).toContain(
      "Change your name in Settings.",
    );
    expect(
      problem(["From: =?UTF-8?Q?Ana_=28bob=40x=2Ecom=29?= <test@hafa.cc>"]),
    ).not.toBeNull();
    expect(problem(["From: Ana <test@hafa.cc>", "Sender: staff@hafa.cc"])).toBe(
      "Mail from your @hafa.cc address can only use that address as its reply address.",
    );
  });
});

describe("decodeWords", () => {
  it("decodes B and Q words, joining adjacent ones, and keeps malformed ones", () => {
    expect(decodeWords("=?UTF-8?B?QW5hIEzDs3Bleg==?= <a@b.c>")).toBe(
      "Ana López <a@b.c>",
    );
    expect(decodeWords("=?utf-8?q?a_b?= =?utf-8?q?=C3=A9?=")).toBe("a bé");
    expect(decodeWords("=?nope?B?QQ==?=")).toBe("=?nope?B?QQ==?=");
  });
});
