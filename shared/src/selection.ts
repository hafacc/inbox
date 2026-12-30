// Selecting several threads in a list and acting on them together. Pure; web uses it directly,
// Android ports it to :core (selection-fixtures.json).
import { threadCategory } from "./categories";
import { labelTagChoice } from "./todos/label-tags";
import { inboxPlan } from "./view-filter";

/** A selected thread as the selection bar's actions see it. */
export type SelectedThread = {
  /** Gmail thread id */
  id: string;
  /** the labels of all its messages */
  labelIds: readonly string[];
  /** its snooze status where it is listed */
  status: "snoozed" | "lapsed" | "none";
};

/** A toggle the bar offers for the whole set: what it does, and the threads it changes. */
export type SetToggle = {
  /** whether it turns the state on (pin, mark unread, report spam) rather than off */
  on: boolean;
  /** the threads it changes */
  ids: string[];
};

/** What each of the selection bar's actions does to the selected threads. */
export type SelectionPlan = {
  /** threads Done takes out of the inbox */
  done: string[];
  /** snoozed threads Wake now brings back */
  wake: string[];
  /** Pin: pins the unpinned ones, or unpins all when every one is pinned */
  pin: SetToggle;
  /** Mark read: reads the unread ones, or marks all unread when none is */
  unread: SetToggle;
  /** Spam: reports the ones not in spam, or takes all out when every one is */
  spam: SetToggle;
};

/** A selected todo as the selection bar's actions see it. */
export type SelectedTodo = {
  /** todo id */
  id: string;
  /** whether it is done */
  done: boolean;
  /** whether it is pinned */
  pinned: boolean;
};

/** Pin across selected threads and todos together, and what it changes in each. */
export type MixedPin = {
  /** whether it pins (some thread or todo isn't pinned) rather than unpins */
  on: boolean;
  /** the threads it changes */
  threads: string[];
  /** the todos it changes */
  todos: string[];
};

/** Delete across selected threads and todos together, and what it changes in each. */
export type MixedDelete = {
  /** whether it moves the threads out of the trash to the inbox (every one is there and no todo is selected) rather than deleting */
  untrash: boolean;
  /** the threads it moves to the trash, or out of it */
  threads: string[];
  /** the todos it deletes */
  todos: string[];
};

/** What Done, Snooze, Pin and Delete do to selected todos, beside the selected threads. */
export type TodoSelectionPlan = {
  /** todos Done marks done */
  done: string[];
  /** todos Snooze snoozes */
  snooze: string[];
  /** Pin across threads and todos */
  pin: MixedPin;
  /** Delete across threads and todos */
  delete: MixedDelete;
};

/** One label's state across the selected threads, and what choosing it changes. */
export type LabelChoice = {
  /** whether every, some or none of the threads carry it */
  state: "all" | "some" | "none";
  /** threads choosing it adds it to */
  add: string[];
  /** threads choosing it removes it from */
  remove: string[];
};

/** An action the selection bar applies to every selected thread. */
export type SetAction =
  | "done"
  | "snooze"
  | "wake"
  | "pin"
  | "unread"
  | "spam"
  | "label"
  | "category";

const INBOX = "INBOX";
const STARRED = "STARRED";
const UNREAD = "UNREAD";
const SPAM = "SPAM";
const TRASH = "TRASH";

// every action ends the selection but Label, whose sheet ends it on closing once anything changed.
const KEEPS: ReadonlySet<SetAction> = new Set(["label"]);

/** Select `id`, or unselect it when it already is; a newly selected id goes last. */
export function toggleSelected(
  selected: readonly string[],
  id: string,
): string[] {
  if (selected.includes(id)) return selected.filter((other) => other !== id);
  else return [...selected, id];
}

/**
 * Shift-click: select every id from `anchor` to `id` in list `order`, keeping what was selected.
 * Without an anchor in the list, or with `id` not in it, it toggles `id` alone.
 */
export function selectRange(
  selected: readonly string[],
  order: readonly string[],
  anchor: string | null,
  id: string,
): string[] {
  const from = anchor === null ? -1 : order.indexOf(anchor);
  const to = order.indexOf(id);
  if (from === -1 || to === -1) return toggleSelected(selected, id);
  const range = order.slice(Math.min(from, to), Math.max(from, to) + 1);
  return [...selected, ...range.filter((other) => !selected.includes(other))];
}

