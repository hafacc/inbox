import {
  onAuthStateChanged,
  onIdTokenChanged,
  signInWithCredential,
  signOut,
  type User,
} from "firebase/auth";
import { httpsCallable } from "firebase/functions";
import { createContext } from "svelte";
import { clearDeviceData } from "./device-data";
import { auth, functions, usesEmulators } from "./firebase";
import { hasPlaceholders } from "./firebase-config";
import { isUnreachableCall, UnreachableError } from "./gmail/request";
import { googleCredential, parseSignInResult } from "./google-credential";
import { requestAuthCode, SignInCanceled } from "./google-identity";
import { type AccessToken, TokenCache } from "./token-cache";

const LINKED_KEY = "inbox:linked";
const EMAIL_KEY = "inbox:email";
// Shown when Google must ask for consent again before the server can keep the account linked.
const CONSENT_AGAIN =
  "Google needs you to allow access once more. Click Sign in with Google again.";

type SignInRequest = { code: string; redirectUri: "postmessage" };

/** Gmail access is gone (revoked, or the stored grant lost); the user has to sign in again. */
export class ReauthNeeded extends Error {}

function isReauth(error: unknown): boolean {
  const { code, message } = error as { code?: string; message?: string };
  return code === "functions/failed-precondition" && message === "reauth";
}

/** Whether the app is signed in, and the sign-in and Gmail token plumbing. */
export class AuthState {
  /** Whether Firebase has said who is signed in yet. */
  status = $state<"loading" | "signedOut" | "signedIn">("loading");
  /** The Firebase user. */
  user = $state.raw<User | null>(null);
  /** The linked Gmail address. */
  email = $state("");
  /**
   * Whether the ID token carries the custom claim `admin: true`, read on sign-in and each token
   * refresh; null while signed out or not read yet. A failed read keeps the last value.
   */
  admin = $state<boolean | null>(null);
  // The user `admin` was read for.
  #claimsUid: string | null = null;
  /** Whether a sign-in is under way. */
  busy = $state(false);
  /** What went wrong with the last sign-in, for the sign-in page. */
  error = $state<string | null>(null);
  /** Gmail access tokens from the `gmailToken` function. */
  readonly tokens = new TokenCache(() => this.#fetchToken());
  // What the signed-in app clears before a forced sign-out.
  #forcedSignOutHandler: (() => Promise<void>) | null = null;
  #reauthing: Promise<void> | null = null;

  constructor() {
    $effect(() =>
      onAuthStateChanged(auth(), (user) => {
        this.user = user;
        this.email = user
          ? (user.email ?? localStorage.getItem(EMAIL_KEY) ?? "")
          : "";
        this.status = user ? "signedIn" : "signedOut";
        if (!user) this.tokens.accountChanged();
      }),
    );
    $effect(() =>
      onIdTokenChanged(auth(), (user) => {
        void this.#readClaims(user);
      }),
    );
  }

  // A claims read that fails keeps what was known for this user, else leaves it unknown; the next
  // token change reads again.
  async #readClaims(user: User | null): Promise<void> {
    if (user?.uid !== this.#claimsUid) {
      this.#claimsUid = user?.uid ?? null;
      this.admin = null;
    }
    if (user === null) return;
    try {
      const admin = (await user.getIdTokenResult()).claims.admin === true;
      if (auth().currentUser?.uid === user.uid) this.admin = admin;
    } catch (error) {
      console.error("reading the sign-in's claims failed", error);
    }
  }

