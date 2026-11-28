import { afterAll, expect, mock, test } from "bun:test";
import { readFileSync } from "node:fs";
import { createRequire } from "node:module";
import { dirname, join } from "node:path";
import { JSDOM } from "jsdom";

// A menu open in the open thread when the thread leaves the list, mounted in jsdom and compiled
// with Svelte's client build as a browser gets it.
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
// jsdom has no media queries, resize observers or Web Animations; an animation here just ends
// after its duration, which is all Svelte's transitions wait for.
dom.window.matchMedia = ((query: string) => ({
  matches: false,
  media: query,
  addEventListener: () => {},
  removeEventListener: () => {},
})) as unknown as typeof dom.window.matchMedia;
Object.assign(globalThis, {
  matchMedia: dom.window.matchMedia,
  ResizeObserver: class {
    observe(): void {}
    disconnect(): void {}
  },
});
dom.window.Element.prototype.animate = function animate(
  _keyframes: unknown,
  options?: number | KeyframeAnimationOptions,
): Animation {
  const duration =
    typeof options === "number" ? options : Number(options?.duration ?? 0);
  const animation = {
    currentTime: 0,
    playState: "running",
    onfinish: null as (() => void) | null,
    cancel() {
      this.playState = "idle";
      clearTimeout(timer);
    },
  };
  const timer = setTimeout(() => {
    animation.currentTime = duration;
    animation.playState = "finished";
    animation.onfinish?.();
  }, duration);
  return animation as unknown as Animation;
};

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
  },
});
mock.module("../back-stack.svelte", () => ({
  pushBack: () => () => {},
}));
const { flushSync, mount, unmount } = (await import(
  svelteClient
)) as typeof import("svelte");
const { default: MenuInList } = await import("./menu-in-list.fixture.svelte");

test("an open thread snoozed from its menu leaves the list once the menu's close plays", async () => {
  const list = mount(MenuInList, { target: document.body });
  flushSync();
  expect(document.querySelector("[role=menu]")).not.toBeNull();
  list.closeFromMenu();
  flushSync();
  await new Promise((settle) => setTimeout(settle, 400));
  const shown = [...document.querySelectorAll("[data-chunk]")].map((chunk) =>
    chunk.getAttribute("data-chunk"),
  );
  unmount(list);
  expect(shown).toEqual(["card:0"]);
});
