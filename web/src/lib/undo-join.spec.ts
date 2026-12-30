import { describe, expect, test } from "bun:test";
import { newTodo } from "@inbox/shared/todos";
import type { UndoEntry } from "./mail-state.svelte";
import { joinUndoEntries } from "./undo-join";

const item = (id: string) => ({
  id,
  row: id,
  labelIds: ["INBOX"],
  snooze: undefined,
});

describe("joinUndoEntries", () => {
  test("threads and todos of both, each once, as it was first", () => {
    const first = newTodo("t", "first", 0);
    const later = { ...first, text: "later" };
    const earlier: UndoEntry = {
      kind: "done",
      items: [item("a")],
      todos: { before: [first], spawned: [] },
    };
    const joined = joinUndoEntries(earlier, {
      kind: "done",
      items: [item("a"), item("b")],
      todos: { before: [later], spawned: [] },
    });
    expect(joined.kind).toBe("done");
    expect(joined.items.map((entry) => entry.id)).toEqual(["a", "b"]);
    expect(joined.todos?.before.map((todo) => todo.text)).toEqual(["first"]);
  });

  test("the later's kind when only it touched threads", () => {
    const joined = joinUndoEntries(
      {
        kind: "delete",
        items: [],
        todos: { before: [newTodo("t", "x", 0)], spawned: [] },
      },
      { kind: "trash", items: [item("a")] },
    );
    expect(joined.kind).toBe("trash");
  });
});
