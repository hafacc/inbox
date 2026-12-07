import { describe, expect, test } from "bun:test";
import { readFileSync } from "node:fs";
import { type InlineStyle, parseInlineStyles, plainText } from "./index";

const fixtures = JSON.parse(
  readFileSync(
    new URL("../../testdata/inline-style-fixtures.json", import.meta.url),
    "utf8",
  ),
) as {
  cases: {
    name: string;
    in: string;
    spans: [InlineStyle, number, number][];
    plain: string;
  }[];
};

describe("latr's inline-style fixtures", () => {
  for (const fixture of fixtures.cases) {
    test(fixture.name, () => {
      expect(
        parseInlineStyles(fixture.in).map(({ style, start, end }) => [
          style,
          start,
          end,
        ]),
      ).toEqual(fixture.spans);
      expect(plainText(fixture.in)).toBe(fixture.plain);
    });
  }

  test("an adversarial 120KB line parses in linear time", () => {
    // The fastest of a few parses, so a busy machine's pauses drop out.
    const parseMs = (text: string) =>
      Math.min(
        ...[1, 2, 3].map(() => {
          const started = performance.now();
          parseInlineStyles(text);
          return performance.now() - started;
        }),
      );
    const half = "*a ".repeat(10_000) + "b_ ".repeat(10_000);
    const whole = "*a ".repeat(20_000) + "b_ ".repeat(20_000);
    parseMs(whole);
    const halfMs = parseMs(half);
    // Twice the text takes about twice as long when linear, four times when quadratic.
    expect(parseMs(whole)).toBeLessThan(3 * halfMs + 50);
  });
});
