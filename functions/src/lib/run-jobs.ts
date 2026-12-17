import { type Log, messageOf } from "./util.js";

/**
 * Runs every job at once and waits for all of them, so one that throws doesn't stop the rest. Each
 * failure is logged under its job's name; if any failed, it then throws an `AggregateError` naming
 * them, so the run still shows as failed.
 */
export async function runJobs(
  jobs: Record<string, () => Promise<void>>,
  log: Log,
): Promise<void> {
  const entries = Object.entries(jobs);
  const results = await Promise.allSettled(entries.map(([, job]) => job()));
  const failures: { name: string; error: unknown }[] = [];
  for (const [index, result] of results.entries()) {
    if (result.status === "rejected") {
      const [name] = entries[index] ?? [""];
      log.warn("scheduled job failed", {
        job: name,
        message: messageOf(result.reason),
      });
      failures.push({ name, error: result.reason });
    }
  }
  if (failures.length > 0) {
    throw new AggregateError(
      failures.map(({ error }) => error),
      `scheduled jobs failed: ${failures.map(({ name }) => name).join(", ")}`,
    );
  }
}
