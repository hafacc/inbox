import { auth } from "./admin.js";
import type { AuthAccounts } from "./lib/sign-in-account.js";

/** Firebase Auth's accounts through the Admin SDK, as `signIn` finds, writes and links them. */
export const firebaseAccounts: AuthAccounts = {
  async linkedToGoogle(sub) {
    try {
      const user = await auth.getUserByProviderUid("google.com", sub);
      return {
        uid: user.uid,
        profile: { displayName: user.displayName, photoUrl: user.photoURL },
      };
    } catch (error) {
      if (isUserNotFound(error)) return undefined;
      throw error;
    }
  },
  async find(uid) {
    try {
      const user = await auth.getUser(uid);
      return { displayName: user.displayName, photoUrl: user.photoURL };
    } catch (error) {
      if (isUserNotFound(error)) return undefined;
      throw error;
    }
  },
  async create(uid, profile) {
    await auth.createUser({
      uid,
      email: profile.email,
      emailVerified: true,
      displayName: profile.displayName,
      photoURL: profile.photoUrl,
    });
  },
  async update(uid, profile) {
    await auth.updateUser(uid, {
      email: profile.email,
      emailVerified: true,
      displayName: profile.displayName ?? null,
      photoURL: profile.photoUrl ?? null,
    });
  },
  async linkGoogle(uid, sub, email) {
    // A separate update: createUser ignores `providerToLink`.
    await auth.updateUser(uid, {
      providerToLink: { providerId: "google.com", uid: sub, email },
    });
  },
};

function isUserNotFound(error: unknown): boolean {
  return (error as { code?: unknown }).code === "auth/user-not-found";
}
