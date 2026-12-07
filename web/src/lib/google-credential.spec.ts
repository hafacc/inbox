import { expect, test } from "bun:test";
import { googleCredential, parseSignInResult } from "./google-credential";

test("builds a Google credential from the tokens signIn returns", () => {
  const result = parseSignInResult({
    idToken: "id",
    accessToken: "access",
    email: "someone@example.com",
  });
  const credential = googleCredential(result);
  expect(result.email).toBe("someone@example.com");
  expect([
    credential.providerId,
    credential.idToken,
    credential.accessToken,
  ]).toEqual(["google.com", "id", "access"]);
});

test("leaves the access token out when signIn sent none", () => {
  const credential = googleCredential(parseSignInResult({ idToken: "id" }));
  expect([credential.idToken, credential.accessToken]).toEqual([
    "id",
    undefined,
  ]);
});

test("refuses an answer without an id token", () => {
  expect(() => parseSignInResult({ customToken: "old" })).toThrow(
    "signIn returned no id token",
  );
  expect(() => parseSignInResult(null)).toThrow("signIn returned no id token");
});
