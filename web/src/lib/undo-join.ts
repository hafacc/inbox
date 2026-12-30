// joining the undos of one action that ran as several (a selection with whole bundles in it).
import { mergeUndoItems } from "@inbox/shared/undo";
import type { UndoEntry } from "./mail-state.svelte";

/**
 * join two undos of one action into one: their threads and todos together, each as it was before
 * the first; the earlier's kind, unless only the later touched threads.
 */
export function joinUndoEntries(
  earlier: UndoEntry,
  later: UndoEntry,
): UndoEntry {
  const seenTodos = new Set(earlier.todos?.before.map((todo) => todo.id));
  const todos =
    earlier.todos === undefined && later.todos === undefined
      ? undefined
      : {
          before: [
            ...(earlier.todos?.before ?? []),
            ...(later.todos?.before ?? []).filter(
              (todo) => !seenTodos.has(todo.id),
            ),
          ],
          spawned: [
            ...(earlier.todos?.spawned ?? []),
            ...(later.todos?.spawned ?? []),
          ],
          text: earlier.todos?.text ?? later.todos?.text,
        };
  const labels =
    earlier.labels === undefined && later.labels === undefined
      ? undefined
      : [...new Set([...(earlier.labels ?? []), ...(later.labels ?? [])])];
  return {
    kind:
      earlier.items.length === 0 && later.items.length > 0
        ? later.kind
        : earlier.kind,
    items: mergeUndoItems(earlier.items, later.items),
    ...(labels === undefined ? {} : { labels }),
    ...(todos === undefined ? {} : { todos }),
    statsUndo: earlier.statsUndo ?? later.statsUndo,
    pinned: earlier.pinned ?? later.pinned,
  };
}
