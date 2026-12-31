import { describe, expect, test } from "bun:test";
import { readFileSync } from "node:fs";
import { DRAFT_FROM_HEADER, draftFrom, withDraftFrom } from "./draft-from";

type Fixtures = {
  header: string;
  mark: { name: string; mime: string; expect: string }[];
  read: { name: string; from: string; marked: string | null; expect: string }[];
};

const fixtures: Fixtures = JSON.parse(
  readFileSync(
    new URL("../../testdata/draft-from-fixtures.json", import.meta.url),
    "utf8",
  ),
);

test("the header's name", () => {
  expect(DRAFT_FROM_HEADER).toBe(fixtures.header);
});

describe("withDraftFrom (must match Android and iPhone)", () => {
  for (const fixture of fixtures.mark) {
    test(fixture.name, () => {
      expect(withDraftFrom(fixture.mime)).toBe(fixture.expect);
    });
  }
});

describe("draftFrom (must match Android and iPhone)", () => {
  for (const fixture of fixtures.read) {
    test(fixture.name, () => {
      expect(draftFrom(fixture.from, fixture.marked)).toBe(fixture.expect);
    });
  }
});
