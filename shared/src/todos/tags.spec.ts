import { describe, expect, test } from "bun:test";
import { readFileSync } from "node:fs";
import {
  completeTag,
  gainedTags,
  parseTags,
  recordTags,
  suggestTags,
  type TaggedText,
  type TagRecord,
  tagUses,
  typingTag,
} from "./tags";

function fixture<Shape>(name: string): Shape {
  return JSON.parse(
    readFileSync(new URL(`../../testdata/${name}`, import.meta.url), "utf8"),
  ) as Shape;
}

const tags = fixture<{
  cases: { name: string; in: string; tags: [number, number][] }[];
}>("tag-fixtures.json");

const completion = fixture<{
  typing: {
    name: string;
    in: string;
    caret: number;
    out: [number, string] | null;
  }[];
  suggest: {
    name: string;
    todos: TaggedText[];
    own: string;
    prefix: string;
    limit?: number;
    recent?: TagRecord;
    out: string[];
  }[];
  gained: { name: string; before: string; after: string; out: string[] }[];
  record: {
    name: string;
    record: TagRecord;
    names: string[];
    limit?: number;
    set: string[];
    drop: string[];
  }[];
  complete: {
    name: string;
    in: string;
    caret: number;
    pick: string;
    out: string;
    outCaret: number;
  }[];
}>("tag-complete-fixtures.json");

describe("tag fixtures", () => {
  for (const fixtureCase of tags.cases) {
    test(fixtureCase.name, () => {
      expect(
        parseTags(fixtureCase.in).map((tag) => [tag.start, tag.end]),
      ).toEqual(fixtureCase.tags);
    });
  }
});

describe("tag completion fixtures", () => {
  for (const fixtureCase of completion.typing) {
    test(`typing: ${fixtureCase.name}`, () => {
      const typed = typingTag(fixtureCase.in, fixtureCase.caret);
      expect(typed && [typed.start, typed.prefix]).toEqual(fixtureCase.out);
    });
  }
  for (const fixtureCase of completion.suggest) {
    test(`suggest: ${fixtureCase.name}`, () => {
      expect(
        suggestTags(
          tagUses(fixtureCase.todos),
          fixtureCase.own,
          fixtureCase.prefix,
          fixtureCase.limit,
          [],
          fixtureCase.recent,
        ),
      ).toEqual(fixtureCase.out);
    });
  }
  for (const fixtureCase of completion.gained) {
    test(`gained: ${fixtureCase.name}`, () => {
      expect(gainedTags(fixtureCase.before, fixtureCase.after)).toEqual(
        fixtureCase.out,
      );
    });
  }
  for (const fixtureCase of completion.record) {
    test(`record: ${fixtureCase.name}`, () => {
      expect(
        recordTags(fixtureCase.record, fixtureCase.names, fixtureCase.limit),
      ).toEqual({ set: fixtureCase.set, drop: fixtureCase.drop });
    });
  }
  for (const fixtureCase of completion.complete) {
    test(`complete: ${fixtureCase.name}`, () => {
      const typed = typingTag(fixtureCase.in, fixtureCase.caret);
      expect(typed).not.toBeNull();
      const done = completeTag(
        fixtureCase.in,
        typed!,
        fixtureCase.caret,
        fixtureCase.pick,
      );
      expect([done.text, done.caret]).toEqual([
        fixtureCase.out,
        fixtureCase.outCaret,
      ]);
    });
  }
});
