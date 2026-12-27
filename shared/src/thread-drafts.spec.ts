import { describe, expect, test } from "bun:test";
import { readFileSync } from "node:fs";
import {
  draftSnippet,
  draftsListShows,
  draftsOpening,
  type GmailThreadMessage,
  type HeldDraftState,
  type HeldDraftsInput,
  hasDraft,
  heldDraftStates,
  type LocalThreadDraft,
  type RowDraftMark,
  rowDraftMark,
  type ThreadEntry,
  threadEntries,
} from "./thread-drafts";

type Fixtures = {
  entries: {
    name: string;
    messages: GmailThreadMessage[];
    local: LocalThreadDraft[];
    outbox?: string[];
    expect: ThreadEntry[];
  }[];
  snippet: { name: string; markdown: string; expect: string }[];
  opening: {
    name: string;
    inDrafts: boolean;
    event: string;
    openBefore: string | null;
    openAfter: string | null;
    expect: string | null;
  }[];
  held: (HeldDraftsInput & { name: string; expect: HeldDraftState[] })[];
  hasDraft: {
    name: string;
    messages: GmailThreadMessage[];
    local: LocalThreadDraft[];
    outbox?: string[];
    expect: boolean;
  }[];
  draftsList: {
    name: string;
    messages: GmailThreadMessage[];
    local: LocalThreadDraft[];
    outbox?: string[];
    expect: boolean;
  }[];
  rowMark: {
    name: string;
    messages: GmailThreadMessage[];
    local: LocalThreadDraft[];
    outbox?: string[];
    scheduled?: boolean;
    failed?: boolean;
    expect: RowDraftMark;
  }[];
};

const fixtures: Fixtures = JSON.parse(
  readFileSync(
    new URL("../testdata/thread-draft-fixtures.json", import.meta.url),
    "utf8",
  ),
);

describe("threadEntries", () => {
  for (const fixture of fixtures.entries) {
    test(fixture.name, () => {
      expect(
        threadEntries(
          fixture.messages,
          fixture.local,
          new Set(fixture.outbox ?? []),
        ),
      ).toEqual(fixture.expect);
    });
  }
});

describe("draftSnippet", () => {
  for (const fixture of fixtures.snippet) {
    test(fixture.name, () => {
      expect(draftSnippet(fixture.markdown)).toBe(fixture.expect);
    });
  }
});

describe("draftsOpening", () => {
  for (const fixture of fixtures.opening) {
    test(fixture.name, () => {
      expect(
        draftsOpening(
          fixture.inDrafts,
          { type: fixture.event },
          fixture.openBefore,
          fixture.openAfter,
        ),
      ).toBe(fixture.expect);
    });
  }
});

describe("heldDraftStates (must match Android)", () => {
  for (const { name, expect: expected, ...input } of fixtures.held) {
    test(name, () => {
      expect(heldDraftStates(input)).toEqual(expected);
    });
  }
});

describe("hasDraft (must match Android)", () => {
  for (const fixture of fixtures.hasDraft) {
    test(fixture.name, () => {
      expect(
        hasDraft(
          fixture.messages,
          fixture.local,
          new Set(fixture.outbox ?? []),
        ),
      ).toBe(fixture.expect);
    });
  }
});

describe("draftsListShows (must match Android)", () => {
  for (const fixture of fixtures.draftsList) {
    test(fixture.name, () => {
      expect(
        draftsListShows(
          fixture.messages,
          fixture.local,
          new Set(fixture.outbox ?? []),
        ),
      ).toBe(fixture.expect);
    });
  }
});

describe("rowDraftMark (must match Android)", () => {
  for (const fixture of fixtures.rowMark) {
    test(fixture.name, () => {
      expect(
        rowDraftMark(
          fixture.messages,
          fixture.local,
          new Set(fixture.outbox ?? []),
          fixture.scheduled ?? false,
          fixture.failed ?? false,
        ),
      ).toBe(fixture.expect);
    });
  }
});
