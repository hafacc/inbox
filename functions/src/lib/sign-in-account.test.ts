import { beforeEach, describe, expect, it } from "bun:test";
import { FirebaseAuthError } from "firebase-admin/auth";
import type { GoogleIdentity } from "./identity.js";
import {
  type AuthAccounts,
  type AuthProfile,
  findAccount,
  isAlreadyLinked,
  LinkedElsewhere,
  type SignInProfile,
  saveAccount,
} from "./sign-in-account.js";

// The error firebase-admin throws when Identity Toolkit refuses a call with `code`, built by
// firebase-admin itself from the code and the HTTP response, as in production.
function serverError(code: string): Error {
  const body = { error: { code: 400, message: code, errors: [] } };
  const response = {
    status: 400,
    headers: {},
    data: body,
    text: JSON.stringify(body),
    isJson: () => true,
  };
  const build = FirebaseAuthError as unknown as {
    fromServerError(
      serverErrorCode: string,
      message: undefined,
      serverError: unknown,
    ): Error;
  };
  return build.fromServerError(code, undefined, { response });
}

const SUB = "1234567890";
const GOOGLE_UID = `google:${SUB}`;
const LATR_UID = "Xq3latrRandomUid";

const identity: GoogleIdentity = {
  sub: SUB,
  email: "someone@gmail.example.com",
  displayName: "Some One",
  photoUrl: "https://lh3.googleusercontent.com/a/photo",
};

class MemoryAccounts implements AuthAccounts {
  profiles = new Map<string, AuthProfile & { email?: string }>();
  links = new Map<string, { uid: string; email: string }>();
  calls: string[] = [];
  linkError: Error | undefined;

  async linkedToGoogle(sub: string) {
    const link = this.links.get(sub);
    const profile = link && this.profiles.get(link.uid);
    return link && profile ? { uid: link.uid, profile } : undefined;
  }
  async find(uid: string) {
    return this.profiles.get(uid);
  }
  async create(uid: string, profile: SignInProfile) {
    this.calls.push(`create ${uid}`);
    this.profiles.set(uid, profile);
  }
  async update(uid: string, profile: SignInProfile) {
    this.calls.push(`update ${uid}`);
    this.profiles.set(uid, profile);
  }
  async linkGoogle(uid: string, sub: string, email: string) {
    this.calls.push(`link ${uid}`);
    if (this.linkError !== undefined) throw this.linkError;
    this.links.set(sub, { uid, email });
  }
}

async function signIn(accounts: MemoryAccounts) {
  const found = await findAccount(accounts, identity.sub);
  const profile = await saveAccount(accounts, found, identity);
  return { uid: found.uid, profile };
}

describe("sign-in account", () => {
  let accounts: MemoryAccounts;

  beforeEach(() => {
    accounts = new MemoryAccounts();
  });

  it("uses the account linked to the Google account without linking again", async () => {
    accounts.profiles.set(LATR_UID, {
      displayName: "Latr Name",
      photoUrl: undefined,
    });
    accounts.links.set(SUB, { uid: LATR_UID, email: "old@gmail.example.com" });

    const { uid } = await signIn(accounts);

    expect(uid).toBe(LATR_UID);
    expect(accounts.calls).toEqual([`update ${LATR_UID}`]);
    expect(accounts.profiles.get(LATR_UID)?.email).toBe(identity.email);
    expect(accounts.links.get(SUB)?.email).toBe("old@gmail.example.com");
    expect(accounts.profiles.has(GOOGLE_UID)).toBe(false);
  });

  it("keeps the linked account's name when Google sends none", async () => {
    accounts.profiles.set(LATR_UID, {
      displayName: "Latr Name",
      photoUrl: "https://example.com/latr.png",
    });
    accounts.links.set(SUB, { uid: LATR_UID, email: identity.email });

    const found = await findAccount(accounts, SUB);
    const profile = await saveAccount(accounts, found, {
      ...identity,
      displayName: undefined,
      photoUrl: undefined,
    });

    expect(profile.displayName).toBe("Latr Name");
    expect(profile.photoUrl).toBe("https://example.com/latr.png");
  });

  it("creates a new account and then links it", async () => {
    const { uid, profile } = await signIn(accounts);

    expect(uid).toBe(GOOGLE_UID);
    expect(accounts.calls).toEqual([
      `create ${GOOGLE_UID}`,
      `link ${GOOGLE_UID}`,
    ]);
    expect(accounts.links.get(SUB)).toEqual({
      uid: GOOGLE_UID,
      email: identity.email,
    });
    expect(profile.displayName).toBe("Some One");
  });

  it("links an existing account that isn't linked yet", async () => {
    accounts.profiles.set(GOOGLE_UID, {
      displayName: "Old Name",
      photoUrl: undefined,
    });

    const { uid, profile } = await signIn(accounts);

    expect(uid).toBe(GOOGLE_UID);
    expect(accounts.calls).toEqual([
      `update ${GOOGLE_UID}`,
      `link ${GOOGLE_UID}`,
    ]);
    expect(accounts.links.get(SUB)?.uid).toBe(GOOGLE_UID);
    expect(profile.displayName).toBe("Some One");
  });

  it("fails when the Google account was linked elsewhere meanwhile", async () => {
    accounts.linkError = serverError("FEDERATED_USER_ID_ALREADY_LINKED");

    await expect(signIn(accounts)).rejects.toBeInstanceOf(LinkedElsewhere);
  });

  it("fails on any other link error", async () => {
    accounts.linkError = new Error("quota exceeded");

    await expect(signIn(accounts)).rejects.toThrow("quota exceeded");
  });
});

describe("isAlreadyLinked", () => {
  it("finds the code in the response firebase-admin keeps", () => {
    const linked = serverError("FEDERATED_USER_ID_ALREADY_LINKED");
    expect(linked.message).not.toContain("FEDERATED_USER_ID_ALREADY_LINKED");
    expect(isAlreadyLinked(linked)).toBe(true);
    expect(isAlreadyLinked({ cause: linked.cause })).toBe(true);
    expect(isAlreadyLinked(serverError("USER_NOT_FOUND"))).toBe(false);
  });

  it("finds the code in a Firebase message", () => {
    expect(
      isAlreadyLinked(new Error("...FEDERATED_USER_ID_ALREADY_LINKED...")),
    ).toBe(true);
    expect(isAlreadyLinked(new Error("USER_NOT_FOUND"))).toBe(false);
  });
});
