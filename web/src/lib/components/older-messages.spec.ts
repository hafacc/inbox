import { afterAll, afterEach, expect, test } from "bun:test";
import { readFileSync } from "node:fs";
import { createRequire } from "node:module";
import { dirname, join } from "node:path";
import { JSDOM } from "jsdom";

// A long thread's older read messages folded into one row, in jsdom, compiled with Svelte's client
// build as a browser gets it.
const dom = new JSDOM("<!doctype html><html><body></body></html>", {
  pretendToBeVisual: true,
  url: "http://localhost/",
});
const view = dom.window as unknown as Record<string, unknown>;
// This window's globals, all of them, as other spec files set theirs; put back once these end.
const replaced = new Map<string, PropertyDescriptor | undefined>();
for (const name of Object.getOwnPropertyNames(dom.window)) {
  const before = Object.getOwnPropertyDescriptor(globalThis, name);
  const isDom = /^[A-Z]/.test(name) || name === "window" || name === "document";
  if (before?.configurable === false || (name in globalThis && !isDom))
    continue;
  replaced.set(name, before);
  Object.defineProperty(globalThis, name, {
    configurable: true,
    writable: true,
    value: view[name],
  });
}
afterAll(() => {
  for (const [name, descriptor] of replaced) {
    if (descriptor === undefined) Reflect.deleteProperty(globalThis, name);
    else Object.defineProperty(globalThis, name, descriptor);
  }
});
const svelteRoot = dirname(
  createRequire(import.meta.url).resolve("svelte/package.json"),
);
// Svelte's client build, which the "browser" condition picks and bun's tests don't.
const svelteClient = join(svelteRoot, "src/index-client.js");
Bun.plugin({
  name: "svelte client",
  setup(build) {
    build.onLoad({ filter: /\.svelte$/ }, async ({ path }) => {
      const { compile } = await import("svelte/compiler");
      const { js } = compile(readFileSync(path, "utf8"), {
        filename: path,
        generate: "client",
      });
      return {
        contents: js.code.replaceAll(
          'from "svelte";',
          `from ${JSON.stringify(svelteClient)};`,
        ),
        loader: "js",
      };
    });
    // Lucide's icons read their props' defaults through Svelte's context, which must be the client build's.
    build.onLoad(
      { filter: /@lucide\/svelte\/dist\/context\.js$/ },
      ({ path }) => ({
        contents: readFileSync(path, "utf8").replace(
          "from 'svelte';",
          `from ${JSON.stringify(svelteClient)};`,
        ),
        loader: "js",
      }),
    );
  },
});
const { flushSync, mount, unmount } = (await import(
  svelteClient
)) as typeof import("svelte");
const { default: OlderMessagesFixture } = await import(
  "./older-messages.fixture.svelte"
);

let shown: ReturnType<typeof mount> | null = null;

afterEach(() => {
  if (shown !== null) unmount(shown);
  shown = null;
  document.body.replaceChildren();
});

// A thread of `count` read messages, with the 1-based `unread` ones unread.
function showThread(count: number, unread: number[] = []): void {
  const messages = Array.from({ length: count }, (_, index) => ({
    id: `m${index + 1}`,
    unread: unread.includes(index + 1),
  }));
  shown = mount(OlderMessagesFixture, {
    target: document.body,
    props: { messages },
  });
  flushSync();
}

const shownIds = () =>
  [...document.querySelectorAll("[data-message]")].map((node) =>
    node.getAttribute("data-message"),
  );

const olderButtons = () =>
  [...document.querySelectorAll("button")].map((button) =>
    button.getAttribute("aria-label"),
  );

test("a long thread folds its middle into a button that says what it does", () => {
  showThread(10);
  expect(olderButtons()).toEqual(["Show 6 older messages"]);
  expect(
    document.querySelector("button")?.textContent?.replace(/\s+/g, " ").trim(),
  ).toBe("6 older messages");
  expect(shownIds()).toEqual(["m1", "m8", "m9", "m10"]);
});

test("tapping the row shows its messages in its place, for good", () => {
  showThread(10);
  document.querySelector("button")?.click();
  flushSync();
  expect(olderButtons()).toEqual([]);
  expect(shownIds()).toEqual(Array.from({ length: 10 }, (_, i) => `m${i + 1}`));
});

test("an unread message splits the fold, and a run of 2 shows", () => {
  showThread(12, [5]);
  expect(olderButtons()).toEqual([
    "Show 3 older messages",
    "Show 4 older messages",
  ]);
  showThreadAgain(10, [4]);
  expect(olderButtons()).toEqual(["Show 3 older messages"]);
  expect(shownIds()).toEqual(["m1", "m2", "m3", "m4", "m8", "m9", "m10"]);
});

test("a thread of 6 folds nothing", () => {
  showThread(6);
  expect(olderButtons()).toEqual([]);
  expect(shownIds()).toHaveLength(6);
});

function showThreadAgain(count: number, unread: number[]): void {
  if (shown !== null) unmount(shown);
  document.body.replaceChildren();
  showThread(count, unread);
}
