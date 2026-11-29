import { describe, expect, test } from "bun:test";
import { readFileSync } from "node:fs";
import {
  draftThreadCount,
  type GmailDraftRef,
  type OutboxDraftDoc,
  type OutboxOpening,
  onlyInOutbox,
  outboxDrafts,
  outboxOpening,
  type ScheduledWord,
  type SendingDraft,
  scheduledWord,
} from "./outbox-drafts";

type Fixtures = {
  cases: {
    name: string;
    drafts: GmailDraftRef[];
    docs: OutboxDraftDoc[];
    sending?: SendingDraft[];
    listedFor?: string[];
    labelThreads: number;
    expect: {
      messageIds: string[];
      threadIds: string[];
      count: number;
      sendThreadIds: string[];
      draftIds: Record<string, string>;
      failedThreadIds: string[];
    };
  }[];
  listed: {
    name: string;
    drafts: GmailDraftRef[];
    docs: OutboxDraftDoc[];
    sending?: SendingDraft[];
    listedFor?: string[];
    threadId: string;
    sentOrReceived: number;
    expect: boolean;
  }[];
  opening: {
    name: string;
    status: string;
    sentOrReceived: number;
    expect: OutboxOpening;
  }[];
  word: { name: string; status: string; expect: ScheduledWord }[];
};

function outboxOf(fixture: {
  drafts: GmailDraftRef[];
  docs: OutboxDraftDoc[];
  sending?: SendingDraft[];
  listedFor?: string[];
}) {
  return outboxDrafts(
    fixture.drafts,
    fixture.docs,
    fixture.sending ?? [],
    new Set(fixture.listedFor ?? []),
  );
}

const fixtures: Fixtures = JSON.parse(
  readFileSync(
    new URL("../testdata/outbox-draft-fixtures.json", import.meta.url),
    "utf8",
  ),
);

describe("outboxDrafts (must match Android)", () => {
  for (const fixture of fixtures.cases) {
    test(fixture.name, () => {
      const outbox = outboxOf(fixture);
      expect({
        messageIds: [...outbox.messageIds].sort(),
        threadIds: [...outbox.threadIds].sort(),
        count: draftThreadCount(fixture.labelThreads, outbox),
        sendThreadIds: [...outbox.sendThreadIds].sort(),
        failedThreadIds: [...outbox.failedThreadIds].sort(),
        draftIds: Object.fromEntries(outbox.draftIds),
      }).toEqual(fixture.expect);
    });
  }
});

describe("onlyInOutbox (must match Android)", () => {
  for (const fixture of fixtures.listed) {
    test(fixture.name, () => {
      const outbox = outboxOf(fixture);
      expect(
        onlyInOutbox(fixture.threadId, fixture.sentOrReceived, outbox),
      ).toBe(fixture.expect);
    });
  }
});

describe("outboxOpening (must match Android)", () => {
  for (const fixture of fixtures.opening) {
    test(fixture.name, () => {
      expect(outboxOpening(fixture.status, fixture.sentOrReceived)).toBe(
        fixture.expect,
      );
    });
  }
});

describe("scheduledWord (must match Android)", () => {
  for (const fixture of fixtures.word) {
    test(fixture.name, () => {
      expect(scheduledWord(fixture.status)).toBe(fixture.expect);
    });
  }
});
