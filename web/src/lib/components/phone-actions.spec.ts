import { afterAll, expect, mock, test } from "bun:test";
import { readFileSync } from "node:fs";
import { createRequire } from "node:module";
import { dirname, join } from "node:path";
import { JSDOM } from "jsdom";

// a row's hold, the phone's bar of actions, its More sheet and the composer's link menu, mounted in jsdom and
// compiled with Svelte's client build as a browser gets it.
const dom = new JSDOM("<!doctype html><html><body></body></html>", {
  pretendToBeVisual: true,
  url: "http://localhost/",
});
const view = dom.window as unknown as Record<string, unknown>;
// this window's globals, all of them, as other spec files set theirs; put back once these end.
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
// svelte's client build, which the "browser" condition picks and bun's tests don't.
const svelteClient = join(svelteRoot, "src/index-client.js");
Bun.plugin({
  name: "svelte client",
  setup(build) {
    // a `.svelte.ts` module's runes, compiled as the app's build compiles them.
    build.onLoad({ filter: /\.svelte\.ts$/ }, async ({ path }) => {
      const { compileModule } = await import("svelte/compiler");
      const script = new Bun.Transpiler({ loader: "ts" }).transformSync(
        readFileSync(path, "utf8"),
      );
      const { js } = compileModule(script, {
        filename: path.replace(/\.ts$/, ".js"),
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
mock.module("../screen-keyboard.svelte", () => ({
  screenKeyboard: { typing: false, inset: 0 },
}));
// lucide's icons look up their defaults with the server build's Svelte; a plain one stands in.
const { default: TestIcon } = await import("./test-icon.fixture.svelte");
for (const name of [
  "check",
  "ellipsis",
  "external-link",
  "pencil",
  "trash-2",
  "unlink",
]) {
  mock.module(`@lucide/svelte/icons/${name}`, () => ({ default: TestIcon }));
}
// jsdom's dialogs don't open as modals; `data-modal` marks one that would be.
dom.window.HTMLDialogElement.prototype.showModal = function showModal(
  this: HTMLDialogElement,
) {
  this.setAttribute("open", "");
  this.dataset.modal = "";
};
dom.window.HTMLDialogElement.prototype.show = function show(
  this: HTMLDialogElement,
) {
  this.setAttribute("open", "");
};
dom.window.HTMLDialogElement.prototype.close = function close(
  this: HTMLDialogElement,
) {
  this.removeAttribute("open");
  delete this.dataset.modal;
};
const { flushSync, mount, unmount } = (await import(
  svelteClient
)) as typeof import("svelte");
const { default: ActionBar } = await import("./action-bar.svelte");
const { default: ActionSheet } = await import("./action-sheet.svelte");
const { default: LinkMenu } = await import("./link-menu.svelte");
const { default: RowHold } = await import("./row-hold.fixture.svelte");
const { HOLD_MS } = await import("@inbox/shared/hold");
const { default: Check } = await import("@lucide/svelte/icons/check");
const { default: Trash2 } = await import("@lucide/svelte/icons/trash-2");

function buttonNamed(name: string): HTMLButtonElement {
  const found = [...document.querySelectorAll("button")].find(
    (button) =>
      (button.getAttribute("aria-label") ?? button.textContent?.trim()) ===
      name,
  );
  if (found === undefined) throw new Error(`no button ${name}`);
  return found;
}

test("the bar's slots run their actions, and More opens the rest", () => {
  const picked: string[] = [];
  let more = 0;
  const bar = mount(ActionBar, {
    target: document.body,
    props: {
      label: "Selected items",
      slots: [
        { id: "done", label: "Done", icon: Check, done: true },
        { id: "label", label: "Label", icon: Check, popup: "dialog" },
      ],
      moreOpen: false,
      onPick: (id: string) => picked.push(id),
      onMore: () => {
        more += 1;
      },
    },
  });
  flushSync();
  const toolbar = document.querySelector("[role=toolbar]");
  expect(toolbar?.getAttribute("aria-label")).toBe("Selected items");
  buttonNamed("Done").click();
  buttonNamed("Label").click();
  buttonNamed("More").click();
  expect(buttonNamed("Label").getAttribute("aria-haspopup")).toBe("dialog");
  unmount(bar);
  expect(picked).toEqual(["done", "label"]);
  expect(more).toBe(1);
});

test("with nothing for More, the bar has no More slot", () => {
  const bar = mount(ActionBar, {
    target: document.body,
    props: {
      label: "Thread actions",
      slots: [{ id: "done", label: "Done", icon: Check }],
      moreOpen: false,
      onPick: () => {},
    },
  });
  flushSync();
  const names = [...document.querySelectorAll("button")].map((button) =>
    button.textContent?.trim(),
  );
  unmount(bar);
  expect(names).toEqual(["Done"]);
});

test("the More sheet names what it acts on, draws Delete in red, and closes before it acts", () => {
  const steps: string[] = [];
  const sheet = mount(ActionSheet, {
    target: document.body,
    props: {
      open: true,
      title: "3 selected",
      actions: [
        { id: "read", label: "Mark read", icon: Check },
        { id: "delete", label: "Delete", icon: Trash2, danger: true },
      ],
      onPick: (id: string) => steps.push(`pick ${id}`),
      onClose: () => steps.push("close"),
    },
  });
  flushSync();
  expect(document.querySelector("dialog")?.getAttribute("aria-label")).toBe(
    "3 selected",
  );
  const remove = buttonNamed("Delete");
  expect(remove.className).toContain("text-danger");
  expect(buttonNamed("Mark read").className).not.toContain("text-danger");
  remove.click();
  // no longer modal as it goes, so the action can move focus out of it.
  const dialog = document.querySelector("dialog");
  expect(dialog?.open).toBe(true);
  expect(dialog?.dataset.modal).toBeUndefined();
  unmount(sheet);
  expect(steps).toEqual(["close", "pick delete"]);
});

test("a held link's menu shows its address, then Open, Edit and Remove link", () => {
  const steps: string[] = [];
  const menu = mount(LinkMenu, {
    target: document.body,
    props: {
      href: "https://trails.example.org/ridge-loop",
      x: 40,
      y: 200,
      focusFirst: false,
      onPick: (action: string) => steps.push(action),
      onClose: () => steps.push("close"),
    },
  });
  flushSync();
  const shown = document.querySelector("[role=menu]");
  expect(shown?.textContent).toContain("https://trails.example.org/ridge-loop");
  const items = [...document.querySelectorAll("[role=menuitem]")].map((item) =>
    item.textContent?.trim(),
  );
  expect(items).toEqual(["Open", "Edit", "Remove link"]);
  buttonNamed("Edit").click();
  unmount(menu);
  expect(steps).toEqual(["edit", "close"]);
});

function press(target: Element, type: string): void {
  const event = new dom.window.Event(type, { bubbles: true });
  Object.assign(event, {
    pointerId: 1,
    pointerType: "touch",
    clientX: 200,
    clientY: 100,
    button: 0,
  });
  target.dispatchEvent(event);
}

test("a touch held still on a row runs its hold (selecting it), and the click after is swallowed", async () => {
  const steps: string[] = [];
  const row = mount(RowHold, {
    target: document.body,
    props: {
      onHold: () => steps.push("hold"),
      onClick: () => steps.push("click"),
    },
  });
  flushSync();
  const element = document.querySelector("[data-row]");
  if (element === null) throw new Error("no row");
  press(element, "pointerdown");
  await new Promise((settle) => setTimeout(settle, HOLD_MS + 50));
  press(element, "pointerup");
  (element as HTMLElement).click();
  unmount(row);
  expect(steps).toEqual(["hold"]);
});

test("a quick tap on a row is a click, not a hold", async () => {
  const steps: string[] = [];
  const row = mount(RowHold, {
    target: document.body,
    props: {
      onHold: () => steps.push("hold"),
      onClick: () => steps.push("click"),
    },
  });
  flushSync();
  const element = document.querySelector("[data-row]");
  if (element === null) throw new Error("no row");
  press(element, "pointerdown");
  press(element, "pointerup");
  (element as HTMLElement).click();
  await new Promise((settle) => setTimeout(settle, HOLD_MS + 50));
  unmount(row);
  expect(steps).toEqual(["click"]);
});
