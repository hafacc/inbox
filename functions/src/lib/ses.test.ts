import { describe, expect, it } from "bun:test";
import type { SendEmailCommandInput } from "@aws-sdk/client-sesv2";
import { prepareForSending } from "./raw-message.js";
import { SesError, sesErrorOf, sesMessageIdHeader, sesSender } from "./ses.js";

const ENCRYPTED = [
  "From: Ana <test@hafa.cc>",
  "To: Bob <bob@example.com>",
  "Cc: cy@example.org",
  "Bcc: secret@example.com",
  "Subject: ...",
  "MIME-Version: 1.0",
  'Content-Type: multipart/encrypted; protocol="application/pgp-encrypted";',
  ' boundary="=_tok_enc"',
  "",
  "This is an OpenPGP/MIME encrypted message (RFC 4880 and 3156)",
  "--=_tok_enc",
  "Content-Type: application/pgp-encrypted",
  "",
  "Version: 1",
  "",
  "--=_tok_enc",
  'Content-Type: application/octet-stream; name="encrypted.asc"',
  "",
  "-----BEGIN PGP MESSAGE-----",
  "",
  "wV4DR2b2udXyHrYSAQdAO6lKX7b3Gm0p+M1wD3H0lkF4yxxZ0F4qJm9DgYb7cR4w",
  "=Zx0a",
  "-----END PGP MESSAGE-----",
  "--=_tok_enc--",
  "",
].join("\r\n");

function recordingClient(messageId = "0103abc-000000") {
  const inputs: SendEmailCommandInput[] = [];
  return {
    inputs,
    client: {
      async sendEmail(input: SendEmailCommandInput) {
        inputs.push(input);
        return { MessageId: messageId };
      },
    },
  };
}

describe("sesSender", () => {
  it("hands SES the prepared bytes unchanged, Bcc only as a destination", async () => {
    const prepared = prepareForSending(
      Buffer.from(ENCRYPTED),
      Date.UTC(2027, 0, 15, 8),
    );
    const { inputs, client } = recordingClient();
    const sent = await sesSender(client, "us-east-2").send(
      prepared.envelope,
      prepared.outgoing,
    );

    expect(inputs).toHaveLength(1);
    const [input] = inputs;
    const data = input!.Content?.Raw?.Data;
    expect(data).toBeDefined();
    expect(Buffer.from(data!).equals(prepared.outgoing)).toBe(true);
    const bytes = Buffer.from(data!).toString("latin1");
    expect(bytes).not.toContain("secret@example.com");
    expect(bytes).not.toMatch(/^Bcc:/im);
    expect(bytes.endsWith(ENCRYPTED.slice(ENCRYPTED.indexOf("\r\n\r\n")))).toBe(
      true,
    );
    expect(input).toMatchObject({
      FromEmailAddress: "test@hafa.cc",
      Destination: {
        ToAddresses: ["bob@example.com"],
        CcAddresses: ["cy@example.org"],
        BccAddresses: ["secret@example.com"],
      },
    });
    expect(input!.ConfigurationSetName).toBeUndefined();
    expect(sent.messageIdHeader).toBe(
      "<0103abc-000000@us-east-2.amazonses.com>",
    );
  });

  it("leaves out empty destination lists", async () => {
    const { inputs, client } = recordingClient();
    await sesSender(client, "us-east-2").send(
      { from: "test@hafa.cc", to: [], cc: [], bcc: ["secret@example.com"] },
      Buffer.from("From: test@hafa.cc\r\n\r\nhi"),
    );
    expect(inputs[0]!.Destination).toEqual({
      ToAddresses: undefined,
      CcAddresses: undefined,
      BccAddresses: ["secret@example.com"],
    });
  });

  it("throws an SesError, and an unknown outcome without a message id", async () => {
    const failing = sesSender(
      {
        async sendEmail() {
          throw {
            name: "MessageRejected",
            message: "no",
            $metadata: { httpStatusCode: 400 },
          };
        },
      },
      "us-east-2",
    );
    const envelope = { from: "test@hafa.cc", to: ["b@x.com"], cc: [], bcc: [] };
    const message = Buffer.from("From: test@hafa.cc\r\n\r\nhi");
    await expect(failing.send(envelope, message)).rejects.toMatchObject({
      name: "SesError",
      permanent: true,
      outcome: "refused",
    });
    const silent = sesSender(recordingClient("").client, "us-east-2");
    await expect(silent.send(envelope, message)).rejects.toMatchObject({
      outcome: "unknown",
    });
  });
});

describe("sesErrorOf", () => {
  const status = (httpStatusCode: number) => ({
    $metadata: { httpStatusCode },
  });

  it("marks setup problems, the sandbox included", () => {
    for (const name of [
      "InvalidClientTokenId",
      "SignatureDoesNotMatch",
      "AccessDeniedException",
      "AccountSuspendedException",
      "SendingPausedException",
      "MailFromDomainNotVerifiedException",
    ]) {
      expect(sesErrorOf({ name, message: name, ...status(400) }).setup).toBe(
        true,
      );
    }
    expect(
      sesErrorOf({
        name: "MessageRejected",
        message: "Email address is not verified.",
        ...status(400),
      }).setup,
    ).toBe(true);
  });

  it("retries rate limits and failures to connect, fails other refusals", () => {
    expect(
      sesErrorOf({
        name: "TooManyRequestsException",
        message: "",
        ...status(429),
      }),
    ).toMatchObject({
      rateLimited: true,
      outcome: "refused",
      permanent: false,
    });
    expect(
      sesErrorOf({ name: "MessageRejected", message: "virus", ...status(400) }),
    ).toMatchObject({ permanent: true, outcome: "refused", setup: false });
    expect(
      sesErrorOf({ message: "refused", code: "ECONNREFUSED" }),
    ).toMatchObject({
      outcome: "refused",
      permanent: false,
    });
  });

  it("calls anything SES may have taken unknown", () => {
    expect(
      sesErrorOf({ name: "InternalFailure", message: "", ...status(500) })
        .outcome,
    ).toBe("unknown");
    expect(
      sesErrorOf({ message: "socket hang up", code: "ECONNRESET" }).outcome,
    ).toBe("unknown");
    expect(sesErrorOf(new Error("odd")).outcome).toBe("unknown");
    const kept = new SesError("x", { setup: true });
    expect(sesErrorOf(kept)).toBe(kept);
  });
});

describe("sesMessageIdHeader", () => {
  it("puts the id on SES's host for the region", () => {
    expect(sesMessageIdHeader("abc", "us-east-1")).toBe(
      "<abc@email.amazonses.com>",
    );
    expect(sesMessageIdHeader("abc", "us-east-2")).toBe(
      "<abc@us-east-2.amazonses.com>",
    );
  });
});
