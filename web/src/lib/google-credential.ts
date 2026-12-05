import { GoogleAuthProvider, type OAuthCredential } from "firebase/auth";

/** What the `signIn` function returns. */
export interface SignInResult {
  /** Google id token, issued to the Web client */
  idToken: string;
  /** Google access token from the same exchange */
  accessToken: string;
  /** Google account email */
  email: string;
}

/** Check the `signIn` function's answer, throwing when it lacks the id token. */
export function parseSignInResult(data: unknown): SignInResult {
  const { idToken, accessToken, email } = (data ?? {}) as Record<
    string,
    unknown
  >;
  if (typeof idToken !== "string" || idToken === "") {
    throw new Error("signIn returned no id token");
  }
  return {
    idToken,
    accessToken: typeof accessToken === "string" ? accessToken : "",
    email: typeof email === "string" ? email : "",
  };
}

/** The Firebase credential for Google's sign-in with the tokens `signIn` returned. */
export function googleCredential(result: SignInResult): OAuthCredential {
  return GoogleAuthProvider.credential(
    result.idToken,
    result.accessToken === "" ? undefined : result.accessToken,
  );
}
