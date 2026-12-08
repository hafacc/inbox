import { type GoogleIdentity, uidForGoogleSub } from "./identity.js";
import { messageOf } from "./util.js";

/** A Firebase Auth account's profile as sign-in reads it. */
export interface AuthProfile {
  /** display name, if set */
  displayName: string | undefined;
  /** profile photo URL, if set */
  photoUrl: string | undefined;
}

/** The profile sign-in writes to the account and the user's doc. */
export interface SignInProfile extends AuthProfile {
  /** the Google account's email address */
  email: string;
}

/** Firebase Auth's accounts, as sign-in finds, writes and links them. */
export interface AuthAccounts {
  /** The account linked to this Google account id, which latr's Google sign-in reaches, if any. */
  linkedToGoogle(
    sub: string,
  ): Promise<{ uid: string; profile: AuthProfile } | undefined>;
  /** The account with this uid, if it exists. */
  find(uid: string): Promise<AuthProfile | undefined>;
  /** Create the account with this uid and profile. */
  create(uid: string, profile: SignInProfile): Promise<void>;
  /** Set an existing account's email and profile. */
  update(uid: string, profile: SignInProfile): Promise<void>;
  /** Link the account to the Google account `sub`, so Firebase's Google sign-in reaches it. */
  linkGoogle(uid: string, sub: string, email: string): Promise<void>;
}

/** The account a sign-in uses, found before anything is written. */
export interface FoundAccount {
  /** the account's uid */
  uid: string;
  /** whether the account is already linked to the Google account */
  linked: boolean;
  /** the account's profile, or undefined when it doesn't exist yet */
  existing: AuthProfile | undefined;
}

/**
 * Find the account for a Google account id: the one already linked to it (which may be latr's,
 * with a uid of its own), else `google:<sub>`, which may not exist yet.
 */
export async function findAccount(
  accounts: AuthAccounts,
  sub: string,
): Promise<FoundAccount> {
  const linked = await accounts.linkedToGoogle(sub);
  if (linked !== undefined) {
    return { uid: linked.uid, linked: true, existing: linked.profile };
  } else {
    const uid = uidForGoogleSub(sub);
    return { uid, linked: false, existing: await accounts.find(uid) };
  }
}

/**
 * The Google account was linked to another account after `findAccount` looked, so Firebase's
 * Google sign-in would land there instead of on the account found.
 */
export class LinkedElsewhere extends Error {
  constructor() {
    super("Google account linked to another account");
  }
}

// Identity Toolkit's error code in a firebase-admin error: in the response body it keeps on the
// error, or on its cause. A code firebase-admin doesn't know reaches the message only as "An
// internal error has occurred."
function serverMessages(error: unknown): unknown[] {
  type Body = { error?: { message?: unknown } } | undefined;
  const failed = error as {
    httpResponse?: { data?: unknown };
    cause?: { response?: { data?: unknown } };
  } | null;
  let causeBody: unknown;
  try {
    causeBody = failed?.cause?.response?.data;
  } catch {
    // The cause's body getter throws when the body wasn't JSON.
  }
  return [failed?.httpResponse?.data, causeBody].map(
    (body) => (body as Body)?.error?.message,
  );
}

/** Whether an error is Firebase saying the Google account is already linked to another account. */
export function isAlreadyLinked(error: unknown): boolean {
  return [...serverMessages(error), messageOf(error)].some(
    (message) =>
      typeof message === "string" &&
      message.includes("FEDERATED_USER_ID_ALREADY_LINKED"),
  );
}

/**
 * Write the Google profile to the found account, creating it if needed, and link it to the Google
 * account unless it already is. A name or photo Google left out keeps the account's own. Throws
 * `LinkedElsewhere` when Firebase refuses the link because another account holds it. Returns the
 * profile written.
 */
export async function saveAccount(
  accounts: AuthAccounts,
  found: FoundAccount,
  identity: GoogleIdentity,
): Promise<SignInProfile> {
  const profile: SignInProfile = {
    email: identity.email,
    displayName: identity.displayName ?? found.existing?.displayName,
    photoUrl: identity.photoUrl ?? found.existing?.photoUrl,
  };
  if (found.existing === undefined) {
    await accounts.create(found.uid, profile);
  } else {
    await accounts.update(found.uid, profile);
  }
  // Linking again would rewrite the link's email, so an account already linked is left as is.
  if (!found.linked) {
    try {
      await accounts.linkGoogle(found.uid, identity.sub, identity.email);
    } catch (error) {
      if (isAlreadyLinked(error)) {
        throw new LinkedElsewhere();
      } else {
        throw error;
      }
    }
  }
  return profile;
}