/**
 * pick row `key` of a selected bundle open in the list, whose rows there are `bundleRows` in list
 * order: the bundle is unselected by the caller, and its other rows are selected in its place,
 * after what already was. A bundle's rows show as selected while it is, so the pick takes one out.
 */
export function pickInBundle(
  selected: readonly string[],
  bundleRows: readonly string[],
  key: string,
): string[] {
  return [
    ...selected.filter((other) => other !== key),
    ...bundleRows.filter((other) => other !== key && !selected.includes(other)),
  ];
}

/** The selected ids still shown in the list, in the order they were selected. */
export function keepShown(
  selected: readonly string[],
  shown: readonly string[],
): string[] {
  const listed = new Set(shown);
  return selected.filter((id) => listed.has(id));
}

/**
 * whether the selection ends once an action is applied to it, or stays: every action ends it, but
 * Label stays for more choices while its sheet is open, and the sheet ends it on closing.
 */
export function selectionAfter(action: SetAction): "clear" | "keep" {
  if (KEEPS.has(action)) return "keep";
  else return "clear";
}

/** What each of the selection bar's actions would do to `threads`. */
export function selectionPlan(
  threads: readonly SelectedThread[],
): SelectionPlan {
  const has = (thread: SelectedThread, label: string) =>
    thread.labelIds.includes(label);
  const ids = (list: readonly SelectedThread[]) =>
    list.map((thread) => thread.id);
  const unpinned = threads.filter((thread) => !has(thread, STARRED));
  const unread = threads.filter((thread) => has(thread, UNREAD));
  const notSpam = threads.filter((thread) => !has(thread, SPAM));
  return {
    done: ids(
      notSpam.filter(
        (thread) => has(thread, INBOX) || thread.status !== "none",
      ),
    ),
    wake: ids(threads.filter((thread) => thread.status === "snoozed")),
    pin:
      unpinned.length > 0
        ? { on: true, ids: ids(unpinned) }
        : { on: false, ids: ids(threads) },
    unread:
      unread.length > 0
        ? { on: false, ids: ids(unread) }
        : { on: true, ids: ids(threads) },
    spam:
      notSpam.length > 0
        ? { on: true, ids: ids(notSpam) }
        : { on: false, ids: ids(threads) },
  };
}

/** `labelId` across `threads`; choosing it adds it to all unless all carry it, then removes it. */
export function labelChoice(
  threads: readonly SelectedThread[],
  labelId: string,
): LabelChoice {
  const carrying = threads.filter((thread) =>
    thread.labelIds.includes(labelId),
  );
  if (threads.length > 0 && carrying.length === threads.length) {
    return {
      state: "all",
      add: [],
      remove: carrying.map((thread) => thread.id),
    };
  }
  return {
    state: carrying.length === 0 ? "none" : "some",
    add: threads
      .filter((thread) => !thread.labelIds.includes(labelId))
      .map((thread) => thread.id),
    remove: [],
  };
}

/** The category every one of `threads` is in, or null when they differ (or none is given). */
export function selectionCategory(
  threads: readonly SelectedThread[],
): string | null {
  const categories = new Set(
    threads.map((thread) => threadCategory(thread.labelIds)),
  );
  if (categories.size === 1) return [...categories][0] ?? null;
  else return null;
}

/**
 * What Done, Snooze, Pin and Delete do to `todos` selected with `threads`; Done and Snooze leave a
 * done todo alone, while Pin takes it as it takes an archived thread. Delete moves the threads not in the trash there and deletes every todo; with
 * every thread in the trash and no todo it moves them back to the inbox instead.
 */
export function todoSelectionPlan(
  threads: readonly SelectedThread[],
  todos: readonly SelectedTodo[],
): TodoSelectionPlan {
  const openIds = todos.filter((todo) => !todo.done).map((todo) => todo.id);
  const unpinnedThreads = threads.filter(
    (thread) => !thread.labelIds.includes(STARRED),
  );
  const unpinnedTodos = todos.filter((todo) => !todo.pinned);
  const pin: MixedPin =
    unpinnedThreads.length > 0 || unpinnedTodos.length > 0
      ? {
          on: true,
          threads: unpinnedThreads.map((thread) => thread.id),
          todos: unpinnedTodos.map((todo) => todo.id),
        }
      : {
          on: false,
          threads: threads.map((thread) => thread.id),
          todos: todos.map((todo) => todo.id),
        };
  const untrashed = threads.filter(
    (thread) => !thread.labelIds.includes(TRASH),
  );
  const remove: MixedDelete =
    threads.length > 0 && untrashed.length === 0 && todos.length === 0
      ? {
          untrash: true,
          threads: threads.map((thread) => thread.id),
          todos: [],
        }
      : {
          untrash: false,
          threads: untrashed.map((thread) => thread.id),
          todos: todos.map((todo) => todo.id),
        };
  return { done: openIds, snooze: openIds, pin, delete: remove };
}

