import { describe, expect, test } from "bun:test";
import { followSchemeFavicon } from "./favicon";

const icons = { light: "/favicon-light.svg", dark: "/favicon-dark.svg" };

/** A link element stand-in that records its href. */
function fakeLink(href: string): HTMLLinkElement {
  const attributes = new Map([["href", href]]);
  return {
    getAttribute: (name: string) => attributes.get(name) ?? null,
    setAttribute: (name: string, value: string) => attributes.set(name, value),
  } as unknown as HTMLLinkElement;
}

/** A media query stand-in whose result the test flips. */
function fakeQuery(matches: boolean) {
  const target = new EventTarget();
  const query = Object.assign(target, { matches }) as unknown as MediaQueryList;
  const flip = (next: boolean) => {
    Object.assign(query, { matches: next });
    target.dispatchEvent(new Event("change"));
  };
  return { query, flip };
}

describe("followSchemeFavicon", () => {
  test("sets the icon for the current scheme at once", () => {
    const link = fakeLink("/favicon.svg");
    followSchemeFavicon(link, fakeQuery(true).query, icons);
    expect(link.getAttribute("href")).toBe(icons.dark);
  });

  test("swaps the icon when the scheme changes", () => {
    const link = fakeLink("/favicon.svg");
    const { query, flip } = fakeQuery(false);
    followSchemeFavicon(link, query, icons);
    expect(link.getAttribute("href")).toBe(icons.light);
    flip(true);
    expect(link.getAttribute("href")).toBe(icons.dark);
    flip(false);
    expect(link.getAttribute("href")).toBe(icons.light);
  });

  test("stops following once stopped", () => {
    const link = fakeLink("/favicon.svg");
    const { query, flip } = fakeQuery(false);
    const stop = followSchemeFavicon(link, query, icons);
    stop();
    flip(true);
    expect(link.getAttribute("href")).toBe(icons.light);
  });
});
