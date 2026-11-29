import { describe, expect, test } from "bun:test";
import { readFileSync } from "node:fs";
import {
  foldOlder,
  type OpeningMessage,
  olderRuns,
  type ThreadOpenState,
  threadOpenState,
} from "./thread-open";

type FoldItem = { id: string; message: boolean };
type FoldRow = { item: string } | { older: string[] };

type Fixtures = {
  open: {
    name: string;
    messages: OpeningMessage[];
    expect: ThreadOpenState;
  }[];
  collapse: {
    name: string;
    messages: OpeningMessage[];
    expect: string[][];
  }[];
  fold: {
    name: string;
    items: FoldItem[];
    runs: string[][];
    expect: FoldRow[];
  }[];
};

const fixtures: Fixtures = JSON.parse(
  readFileSync(
    new URL("../testdata/thread-open-fixtures.json", import.meta.url),
    "utf8",
  ),
);

describe("threadOpenState", () => {
  for (const fixture of fixtures.open) {
    test(fixture.name, () => {
      expect(threadOpenState(fixture.messages)).toEqual(fixture.expect);
    });
  }
});

describe("olderRuns", () => {
  for (const fixture of fixtures.collapse) {
    test(fixture.name, () => {
      expect(olderRuns(fixture.messages)).toEqual(fixture.expect);
    });
  }

  test("never folds the message the thread opens at", () => {
    for (const fixture of fixtures.collapse) {
      const { scrollTo } = threadOpenState(fixture.messages);
      expect(olderRuns(fixture.messages).flat()).not.toContain(scrollTo);
    }
  });
});

describe("foldOlder", () => {
  for (const fixture of fixtures.fold) {
    test(fixture.name, () => {
      const rows = foldOlder(
        fixture.items,
        (item) => (item.message ? item.id : null),
        fixture.runs,
      ).map(
        (row): FoldRow =>
          row.kind === "item" ? { item: row.item.id } : { older: row.ids },
      );
      expect(rows).toEqual(fixture.expect);
    });
  }
});
