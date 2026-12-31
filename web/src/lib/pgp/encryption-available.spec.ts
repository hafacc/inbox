import { expect, test } from "bun:test";
import { readFileSync } from "node:fs";
import { createRequire } from "node:module";
import { dirname, join } from "node:path";
import type { Idb } from "../idb";

// encryption state compiled with Svelte's client build, on a device store that holds nothing.
const svelteClient = join(
  dirname(createRequire(import.meta.url).resolve("svelte/package.json")),
  "src/index-client.js",
);
const typescript = new Bun.Transpiler({ loader: "ts" });
Bun.plugin({
  name: "svelte modules",
  setup(build) {
    build.onLoad({ filter: /\.svelte\.ts$/ }, async ({ path }) => {
      const { compileModule } = await import("svelte/compiler");
      const { js } = compileModule(
        typescript.transformSync(readFileSync(path, "utf8")),
        { filename: path, generate: "client" },
      );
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
const { EncryptionState } = await import("./encryption.svelte");

const emptyStore = {
  get: async () => undefined,
  put: async () => {},
} as unknown as Idb;

test("a wait for encryption's availability ends only once it is known", async () => {
  const encryption = new EncryptionState("available-test", emptyStore);
  let known = null as boolean | null;
  const waiting = encryption.availableKnown().then((available) => {
    known = available;
  });
  await Bun.sleep(10);
  expect(known).toBeNull();
  encryption.available = null;
  await Bun.sleep(10);
  expect(known).toBeNull();
  encryption.available = true;
  await waiting;
  expect(known).toBe(true);
  expect(await encryption.availableKnown()).toBe(true);
});
