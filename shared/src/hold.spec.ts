import { describe, expect, test } from "bun:test";
import { readFileSync } from "node:fs";
import { type CornerSide, cornerDragStarts, cornerSide } from "./hold";

type Fixtures = {
  drag: {
    name: string;
    press: [number, number];
    at: [number, number];
    expect: boolean;
  }[];
  side: { name: string; x: number; width: number; expect: CornerSide }[];
};

const fixtures = JSON.parse(
  readFileSync(
    new URL("../testdata/hold-fixtures.json", import.meta.url),
    "utf8",
  ),
) as Fixtures;

describe("hold fixtures", () => {
  for (const fixture of fixtures.drag) {
    test(`drag: ${fixture.name}`, () => {
      expect(cornerDragStarts(fixture.press[1], fixture.at[1])).toBe(
        fixture.expect,
      );
    });
  }
  for (const fixture of fixtures.side) {
    test(`side: ${fixture.name}`, () => {
      expect(cornerSide(fixture.x, fixture.width)).toBe(fixture.expect);
    });
  }
});
