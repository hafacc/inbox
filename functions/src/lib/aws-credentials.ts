import { type SesClient, SesError } from "./ses.js";

/**
 * Audience of the Google ID token the server trades for AWS credentials. AWS matches the role's
 * `accounts.google.com:aud` condition against the token's `azp` (the service account's unique id),
 * not its `aud`, so any value works; this one names who reads the token.
 */
export const ID_TOKEN_AUDIENCE = "sts.amazonaws.com";

/** Name of the role session, shown in AWS CloudTrail. */
export const ROLE_SESSION_NAME = "inbox-functions";

/** How long before they expire credentials are fetched again. */
const REFRESH_MARGIN_MS = 5 * 60 * 1000;

/** Temporary AWS credentials, shaped as the AWS SDK takes them. */
export interface AwsCredentials {
  /** access key id */
  accessKeyId: string;
  /** secret access key */
  secretAccessKey: string;
  /** session token */
  sessionToken?: string;
  /** when they stop working */
  expiration?: Date;
}

/** `fetch`, narrowed to what reading the metadata server needs. */
export type FetchLike = (
  url: string,
  init: { headers: Record<string, string> },
) => Promise<{ ok: boolean; status: number; text(): Promise<string> }>;

/**
 * Fetch a Google ID token for the service account the function runs as, from the metadata server.
 * `format=full` adds the project and instance claims; AWS ignores them.
 */
export async function metadataIdToken(
  fetchFn: FetchLike = fetch,
  audience: string = ID_TOKEN_AUDIENCE,
): Promise<string> {
  const url =
    "http://metadata.google.internal/computeMetadata/v1/instance/service-accounts/default/identity" +
    `?audience=${encodeURIComponent(audience)}&format=full`;
  const response = await fetchFn(url, {
    headers: { "Metadata-Flavor": "Google" },
  });
  const body = await response.text();
  if (!response.ok || body === "") {
    throw new Error(
      `metadata server answered ${response.status} for an ID token`,
    );
  } else {
    return body;
  }
}

/** STS error names that only fixing the AWS role or account cures. */
const SETUP_ERRORS = new Set([
  "AccessDenied",
  "IDPRejectedClaim",
  "InvalidIdentityToken",
  "MalformedPolicyDocument",
  "PackedPolicyTooLarge",
  "RegionDisabledException",
]);

/**
 * Classify a failure getting credentials. Nothing reached SES, so it is always `refused`: a setup
 * problem when STS refuses the role (the trust policy doesn't match, the provider or role is
 * missing), else worth retrying (the metadata server, an STS outage or `IDPCommunicationError`).
 */
export function credentialErrorOf(error: unknown): SesError {
  if (error instanceof SesError) return error;
  const { name, Code, message } = error as {
    name?: string;
    Code?: string;
    message?: string;
  };
  const text = `couldn't get AWS credentials: ${message ?? String(error)}`;
  return SETUP_ERRORS.has(Code ?? name ?? "")
    ? new SesError(text, { setup: true })
    : new SesError(text);
}

/**
 * A credential provider that trades a fresh Google ID token for AWS credentials
 * (`AssumeRoleWithWebIdentity`), keeps them until 5 minutes before they expire, shares one fetch
 * between concurrent callers and throws an `SesError` (see {@link credentialErrorOf}). A failure
 * isn't kept, so the next call tries again.
 */
export function webIdentityCredentials(options: {
  /** fetches a Google ID token */
  idToken: () => Promise<string>;
  /** trades an ID token for credentials */
  assumeRole: (webIdentityToken: string) => Promise<AwsCredentials>;
  /** the clock, in epoch ms */
  now: () => number;
}): () => Promise<AwsCredentials> {
  const { idToken, assumeRole, now } = options;
  let current: AwsCredentials | undefined;
  let pending: Promise<AwsCredentials> | undefined;
  const fresh = (credentials: AwsCredentials) =>
    credentials.expiration !== undefined &&
    credentials.expiration.getTime() - REFRESH_MARGIN_MS > now();
  return () => {
    if (current !== undefined && fresh(current)) {
      return Promise.resolve(current);
    } else {
      pending ??= (async () => {
        try {
          current = await assumeRole(await idToken());
          return current;
        } catch (error) {
          current = undefined;
          throw credentialErrorOf(error);
        } finally {
          pending = undefined;
        }
      })();
      return pending;
    }
  };
}

/**
 * `client`, getting credentials before each send, so their failures (which never reach SES) are
 * told apart from SES's own.
 */
export function withCredentials(
  credentials: () => Promise<AwsCredentials>,
  client: SesClient,
): SesClient {
  return {
    async sendEmail(input) {
      await credentials();
      return client.sendEmail(input);
    },
  };
}
