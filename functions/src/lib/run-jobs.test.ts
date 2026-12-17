import { describe, expect, it } from "bun:test";
import { runJobs } from "./run-jobs.js";
import type { Log } from "./util.js";

function recordingLog(): Log & { warnings: Record<string, unknown>[] } {
  const warnings: Record<string, unknown>[] = [];
  return {
    warnings,
    info() {},
    warn(_message, fields) {
      warnings.push(fields ?? {});
    },
  };
}

describe("runJobs", () => {
  it("runs every job and logs nothing when all succeed", async () => {
    const ran: string[] = [];
    const log = recordingLog();
    await runJobs(
      {
        first: async () => {
          ran.push("first");
        },
        second: async () => {
          ran.push("second");
        },
      },
      log,
    );
    expect(ran.sort()).toEqual(["first", "second"]);
    expect(log.warnings).toEqual([]);
  });

  it("finishes the other jobs when one throws, then fails naming it", async () => {
    const ran: string[] = [];
    const log = recordingLog();
    const run = runJobs(
      {
        broken: async () => {
          throw new Error("boom");
        },
        slow: async () => {
          await new Promise((resolve) => setTimeout(resolve, 5));
          ran.push("slow");
        },
      },
      log,
    );
    const error = await run.then(
      () => undefined,
      (thrown: unknown) => thrown,
    );
    expect(error).toBeInstanceOf(AggregateError);
    expect((error as AggregateError).message).toBe(
      "scheduled jobs failed: broken",
    );
    expect((error as AggregateError).errors).toHaveLength(1);
    expect(ran).toEqual(["slow"]);
    expect(log.warnings).toEqual([{ job: "broken", message: "boom" }]);
  });

  it("names every job that failed", async () => {
    const run = runJobs(
      {
        one: async () => {
          throw new Error("a");
        },
        two: async () => {
          throw "b";
        },
      },
      recordingLog(),
    );
    await expect(run).rejects.toThrow("scheduled jobs failed: one, two");
  });
});
