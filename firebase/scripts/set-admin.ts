/**
 * Give an account the Firebase Auth custom claim `admin: true` on `hafa-inbox`, keeping its other
 * claims; prints the claims it has first and changes nothing when it is already an admin. Uses
 * Application Default Credentials (`gcloud auth application-default login`). The claim reaches
 * the apps on the account's next ID token refresh.
 *
 * @example bun set-admin you@example.com
 */
import { applicationDefault, initializeApp } from "firebase-admin/app";
import { getAuth } from "firebase-admin/auth";

const email = process.argv[2];
if (!email) {
  console.error("usage: bun set-admin <email>");
  process.exit(1);
}

initializeApp({ credential: applicationDefault(), projectId: "hafa-inbox" });
const auth = getAuth();
const user = await auth.getUserByEmail(email);
const claims = user.customClaims ?? {};
console.log(`${email} (${user.uid}) has claims ${JSON.stringify(claims)}`);
if (claims.admin === true) {
  console.log("already an admin; nothing changed.");
} else {
  await auth.setCustomUserClaims(user.uid, { ...claims, admin: true });
  console.log("now an admin; it applies on the account's next ID token refresh.");
}
