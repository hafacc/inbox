import { describe, expect, it } from "bun:test";
import {
  type AwsCredentials,
  credentialErrorOf,
  type FetchLike,
  ID_TOKEN_AUDIENCE,
  metadataIdToken,
  webIdentityCredentials,
  withCredentials,
} from "./aws-credentials.js";
import { SesError, sesSender } from "./ses.js";

const MINUTE = 60 * 1000;

/** An STS service error as the SDK throws it. */
function stsError(code: string): Error {
  return Object.assign(new Error(`${code} from STS`), {
    name: code,
    Code: code,
    $metadata: { httpStatusCode: 400 },
  });
}

/** A credential provider on fakes: ID tokens numbered by fetch, credentials an hour long. */
function fakeProvider(options: { fail?: () => unknown } = {}) {
  let clock = 0;
  let tokens = 0;
  const assumed: string[] = [];
  const provider = webIdentityCredentials({
    idToken: async () => `token-${++tokens}`,
    async assumeRole(token): Promise<AwsCredentials> {
      assumed.push(token);
      const failure = options.fail?.();
      if (failure !== undefined) throw failure;
      return {
        accessKeyId: `id-${token}`,
        secretAccessKey: "secret",
        sessionToken: "session",
        expiration: new Date(clock + 60 * MINUTE),
      };
    },
    now: () => clock,
  });
  return {
    provider,
    assumed,
    advance(ms: number) {
      clock += ms;
    },
  };
}

describe("metadataIdToken", () => {
  it("asks the metadata server for a full ID token for the STS audience", async () => {
    const calls: { url: string; headers: Record<string, string> }[] = [];
    const fetchFn: FetchLike = async (url, init) => {
      calls.push({ url, headers: init.headers });
      return { ok: true, status: 200, text: async () => "eyJ.token" };
    };
    expect(await metadataIdToken(fetchFn)).toBe("eyJ.token");
    expect(calls).toEqual([
      {
        url: `http://metadata.google.internal/computeMetadata/v1/instance/service-accounts/default/identity?audience=${encodeURIComponent(ID_TOKEN_AUDIENCE)}&format=full`,
        headers: { "Metadata-Flavor": "Google" },
      },
    ]);
  });

  it("throws on an error answer", async () => {
    const fetchFn: FetchLike = async () => ({
      ok: false,
      status: 503,
      text: async () => "busy",
    });
    await expect(metadataIdToken(fetchFn)).rejects.toThrow("503");
  });
});

describe("webIdentityCredentials", () => {
  it("keeps credentials until 5 minutes before they expire, then trades a fresh token", async () => {
    const fake = fakeProvider();
    expect((await fake.provider()).accessKeyId).toBe("id-token-1");
    fake.advance(54 * MINUTE);
    expect((await fake.provider()).accessKeyId).toBe("id-token-1");
    fake.advance(2 * MINUTE);
    expect((await fake.provider()).accessKeyId).toBe("id-token-2");
    expect(fake.assumed).toEqual(["token-1", "token-2"]);
  });

  it("shares one fetch between concurrent callers", async () => {
    const fake = fakeProvider();
    const [first, second] = await Promise.all([
      fake.provider(),
      fake.provider(),
    ]);
    expect(first).toBe(second);
    expect(fake.assumed).toEqual(["token-1"]);
  });

  it("refetches whenever the credentials carry no expiry", async () => {
    let tokens = 0;
    const provider = webIdentityCredentials({
      idToken: async () => `token-${++tokens}`,
      assumeRole: async (token) => ({
        accessKeyId: token,
        secretAccessKey: "secret",
      }),
      now: () => 0,
    });
    await provider();
    expect((await provider()).accessKeyId).toBe("token-2");
  });

  it("blocks on setup when STS refuses the role, and tries again on the next call", async () => {
    let refuse = true;
    const fake = fakeProvider({
      fail: () => (refuse ? stsError("AccessDenied") : undefined),
    });
    const error = await fake.provider().catch((caught: unknown) => caught);
    expect(error).toBeInstanceOf(SesError);
    expect(error).toMatchObject({
      setup: true,
      outcome: "refused",
      permanent: false,
    });
    refuse = false;
    expect((await fake.provider()).accessKeyId).toBe("id-token-2");
  });

  it("retries when the metadata server can't be reached", async () => {
    const provider = webIdentityCredentials({
      idToken: () => Promise.reject(new TypeError("fetch failed")),
      assumeRole: () => Promise.reject(new Error("not called")),
      now: () => 0,
    });
    const error = await provider().catch((caught: unknown) => caught);
    expect(error).toMatchObject({
      setup: false,
      outcome: "refused",
      permanent: false,
      rateLimited: false,
    });
  });
});

describe("credentialErrorOf", () => {
  it.each([
    "AccessDenied",
    "InvalidIdentityToken",
    "IDPRejectedClaim",
    "RegionDisabledException",
  ])("treats %s as setup", (code) => {
    expect(credentialErrorOf(stsError(code)).setup).toBe(true);
  });

  it.each(["IDPCommunicationError", "ExpiredTokenException", "Throttling"])(
    "retries %s, never as permanent though STS answered 400",
    (code) => {
      expect(credentialErrorOf(stsError(code))).toMatchObject({
        setup: false,
        permanent: false,
        outcome: "refused",
      });
    },
  );

  it("reads the code from the name when there is no Code", () => {
    const error = Object.assign(new Error("no"), {
      name: "InvalidIdentityToken",
    });
    expect(credentialErrorOf(error).setup).toBe(true);
  });
});

describe("withCredentials", () => {
  const envelope = {
    from: "a@hafa.cc",
    to: ["b@example.com"],
    cc: [],
    bcc: [],
  };

  it("reports a refused role as setup without calling SES", async () => {
    const fake = fakeProvider({ fail: () => stsError("AccessDenied") });
    let sent = 0;
    const sender = sesSender(
      withCredentials(fake.provider, {
        async sendEmail() {
          sent++;
          return { MessageId: "id" };
        },
      }),
      "us-east-2",
    );
    const error = await sender
      .send(envelope, Buffer.from("x"))
      .catch((caught: unknown) => caught);
    expect(error).toMatchObject({ setup: true, outcome: "refused" });
    expect(sent).toBe(0);
  });

  it("sends once credentials are in hand", async () => {
    const fake = fakeProvider();
    const sender = sesSender(
      withCredentials(fake.provider, {
        sendEmail: async () => ({ MessageId: "0103abc" }),
      }),
      "us-east-2",
    );
    expect(await sender.send(envelope, Buffer.from("x"))).toEqual({
      messageIdHeader: "<0103abc@us-east-2.amazonses.com>",
    });
    expect(fake.assumed).toEqual(["token-1"]);
  });
});
