import { expect, mock, test } from "bun:test";
import { readFileSync } from "node:fs";
import { createRequire } from "node:module";
import { dirname, join } from "node:path";

// todo state compiled with Svelte's client build, its Firestore reads and writes left out.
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
mock.module("./todo-docs", () => ({
  isEmailTodo: (todo: object) => "threadId" in todo,
  readTodos: async () => ({ todos: [], emailTodos: [] }),
  saveTodos: async () => {},
  watchTodos: () => () => {},
}));
const { todoState } = await import("./todo-state.fixture.svelte");

test("a new todo, and the next one started from it, are written new", () => {
  const todos = todoState();
  const first = todos.start();
  todos.edit(first, "first");
  expect(todos.writingNew(first)).toBe(true);
  const next = todos.start();
  expect(todos.writingNew(next)).toBe(true);
  expect(todos.writingNew(first)).toBe(false);
});

test("an existing todo opened to edit isn't written new, nor one new whose editor closed", () => {
  const todos = todoState();
  const written = todos.start();
  todos.edit(written, "written");
  todos.setEditing(null);
  todos.setEditing(written);
  expect(todos.todos.map((todo) => todo.text)).toEqual(["written"]);
  expect(todos.writingNew(written)).toBe(false);
});
