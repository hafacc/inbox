import { expect, test } from "bun:test";
import { withDraftClaim } from "./draft-claim";

type Job = { localId: string; draftId: string | null; version: number };

// web Locks as one browser has them: a request waits for the one before it on the same name.
function fakeLocks(): LockManager {
  const tails = new Map<string, Promise<unknown>>();
  return {
    request: ((name: string, callback: () => Promise<unknown>) => {
      const run = (tails.get(name) ?? Promise.resolve()).then(callback);
      tails.set(
        name,
        run.catch(() => {}),
      );
      return run;
    }) as LockManager["request"],
    query: async () => ({ held: [], pending: [] }),
  };
}

test("two tabs with the same queued send save it once", async () => {
  const locks = fakeLocks();
  const job: Job = { localId: "l1", draftId: null, version: 1 };
  // the device's store, shared by both tabs.
  const kept = new Map<string, Job>([["l1", job]]);
  const saved: string[] = [];
  const tab = (name: string) =>
    withDraftClaim(
      { locks, name: "draft:l1", stored: async () => kept.get("l1") },
      job,
      async () => {
        await new Promise((resolve) => setTimeout(resolve, 5));
        saved.push(name);
        kept.delete("l1");
        return name;
      },
    );
  const [first, second] = await Promise.all([tab("a"), tab("b")]);
  expect(saved).toEqual(["a"]);
  expect(first).toEqual({ result: "a" });
  expect(second).toBeNull();
});

test("a save another tab moved on goes as the store has it", async () => {
  const job: Job = { localId: "l1", draftId: null, version: 1 };
  const moved: Job = { ...job, draftId: "d1" };
  const result = await withDraftClaim(
    { locks: fakeLocks(), name: "draft:l1", stored: async () => moved },
    job,
    async (current) => current,
  );
  expect(result).toEqual({ result: moved });
});

test("the job in hand goes when the store holds the same or can't be read here", async () => {
  const job: Job = { localId: "l1", draftId: null, version: 1 };
  for (const stored of [{ ...job }, null]) {
    const result = await withDraftClaim(
      { locks: fakeLocks(), name: "draft:l1", stored: async () => stored },
      job,
      async (current) => current,
    );
    expect(result?.result).toBe(job);
  }
});

test("without Web Locks the save still goes", async () => {
  const job: Job = { localId: "l1", draftId: null, version: 1 };
  const result = await withDraftClaim(
    { locks: undefined, name: "draft:l1", stored: async () => job },
    job,
    async () => "saved",
  );
  expect(result).toEqual({ result: "saved" });
});