/** Whether every one of `shown` is selected (and there is at least one). */
export function allSelected(
  selected: readonly string[],
  shown: readonly string[],
): boolean {
  return shown.length > 0 && shown.every((id) => selected.includes(id));
}

/** Select all: every one of `shown`, in list order; or none when all already are. */
export function selectAll(
  selected: readonly string[],
  shown: readonly string[],
): string[] {
  if (allSelected(selected, shown)) return [];
  else return [...shown];
}

/** An action the selection bar can offer. */
export type SelectionAction =
  | "done"
  | "snooze"
  | "wake"
  | "pin"
  | "label"
  | "move"
  | "category"
  | "read"
  | "spam"
  | "inbox"
  | "delete";

// In bar order.
const THREAD_ACTIONS: readonly SelectionAction[] = [
  "wake",
  "snooze",
  "pin",
  "label",
  "move",
  "category",
  "read",
  "spam",
  "delete",
  "inbox",
  "done",
];
const TODO_ACTIONS: readonly SelectionAction[] = [
  "snooze",
  "pin",
  "label",
  "delete",
  "done",
];

/**
 * The actions the selection bar offers for `threads` selected threads and `todos` selected todos:
 * each kind's own, or only those both support when the selection mixes them. Whether one is shown
 * also depends on the rows (Wake needs a snoozed thread; see {@link selectionPlan}).
 */
export function selectionActions(
  threads: number,
  todos: number,
): SelectionAction[] {
  if (threads > 0 && todos > 0) {
    return THREAD_ACTIONS.filter((action) => TODO_ACTIONS.includes(action));
  } else if (threads > 0) {
    return [...THREAD_ACTIONS];
  } else if (todos > 0) {
    return [...TODO_ACTIONS];
  } else {
    return [];
  }
}

/** an action the selection's bottom bar offers on a phone. */
export type SelectionBarAction =
  | "done"
  | "inbox"
  | "snooze"
  | "wake"
  | "pin"
  | "label"
  | "read"
  | "spam"
  | "delete";

/** the selection's actions on a phone's bottom bar: its slots, then its More sheet. */
export type SelectionBar = {
  /** the slots, left to right: Done (or Move to inbox), Snooze (or Wake now), Pin, Label */
  bar: SelectionBarAction[];
  /** the More sheet, top to bottom: a Done or Snooze the bar has no slot for, Mark read, Spam, Delete */
  more: SelectionBarAction[];
};

// the More sheet's order, top to bottom.
const BAR_MORE: readonly SelectionBarAction[] = [
  "done",
  "snooze",
  "read",
  "spam",
  "delete",
];

/**
 * where the phone's bottom bar puts each of `available` (the actions that would change
 * something), the same for threads, todos or both: its slots hold Done, Snooze, Pin and Label,
 * Move to inbox taking Done's slot and Wake now Snooze's wherever they apply, and a slot whose
 * action is missing drops out; Mark read, Spam and Delete go in its More sheet, after a Done or
 * Snooze so displaced.
 */
export function selectionBar(
  available: readonly SelectionBarAction[],
): SelectionBar {
  const has = (action: SelectionBarAction) => available.includes(action);
  const first = has("inbox") ? "inbox" : has("done") ? "done" : null;
  const second = has("wake") ? "wake" : has("snooze") ? "snooze" : null;
  const bar = [
    first,
    second,
    has("pin") ? "pin" : null,
    has("label") ? "label" : null,
  ].filter((action): action is SelectionBarAction => action !== null);
  return {
    bar,
    more: BAR_MORE.filter((action) => has(action) && !bar.includes(action)),
  };
}

/** one label chosen for selected threads and todos together: its state across them, and what choosing it writes. */
export type SelectionLabelChoice = {
  /** whether every thread carries it and every todo's text names it, some do, or none */
  state: LabelChoice["state"];
  /** threads choosing it puts it on */
  add: string[];
  /** threads choosing it takes it off */
  remove: string[];
  /** todos whose text choosing it changes, with their new text */
  edits: { id: string; text: string }[];
  /** whether there are todos and the label's name can't be a tag, so they keep their text */
  untaggable: boolean;
};

