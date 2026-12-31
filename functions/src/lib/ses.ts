import type {
  SendEmailCommandInput,
  SendEmailCommandOutput,
} from "@aws-sdk/client-sesv2";

/** Who a message goes to, by the header each address came from, and who it is from. */
export interface SendEnvelope {
  /** the sender address */
  from: string;
  /** `To` addresses */
  to: string[];
  /** `Cc` addresses not already in `to` */
  cc: string[];
  /** `Bcc` addresses not already in `to` or `cc` */
  bcc: string[];
}

/**
 * A failure handing a message to Amazon SES. `outcome` is `refused` when nothing went (SES answered
 * with a client error, or the request never reached it) and `unknown` when SES may have taken it;
 * `permanent` marks a refusal retrying won't fix; `setup` marks one only the server's owner can fix
 * (credentials, a paused account, the sandbox, an unverified domain).
 */
export class SesError extends Error {
  /** whether SES's answer is known */
  readonly outcome: "refused" | "unknown";
  /** whether retrying is pointless */
  readonly permanent: boolean;
  /** whether it is a rate or quota limit */
  readonly rateLimited: boolean;
  /** whether only fixing the server's SES setup cures it */
  readonly setup: boolean;

  /** Create an SES error */
  constructor(
    message: string,
    options: {
      outcome?: "refused" | "unknown";
      permanent?: boolean;
      rateLimited?: boolean;
      setup?: boolean;
    } = {},
  ) {
    super(message);
    this.name = "SesError";
    this.outcome = options.outcome ?? "refused";
    this.permanent = options.permanent ?? false;
    this.rateLimited = options.rateLimited ?? false;
    this.setup = options.setup ?? false;
  }
}

/** Error names that mean the server's credentials or the account's SES setup are wrong. */
const SETUP_ERRORS = new Set([
  "AccessDenied",
  "AccessDeniedException",
  "AccountSuspendedException",
  "CredentialsProviderError",
  "ExpiredTokenException",
  "InvalidClientTokenId",
  "InvalidSignatureException",
  "MailFromDomainNotVerifiedException",
  "MissingAuthenticationToken",
  "NotFoundException",
  "SendingPausedException",
  "SignatureDoesNotMatch",
  "UnrecognizedClientException",
]);

/** Error names of rate and quota limits. */
const RATE_ERRORS = new Set([
  "LimitExceededException",
  "Throttling",
  "ThrottlingException",
  "TooManyRequestsException",
]);

/** Network error codes raised before any of the request could reach SES. */
const NOT_CONNECTED = new Set([
  "ECONNREFUSED",
  "EAI_AGAIN",
  "EHOSTUNREACH",
  "ENETUNREACH",
  "ENOTFOUND",
]);

/**
 * Classify an AWS SDK error from `SendEmail`. A 4xx answer means SES took nothing: a setup problem,
 * a rate limit, or a refusal of this message (`MessageRejected`, `BadRequestException`), where the
 * sandbox's "Email address is not verified" counts as setup. A network failure before connecting
 * sent nothing either. Anything else (a 5xx, a timeout, a dropped connection) may have been
 * accepted, so its outcome is unknown.
 */
export function sesErrorOf(error: unknown): SesError {
  if (error instanceof SesError) return error;
  const { name, message, code, $metadata } = error as {
    name?: string;
    message?: string;
    code?: string;
    $metadata?: { httpStatusCode?: number };
  };
  const text = message ?? String(error);
  const status = $metadata?.httpStatusCode;
  if (
    SETUP_ERRORS.has(name ?? "") ||
    (name === "MessageRejected" && /not verified/i.test(text))
  ) {
    return new SesError(text, { setup: true });
  }
  if (
    RATE_ERRORS.has(name ?? "") ||
    status === 429 ||
    /throttl|rate exceeded|quota/i.test(text)
  ) {
    return new SesError(text, { rateLimited: true });
  }
  if (status !== undefined && status >= 400 && status < 500) {
    return new SesError(text, { permanent: true });
  }
  if (status === undefined && NOT_CONNECTED.has(code ?? "")) {
    return new SesError(text);
  }
  return new SesError(text, { outcome: "unknown" });
}

/**
 * The `Message-ID` header SES writes for the id `SendEmail` returned. SES replaces any
 * `Message-ID` a raw message carries with its own; its docs don't give the format, but the id is
 * the returned one on `email.amazonses.com` in us-east-1 and on `{region}.amazonses.com` elsewhere.
 */
export function sesMessageIdHeader(messageId: string, region: string): string {
  const host =
    region === "us-east-1" ? "email.amazonses.com" : `${region}.amazonses.com`;
  return `<${messageId}@${host}>`;
}

/** The one Amazon SES call the server makes, so tests can stand in for the SDK. */
export interface SesClient {
  /** SESv2 `SendEmail` */
  sendEmail(
    input: SendEmailCommandInput,
  ): Promise<Pick<SendEmailCommandOutput, "MessageId">>;
}

/** Hands finished messages to Amazon SES. */
export interface SesSender {
  /**
   * Send `message` byte for byte to the envelope's recipients; resolves with the `Message-ID`
   * header SES gave it. Throws an `SesError`.
   */
  send(
    envelope: SendEnvelope,
    message: Buffer,
  ): Promise<{ messageIdHeader: string }>;
}

/**
 * An `SesSender` on `client`: raw content (SES adds only its DKIM signature, `Message-ID` and
 * `Date`), the envelope as explicit destinations so `Bcc` goes without being in the bytes, and no
 * configuration set, so nothing adds tracking.
 */
export function sesSender(client: SesClient, region: string): SesSender {
  return {
    async send(envelope, message) {
      const nonEmpty = (addresses: string[]) =>
        addresses.length === 0 ? undefined : addresses;
      let output: Pick<SendEmailCommandOutput, "MessageId">;
      try {
        output = await client.sendEmail({
          FromEmailAddress: envelope.from,
          Destination: {
            ToAddresses: nonEmpty(envelope.to),
            CcAddresses: nonEmpty(envelope.cc),
            BccAddresses: nonEmpty(envelope.bcc),
          },
          Content: { Raw: { Data: message } },
        });
      } catch (error) {
        throw sesErrorOf(error);
      }
      if (output.MessageId === undefined || output.MessageId === "") {
        throw new SesError("Amazon SES returned no message id", {
          outcome: "unknown",
        });
      }
      return { messageIdHeader: sesMessageIdHeader(output.MessageId, region) };
    },
  };
}
