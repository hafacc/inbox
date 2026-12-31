import { describe, expect, it } from "bun:test";
import type { ComposeInput, Mailbox } from "@inbox/shared/compose";
import * as pgp from "@inbox/shared/pgp";
import { TEST_KEYS } from "../pgp/test-keys";
import {
  composerEncryption,
  encryptionMark,
  encryptionNote,
  outgoingMessages,
  plainReason,
  sendEncryption,
  waitsForAvailable,
  warningText,
} from "./encrypt-send";

const { alice, bob, carol } = TEST_KEYS;
const ana: Mailbox = { name: "Ana Ruiz", email: "ana@example.com" };
const sam: Mailbox = { name: "Sam", email: "Sam@Example.com" };

describe("composerEncryption", () => {
  const keys = new Map<string, string | null>([["ana@example.com", "K"]]);

  it("shows no marks while encryption isn't available to the account", () => {
    for (const available of [false, null]) {
      for (const [hasKey, unlocked] of [
        [true, true],
        [true, false],
        [false, false],
      ] as const) {
        const state = composerEncryption(
          available,
          "user@hafa.cc",
          [ana],
          keys,
          hasKey,
          unlocked,
        );
        expect(state).toEqual({ kind: "plain" });
        expect(encryptionMark(state)).toBeNull();
        expect(encryptionNote(state)).toBeNull();
        expect(warningText(state)).toBeNull();
      }
    }
  });

  it("shows the lock, the warning and the locked line once it is", () => {
    const state = (hasKey: boolean, unlocked: boolean) =>
      composerEncryption(true, "user@hafa.cc", [ana], keys, hasKey, unlocked);
    expect(encryptionMark(state(true, true))).toBe("lock");
    expect(encryptionMark(state(false, false))).toBe("warning");
    expect(state(false, false).kind).toBe("no-own-key");
    expect(encryptionNote(state(true, false))).not.toBeNull();
  });
});

describe("waitsForAvailable", () => {
  it("holds mail that could be encrypted until encryption's availability is known", () => {
    expect(waitsForAvailable(null, "user@hafa.cc")).toBe(true);
    expect(waitsForAvailable(true, "user@hafa.cc")).toBe(false);
    expect(waitsForAvailable(false, "user@hafa.cc")).toBe(false);
    expect(waitsForAvailable(null, "user@example.com")).toBe(false);
  });
});

describe("sendEncryption", () => {
  const keys = new Map<string, string | null>([
    ["ana@example.com", "K"],
    ["sam@example.com", null],
  ]);

  it("encrypts from @hafa.cc when everyone has a key and this device is unlocked", () => {
    expect(sendEncryption("user@hafa.cc", [ana], keys, true, true)).toEqual({
      kind: "encrypted",
    });
    expect(sendEncryption("user@hafa.cc", [ana], keys, true, false)).toEqual({
      kind: "locked",
    });
  });

  it("goes as is from Gmail, or without recipients", () => {
    expect(
      sendEncryption("me@gmail.example.com", [ana], keys, true, true).kind,
    ).toBe("plain");
    expect(
      sendEncryption("me@gmail.example.com", [ana], keys, false, true).kind,
    ).toBe("plain");
    expect(sendEncryption("user@hafa.cc", [], keys, true, true).kind).toBe(
      "plain",
    );
  });

  it("says encryption isn't set up only when everyone has a key", () => {
    const state = sendEncryption("user@hafa.cc", [ana], keys, false, false);
    expect(state).toEqual({ kind: "no-own-key" });
    expect(encryptionNote(state)).toBeNull();
    expect(warningText(state)).toBe("Not encrypted — encryption isn't set up");
    const mixed = sendEncryption("user@hafa.cc", [ana, sam], keys, false, true);
    expect(mixed).toEqual({ kind: "missing", missing: [sam], warn: true });
    expect(warningText(mixed)).toBe("Not encrypted — Sam has no key");
  });

  it("marks a lock, a warning when someone with a key gets it as is, or nothing", () => {
    const at = (
      recipients: Mailbox[],
      hasKey: boolean,
      unlocked: boolean,
      sendPlain = false,
    ) => {
      const state = sendEncryption(
        "user@hafa.cc",
        recipients,
        keys,
        hasKey,
        unlocked,
      );
      return [encryptionMark(state, sendPlain), plainReason(state, sendPlain)];
    };
    expect(at([ana], true, true)).toEqual(["lock", null]);
    expect(at([ana], true, false)).toEqual(["lock", null]);
    expect(at([ana], true, false, true)).toEqual(["warning", "chosen"]);
    expect(at([ana, sam], true, true)).toEqual(["warning", "missing-keys"]);
    expect(at([sam], true, true)).toEqual([null, null]);
    expect(at([ana], false, false)).toEqual(["warning", "no-own-key"]);
    expect(at([sam], false, false)).toEqual([null, null]);
    expect(
      encryptionMark(
        sendEncryption("me@gmail.example.com", [ana], keys, true, true),
      ),
    ).toBeNull();
  });

  it("names who has no key, and waits for lookups", () => {
    const state = sendEncryption("user@hafa.cc", [ana, sam], keys, true, true);
    expect(state).toEqual({
      kind: "missing",
      missing: [sam],
      warn: true,
    });
    expect(encryptionNote(state)).toBeNull();
    expect(warningText(state)).toBe("Not encrypted — Sam has no key");
    expect(
      sendEncryption(
        "user@hafa.cc",
        [ana, { name: "", email: "new@x.example.org" }],
        keys,
        true,
        true,
      ).kind,
    ).toBe("pending");
  });

  it("words the note for several people", () => {
    const two = {
      kind: "missing" as const,
      missing: [ana, sam],
      warn: false,
    };
    expect(warningText(two)).toBeNull();
    expect(warningText({ ...two, warn: true })).toBe(
      "Not encrypted — Ana and Sam have no key",
    );
    const three = {
      kind: "missing" as const,
      missing: [ana, sam, { name: "", email: "x@y.z" }],
      warn: false,
    };
    expect(warningText({ ...three, warn: true })).toBe(
      "Not encrypted — 3 people have no key",
    );
    expect(encryptionNote({ kind: "encrypted" })).toBeNull();
    expect(encryptionNote({ kind: "locked" })).toBe(
      "Encrypted once you unlock this device; Send asks",
    );
    expect(encryptionNote({ kind: "locked" }, true)).toBe(
      "Not encrypted — you chose to send without encryption",
    );
    expect(warningText({ kind: "locked" }, true)).toBe(
      "Not encrypted — you chose to send without encryption",
    );
    expect(warningText({ kind: "locked" })).toBeNull();
  });
});

