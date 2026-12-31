import { logger } from "firebase-functions/v2";
import { onDocumentWritten } from "firebase-functions/v2/firestore";
import { nameOf } from "../../shared/src/address-name.js";
import { addressHolder } from "./address-deps.js";
import { auth, db, userDoc } from "./admin.js";
import {
  CLOUDFLARE_ACCOUNT_ID,
  CLOUDFLARE_API_TOKEN,
  CLOUDFLARE_KV_NAMESPACE_ID,
  isStaleEvent,
} from "./config.js";
import {
  type AddressHolder,
  type KeyStore,
  publicationOf,
  reconcileKeys,
  syncUserKey,
  workersKv,
} from "./lib/wkd-keys.js";

/** Workers KV of published keys, or undefined until it is set up; needs `CLOUDFLARE_API_TOKEN`. */
export function keyStore(): KeyStore | undefined {
  const apiToken = CLOUDFLARE_API_TOKEN.value();
  const accountId = CLOUDFLARE_ACCOUNT_ID.value();
  const namespaceId = CLOUDFLARE_KV_NAMESPACE_ID.value();
  if (apiToken === "" || accountId === "" || namespaceId === "") {
    return undefined;
  } else {
    return workersKv({ apiToken, accountId, namespaceId });
  }
}

let reportedUnconfigured = false;

// Firebase Auth reads users 100 at a time.
const AUTH_BATCH = 100;

/** Whether `uid` has the custom claim admin: true; a missing user has none. */
async function isAdmin(uid: string): Promise<boolean> {
  try {
    return (await auth.getUser(uid)).customClaims?.admin === true;
  } catch (error) {
    if ((error as { code?: string }).code === "auth/user-not-found") {
      return false;
    } else {
      throw error;
    }
  }
}

/** The uids among `uids` that have the custom claim admin: true. */
async function adminsAmong(uids: readonly string[]): Promise<Set<string>> {
  const admins = new Set<string>();
  for (let start = 0; start < uids.length; start += AUTH_BATCH) {
    const batch = uids.slice(start, start + AUTH_BATCH).map((uid) => ({ uid }));
    const { users } = await auth.getUsers(batch);
    for (const user of users) {
      if (user.customClaims?.admin === true) admins.add(user.uid);
    }
  }
  return admins;
}

/**
 * A user's doc as the key sync goes by it. Temporary: while encryption is shown to admins alone
 * (design.md, "Encrypted mail"), a user without the claim counts as having no key, so none is
 * published and any published before is removed.
 */
function asPublished(
  data: Record<string, unknown> | undefined,
  admin: boolean,
): Record<string, unknown> | undefined {
  if (admin || data === undefined) {
    return data;
  } else {
    const { pgp: _pgp, ...rest } = data;
    return rest;
  }
}

/** Who holds `name@hafa.cc` as seen from `uid`, given the uid holding `addresses/{name}`. */
async function holderOf(
  uid: string,
  address: string,
  uidHolding: (name: string) => Promise<string | undefined>,
): Promise<AddressHolder> {
  const name = nameOf(address).toLowerCase();
  const holder = name === "" ? undefined : await uidHolding(name);
  if (holder === undefined) {
    return "none";
  } else {
    return holder === uid ? "self" : "other";
  }
}

/** Whether a write left the published address and key as they were. */
function samePublication(
  before: Record<string, unknown> | undefined,
  after: Record<string, unknown> | undefined,
): boolean {
  const old = publicationOf(before);
  const next = publicationOf(after);
  return old?.address === next?.address && old?.publicKey === next?.publicKey;
}

/**
 * Publishes a user's OpenPGP public key for WKD when `users/{uid}.pgp.publicKey`, the address or
 * its setup status changes: the key goes to Workers KV (read by the Key Worker at
 * openpgpkey.hafa.cc) while the user holds an active @hafa.cc address, and is removed when not.
 * For now only users with the admin claim get a key published. Only the public key is ever read.
 * It works from `users/{uid}` as it is now, not the event's copy, and checks `addresses/{name}`
 * before each change, so a retry of an old write can't publish a replaced key or remove the key of
 * whoever holds the address now.
 */
export const publishKey = onDocumentWritten(
  { document: "users/{uid}", secrets: [CLOUDFLARE_API_TOKEN], retry: true },
  async (event) => {
    const change = event.data;
    if (change === undefined || isStaleEvent(event.time)) return;
    const before = change.before.data();
    if (samePublication(before, change.after.data())) return;
    const store = keyStore();
    if (store === undefined) {
      if (!reportedUnconfigured) {
        logger.info("Workers KV isn't set up; keys aren't published");
        reportedUnconfigured = true;
      }
      return;
    }
    const { uid } = event.params;
    const current = asPublished(
      (await userDoc(uid).get()).data(),
      await isAdmin(uid),
    );
    const result = await syncUserKey(store, before, current, (address) =>
      holderOf(uid, address, addressHolder),
    );
    if (result.published.length > 0 || result.removed.length > 0) {
      logger.info("WKD keys updated", { uid, ...result });
    }
  },
);

/**
 * Full sync of published keys, for writes that were missed or made before KV was set up. It
 * follows the same rule as {@link publishKey}: a key is published only while its user holds the
 * address (and, for now, has the admin claim). Run daily by `everyDay`, which declares the
 * `CLOUDFLARE_API_TOKEN` secret.
 */
export async function syncPublishedKeys(): Promise<void> {
  const store = keyStore();
  if (store === undefined) return;
  const [users, claims] = await Promise.all([
    db
      .collection("users")
      .where("addressSetup.status", "==", "active")
      .select("address", "addressSetup.status", "pgp.publicKey")
      .get(),
    db.collection("addresses").select("uid").get(),
  ]);
  const holders = new Map<string, string>();
  for (const claim of claims.docs) {
    const uid: unknown = claim.get("uid");
    if (typeof uid === "string") holders.set(claim.id, uid);
  }
  const admins = await adminsAmong(
    users.docs
      .filter((doc) => doc.get("pgp.publicKey") !== undefined)
      .map((doc) => doc.id),
  );
  const result = await reconcileKeys(
    store,
    users.docs.map((doc) => ({
      uid: doc.id,
      data: asPublished(doc.data(), admins.has(doc.id)) ?? {},
    })),
    (uid, address) => holderOf(uid, address, async (name) => holders.get(name)),
  );
  logger.info("WKD keys synced", {
    published: result.published.length,
    unchanged: result.unchanged,
    removed: result.removed,
  });
}