/**
 * the label `label` across `threads` (Gmail labels) and `todos` (a `#tag` in their text naming it):
 * checked when every thread carries it and every todo's text names it, when choosing it takes it off
 * all of them; otherwise it goes on those without it, threads and todos alike, todos that all name
 * it already keeping their text ({@link labelChoice}, `labelTagChoice`). When its name can't be a
 * tag the todos keep their text and the threads alone decide.
 */
export function selectionLabelChoice(
  threads: readonly SelectedThread[],
  todos: readonly { id: string; text: string }[],
  label: { id: string; name: string },
): SelectionLabelChoice {
  const threadChoice = labelChoice(threads, label.id);
  const tagChoice = labelTagChoice(todos, label.name);
  const untaggable = tagChoice.untaggable;
  // todos that can't take the label count for nothing: the threads alone say how it reads.
  const tagged = untaggable ? 0 : todos.length;
  const threadsAll = threads.length === 0 || threadChoice.state === "all";
  const todosAll = tagged === 0 || tagChoice.state === "all";
  if (threads.length + tagged > 0 && threadsAll && todosAll) {
    return {
      state: "all",
      add: [],
      remove: threadChoice.remove,
      edits: tagChoice.edits,
      untaggable,
    };
  } else {
    const none = threadChoice.state === "none" && tagChoice.state === "none";
    return {
      state: none ? "none" : "some",
      add: threadChoice.add,
      remove: [],
      edits: todosAll ? [] : tagChoice.edits,
      untaggable,
    };
  }
}

/** what the selection's bars offer, and how its toggles read. */
export type SelectionOffer = {
  /** the actions that would change something, as {@link selectionBar} places them */
  available: SelectionBarAction[];
  /** whether Pin pins (rather than unpins) */
  pinOn: boolean;
  /** whether Mark read marks unread (rather than read) */
  unreadOn: boolean;
  /** whether Spam reports spam (rather than taking it out) */
  spamOn: boolean;
  /** whether Delete moves threads out of the trash to the inbox */
  untrash: boolean;
};

const OFFER_ORDER: readonly SelectionBarAction[] = [
  "done",
  "inbox",
  "snooze",
  "wake",
  "pin",
  "label",
  "read",
  "spam",
  "delete",
];

/**
 * what the selection offers for `threads` and `todos` (a selected bundle's loaded ones among them):
 * threads and todos together get what both take ({@link selectionActions}), and each action only
 * where it would change one of them. Pin pins when something isn't pinned, or `bundlePins` (a
 * selected bundle's Pin all would pin, as when Gmail has more of it than were fetched).
 */
export function selectionOffer(
  threads: readonly SelectedThread[],
  todos: readonly SelectedTodo[],
  bundlePins: boolean,
): SelectionOffer {
  const offered = selectionActions(threads.length, todos.length);
  const offers = (action: SelectionAction) => offered.includes(action);
  const plan = selectionPlan(threads);
  const todoPlan = todoSelectionPlan(threads, todos);
  const inbox = inboxPlan(
    threads.map((thread) => ({
      id: thread.id,
      labelIds: thread.labelIds,
      snoozed: thread.status === "snoozed",
    })),
  );
  const shown: Record<SelectionBarAction, boolean> = {
    done: offers("done") && inbox.done.length + todoPlan.done.length > 0,
    inbox: offers("inbox") && inbox.inbox.length > 0,
    snooze:
      offers("snooze") && (threads.length > 0 || todoPlan.snooze.length > 0),
    wake: offers("wake") && plan.wake.length > 0,
    pin:
      offers("pin") &&
      todoPlan.pin.threads.length + todoPlan.pin.todos.length > 0,
    label: offers("label"),
    read: offers("read"),
    spam: offers("spam"),
    delete:
      offers("delete") &&
      todoPlan.delete.threads.length + todoPlan.delete.todos.length > 0,
  };
  return {
    available: OFFER_ORDER.filter((action) => shown[action]),
    pinOn: todoPlan.pin.on || bundlePins,
    unreadOn: plan.unread.on,
    spamOn: plan.spam.on,
    untrash: todoPlan.delete.untrash,
  };
}
