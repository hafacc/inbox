import { afterAll, afterEach, expect, mock, test } from "bun:test";
import { readFileSync } from "node:fs";
import { createRequire } from "node:module";
import { dirname, join } from "node:path";
import { JSDOM } from "jsdom";

// The /delete page's states, in jsdom, compiled with Svelte's client build as a browser gets it.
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
// SvelteKit's module, which only exists in its build.
mock.module("$app/paths", () => ({ resolve: (path: string) => path }));
// Other spec files load these icons before the plugin above exists, as file paths, so here they render nothing.
for (const icon of ["check", "info", "loader-circle"]) {
  mock.module(`@lucide/svelte/icons/${icon}`, () => ({ default: () => {} }));
}
const { flushSync, mount, unmount } = (await import(
  svelteClient
)) as typeof import("svelte");
const { default: DeletePage } = await import("./delete-page.svelte");

type Props = {
  stage: "loading" | "signedOut" | "signedIn" | "deleted";
  email: string;
  busy: boolean;
  error: string | null;
  onSignIn: () => void;
  onSignOut: () => Promise<void>;
  onDelete: () => Promise<void>;
};

let shown: ReturnType<typeof mount> | null = null;

afterEach(() => {
  if (shown !== null) unmount(shown);
  shown = null;
  document.body.replaceChildren();
});

function show(props: Partial<Props>): void {
  shown = mount(DeletePage, {
    target: document.body,
    props: {
      stage: "signedOut",
      email: "",
      busy: false,
      error: null,
      onSignIn: () => {},
      onSignOut: async () => {},
      onDelete: async () => {},
      ...props,
    },
  });
  flushSync();
}

const text = (node: Element | null | undefined) =>
  node?.textContent?.replace(/\s+/g, " ").trim() ?? "";

const buttons = () =>
  [...document.querySelectorAll("button")].map((button) => text(button));

function button(label: string): HTMLButtonElement {
  const found = [...document.querySelectorAll("button")].find(
    (candidate) => text(candidate) === label,
  );
  if (found === undefined) throw new Error(`no ${label} button`);
  return found;
}

function type(value: string): void {
  const input = document.querySelector("input");
  if (input === null) throw new Error("no confirmation field");
  input.value = value;
  input.dispatchEvent(new window.Event("input", { bubbles: true }));
  flushSync();
}

// Lets the awaited onDelete settle and the page catch up.
async function settle(): Promise<void> {
  await new Promise((resolve) => setTimeout(resolve, 0));
  flushSync();
}

test("signed out, it says what goes and what stays, and offers only sign-in", () => {
  let signIns = 0;
  show({
    onSignIn: () => {
      signIns += 1;
    },
  });
  expect(text(document.querySelector("h1"))).toBe("Delete your Inbox account");
  const removed = [...document.querySelectorAll("li")].map(text);
  expect(removed).toHaveLength(7);
  expect(removed.join(" ")).toContain("@hafa.cc");
  expect(removed.join(" ")).toContain("latr");
  expect(text(document.querySelector('[role="note"]'))).toContain(
    "Your mail is never deleted",
  );
  expect(buttons()).toEqual(["Sign in with Google"]);
  button("Sign in with Google").click();
  expect(signIns).toBe(1);
});

test("a sign-in under way disables the button, and a failed one says so", () => {
  show({ busy: true });
  expect(button("Sign in with Google").disabled).toBe(true);
  if (shown !== null) unmount(shown);
  document.body.replaceChildren();
  show({ error: "Sign-in didn't finish. Try again." });
  expect(button("Sign in with Google").disabled).toBe(false);
  expect(text(document.querySelector('[role="alert"]'))).toBe(
    "Sign-in didn't finish. Try again.",
  );
});

test("before Firebase answers, it shows neither button", () => {
  show({ stage: "loading" });
  expect(buttons()).toEqual([]);
  expect(document.querySelector('[aria-label="Loading"]')).not.toBeNull();
});

test("signed in, deleting waits for the typed confirmation, as in Settings", async () => {
  let deletes = 0;
  show({
    stage: "signedIn",
    email: "someone@gmail.com",
    onDelete: async () => {
      deletes += 1;
    },
  });
  expect(document.body.textContent).toContain("Signed in as someone@gmail.com");
  expect(buttons()).toEqual(["Use another account", "Delete account"]);
  expect(button("Delete account").disabled).toBe(true);
  type("delet");
  expect(button("Delete account").disabled).toBe(true);
  type(" Delete ");
  expect(button("Delete account").disabled).toBe(false);
  button("Delete account").click();
  flushSync();
  expect(buttons()).toEqual(["Use another account", "Deleting…"]);
  await settle();
  expect(deletes).toBe(1);
});

test("another account signs out first, and the link waits while it does", async () => {
  let finish = () => {};
  let signOuts = 0;
  show({
    stage: "signedIn",
    email: "someone@gmail.com",
    onSignOut: () => {
      signOuts += 1;
      return new Promise<void>((resolve) => {
        finish = resolve;
      });
    },
  });
  button("Use another account").click();
  flushSync();
  expect(signOuts).toBe(1);
  expect(button("Signing out…").disabled).toBe(true);
  finish();
  await settle();
  expect(button("Use another account").disabled).toBe(false);
});

test("a failed deletion says so and can be tried again", async () => {
  show({
    stage: "signedIn",
    email: "someone@gmail.com",
    onDelete: () => Promise.reject(new Error("offline")),
  });
  const quiet = console.error;
  console.error = () => {};
  try {
    type("delete");
    button("Delete account").click();
    await settle();
  } finally {
    console.error = quiet;
  }
  expect(text(document.querySelector('[role="alert"]'))).toBe(
    "Couldn't delete the account. Check your connection and try again.",
  );
  expect(button("Delete account").disabled).toBe(false);
});

test("once deleted, it says the account is gone and offers nothing more", () => {
  show({ stage: "deleted" });
  expect(text(document.querySelector("h1"))).toBe("Account deleted");
  expect(text(document.querySelector('[role="status"]'))).toContain(
    "signed out",
  );
  expect(buttons()).toEqual([]);
});