  async #fetchToken(): Promise<AccessToken> {
    const call = httpsCallable<undefined, AccessToken>(
      functions(),
      "gmailToken",
    );
    try {
      const { data } = await call();
      return data;
    } catch (error) {
      if (isReauth(error)) {
        await this.reauth();
        throw new ReauthNeeded();
      } else if (isUnreachableCall(error)) {
        throw new UnreachableError(error);
      } else {
        throw error;
      }
    }
  }

  async #link(consent: boolean): Promise<void> {
    const code = await requestAuthCode(consent);
    const call = httpsCallable<SignInRequest, unknown>(functions(), "signIn");
    const result = parseSignInResult(
      (await call({ code, redirectUri: "postmessage" })).data,
    );
    localStorage.setItem(EMAIL_KEY, result.email);
    localStorage.setItem(LINKED_KEY, "1");
    this.email = result.email;
    await signInWithCredential(auth(), googleCredential(result));
  }

  /** Google's code popup, then the `signIn` function, then Firebase's Google sign-in with the tokens it returns. */
  signIn = async (): Promise<void> => {
    if (hasPlaceholders() && !usesEmulators()) {
      this.error =
        "This build has no Firebase project yet. Fill in web/src/lib/firebase-config.ts.";
      return;
    }
    this.busy = true;
    this.error = null;
    try {
      const firstLink = localStorage.getItem(LINKED_KEY) !== "1";
      try {
        await this.#link(firstLink);
      } catch (error) {
        // Google only hands out a refresh token on the consent screen, and a second popup after
        // the round trip would be blocked, so the next click asks for consent.
        if (!firstLink && isReauth(error)) {
          localStorage.removeItem(LINKED_KEY);
          this.error = CONSENT_AGAIN;
          return;
        } else throw error;
      }
    } catch (error) {
      if (!(error instanceof SignInCanceled)) {
        console.error(error);
        this.error = "Sign-in didn't finish. Try again.";
      }
    } finally {
      this.busy = false;
    }
  };

  /** Sign out of Firebase; the caller clears the device's mail cache. */
  signOut = async (): Promise<void> => {
    this.tokens.accountChanged();
    await signOut(auth());
  };

  /**
   * Sign out as Settings does: `dropPushToken` for this browser, then Firebase, then clear the
   * device but for the theme and the app's offline copy.
   */
  signOutAndClear = async (
    dropPushToken: () => Promise<unknown>,
  ): Promise<void> => {
    await dropPushToken().catch((error) =>
      console.error("notification sign-out failed", error),
    );
    await this.signOut();
    await clearDeviceData("signOut");
  };

  /** Delete the account and everything the server keeps for it (the `deleteAccount` function). */
  deleteAccount = async (): Promise<void> => {
    const call = httpsCallable<undefined, { deleted: boolean }>(
      functions(),
      "deleteAccount",
    );
    await call();
    this.tokens.accountChanged();
  };

  /**
   * Run `handler` before a sign-out forced by lost Gmail access, to clear the signed-in account
   * from the device; returns the function that stops it.
   */
  onForcedSignOut(handler: () => Promise<void>): () => void {
    this.#forcedSignOutHandler = handler;
    return () => {
      if (this.#forcedSignOutHandler === handler) {
        this.#forcedSignOutHandler = null;
      }
    };
  }

  /**
   * Gmail access was lost: clear the account from the device as on a sign-out, keeping only its
   * unsent work for the next sign-in, sign out, and ask for consent again next time.
   */
  reauth = (): Promise<void> => {
    this.#reauthing ??= this.#forcedSignOut().finally(() => {
      this.#reauthing = null;
    });
    return this.#reauthing;
  };

  async #forcedSignOut(): Promise<void> {
    const handler = this.#forcedSignOutHandler;
    if (handler !== null) {
      await handler().catch((error) =>
        console.error("clearing the account failed", error),
      );
    }
    this.tokens.accountChanged();
    await signOut(auth());
    await clearDeviceData("forcedSignOut");
    // Cleared with the rest; consent is asked again on the next sign-in.
    localStorage.removeItem(LINKED_KEY);
    this.error = "Gmail access ended. Sign in again to reconnect.";
  }
}

/** Context accessors for the one AuthState. */
export const [getAuthState, setAuthState] = createContext<AuthState>();
