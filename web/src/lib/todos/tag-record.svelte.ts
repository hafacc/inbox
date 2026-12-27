import { recordTags, type TagRecord, withTagRecord } from "@inbox/shared/todos";
import { deleteField, doc, type Firestore, setDoc } from "firebase/firestore";
import { type FirestoreWatch, watchFirestore } from "../firestore-watch";

/** give the firestore path of the record of when each tag or label was last used: `users/{uid}/meta/tagUses`. */
export function tagRecordPath(uid: string): [string, ...string[]] {
  return ["users", uid, "meta", "tagUses"];
}

/** read the record a `meta/tagUses` doc holds; entries that aren't a key and a time are skipped. */
export function readTagRecord(data: unknown): TagRecord {
  const uses = (data as { uses?: unknown } | undefined)?.uses;
  if (typeof uses !== "object" || uses === null) {
    return {};
  } else {
    return Object.fromEntries(
      Object.entries(uses).filter(
        (entry): entry is [string, number] =>
          typeof entry[1] === "number" && Number.isFinite(entry[1]),
      ),
    );
  }
}

/**
 * when the user last typed or applied each tag or label, synced across devices, for ranking tag
 * suggestions. Each use is written at once as a merge, so devices recording at once keep both.
 */
export class TagRecordStore {
  /** the record as this device has it, its own uses shown before Firestore confirms them. */
  record = $state.raw<TagRecord>({});
  #db: Firestore;
  #path: [string, ...string[]];
  #watch: FirestoreWatch;

  constructor(database: Firestore, uid: string) {
    this.#db = database;
    this.#path = tagRecordPath(uid);
    this.#watch = watchFirestore(
      this.#ref(),
      (snapshot) => {
        this.record = readTagRecord(snapshot.data());
      },
      "tag uses",
    );
  }

  #ref() {
    const [first, ...rest] = this.#path;
    return doc(this.#db, first, ...rest);
  }

  /** record that the user typed or applied the tags or labels `names` (as tags or label names) now. */
  use(names: readonly string[]): void {
    const change = recordTags(this.record, names);
    if (change.set.length === 0) return;
    const now = Date.now();
    this.record = withTagRecord(this.record, change, now);
    const uses: Record<string, unknown> = {};
    for (const key of change.drop) uses[key] = deleteField();
    for (const key of change.set) uses[key] = now;
    void setDoc(this.#ref(), { uses }, { merge: true }).catch((error) =>
      console.error("tag use write failed", error),
    );
  }

  /** stop following the record. */
  dispose(): void {
    this.#watch.stop();
  }
}
