import { describe, expect, test } from "bun:test";
import { readFileSync } from "node:fs";
import {
  goneSendDrafts,
  HELD_SEND_STATUS,
  heldSendIds,
  type KeptSendDraft,
  type QueuedSend,
} from "./outbox-held";

type Fixtures = {
  cases: {
    name: string;
    sends: QueuedSend[];
    docIds: string[];
    expect: string[];
  }[];
  status: string;
  gone: {
    name: string;
    drafts: KeptSendDraft[];
    docIds: string[];
    unheard: string[];
    expect: string[];
  }[];
};

const fixtures: Fixtures = JSON.parse(
  readFileSync(
    new URL("../testdata/outbox-held-fixtures.json", import.meta.url),
    "utf8",
  ),
);

describe("heldSendIds (must match Android)", () => {
  for (const fixture of fixtures.cases) {
    test(fixture.name, () => {
      expect(heldSendIds(fixture.sends, fixture.docIds)).toEqual(
        fixture.expect,
      );
    });
  }
});

describe("goneSendDrafts (must match Android and Apple)", () => {
  for (const fixture of fixtures.gone) {
    test(fixture.name, () => {
      expect(
        goneSendDrafts(fixture.drafts, fixture.docIds, fixture.unheard),
      ).toEqual(fixture.expect);
    });
  }
});

test("a held send's status reads the same on both apps", () => {
  expect(HELD_SEND_STATUS).toBe(fixtures.status);
});