function input(bcc: Mailbox[]): ComposeInput {
  return {
    from: { name: "Alice", email: alice.address },
    to: [{ name: "Bob", email: bob.address }],
    cc: [],
    bcc,
    subject: "Plans",
    markdown: "Saturday?",
    signature: null,
    inReplyTo: null,
    references: [],
    inlineImages: [],
    attachments: [],
    extraHeaders: [["Autocrypt", "addr=test@hafa.cc; keydata=AAAA"]],
    boundary: "b1",
  };
}

const keys = {
  recipients: new Map([
    [bob.address, bob.publicKey],
    [carol.address, carol.publicKey],
  ]),
  own: alice.publicKey,
  signing: alice.privateKey,
};

function headersOf(mime: string): string {
  return mime.slice(0, mime.search(/\r\n\r\n/));
}

describe("outgoingMessages", () => {
  it("builds plain mail as is", async () => {
    const [mime] = await outgoingMessages(input([]), null, true, pgp);
    expect(mime).toContain("Subject: Plans");
    expect(mime).toContain("Autocrypt: addr=test@hafa.cc");
  });

  it("saves a draft encrypted to everyone, Bcc outside", async () => {
    const messages = await outgoingMessages(
      input([{ name: "", email: carol.address }]),
      keys,
      false,
      pgp,
    );
    expect(messages).toHaveLength(1);
    const outer = headersOf(messages[0]!);
    expect(outer).toContain("Subject: ...");
    expect(outer).toContain(`Bcc: ${carol.address}`);
    expect(outer).toContain("multipart/encrypted");
    expect(outer).toContain("Autocrypt:");
    for (const key of [alice, bob, carol]) {
      const opened = await pgp.decryptMessage(
        new TextEncoder().encode(messages[0]!),
        {
          decryptionKeys: [key.privateKey],
          verificationKeys: [alice.publicKey],
        },
      );
      expect(opened.protectedHeaders?.subject).toBe("Plans");
      expect(opened.signature.status).toBe("valid");
    }
  });

  it("splits a send with Bcc into the main message and a copy per Bcc", async () => {
    const [main, copy, ...rest] = await outgoingMessages(
      input([{ name: "", email: carol.address }]),
      keys,
      true,
      pgp,
    );
    expect(rest).toEqual([]);
    expect(headersOf(main!)).not.toContain("Bcc:");
    expect(headersOf(copy!)).toContain(`Bcc: ${carol.address}`);
    expect(headersOf(copy!)).not.toMatch(/^To:/m);
    await expect(
      pgp.decryptMessage(new TextEncoder().encode(main!), {
        decryptionKeys: [carol.privateKey],
        verificationKeys: [],
      }),
    ).rejects.toThrow();
    // The inner To counts only under the sender's valid signature.
    const opened = await pgp.decryptMessage(new TextEncoder().encode(copy!), {
      decryptionKeys: [carol.privateKey],
      verificationKeys: [alice.publicKey],
    });
    expect(opened.signature.status).toBe("valid");
    expect(opened.protectedHeaders?.to).toContain(bob.address);
    await expect(
      pgp.decryptMessage(new TextEncoder().encode(copy!), {
        decryptionKeys: [bob.privateKey],
        verificationKeys: [],
      }),
    ).rejects.toThrow();
  });

  it("refuses to encrypt to someone without a key", async () => {
    await expect(
      outgoingMessages(
        input([{ name: "", email: "nokey@x.example.org" }]),
        keys,
        false,
        pgp,
      ),
    ).rejects.toThrow("no key");
  });
});
