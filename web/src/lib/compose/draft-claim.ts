/** where a claimed save comes from once the claim is held. */
export type DraftClaim<Job> = {
  /** the browser's Web Locks, or undefined where there are none (each tab then goes alone). */
  locks: LockManager | undefined;
  /** the lock's name: one per account and draft. */
  name: string;
  /**
   * the save as the device keeps it now, once this tab's own writes to it are done: undefined when
   * none is kept (another tab finished it), null when one is kept that this tab can't read.
   */
  stored: () => Promise<Job | null | undefined>;
};

/**
 * run `work` on a queued draft save while holding this browser's claim on it, so two tabs never
 * save, and so send, the same one. The claim is a Web Lock; once it is held the save is read again
 * from the device, since another tab may have finished it meanwhile (then `work` doesn't run and
 * the result is null) or moved it on (then `work` gets the stored one), and the claim is let go only
 * once this tab's writes to it are done. A save this tab can't read back, or one with no Web Locks
 * to claim it by, goes as it is.
 */
export async function withDraftClaim<Job, Result>(
  claim: DraftClaim<Job>,
  job: Job,
  work: (job: Job) => Promise<Result>,
): Promise<{ result: Result } | null> {
  const claimed = async (): Promise<{ result: Result } | null> => {
    const stored = await claim.stored();
    if (stored === undefined) return null;
    const current =
      stored === null || JSON.stringify(stored) === JSON.stringify(job)
        ? job
        : stored;
    const result = await work(current);
    // let go only once what this tab wrote about it is down, so the next tab reads it.
    await claim.stored();
    return { result };
  };
  return claim.locks === undefined
    ? claimed()
    : claim.locks.request(claim.name, claimed);
}
