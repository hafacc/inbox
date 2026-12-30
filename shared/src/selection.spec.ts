import { describe, expect, test } from "bun:test";
import { readFileSync } from "node:fs";
import {
  allSelected,
  keepShown,
  type LabelChoice,
  labelChoice,
  pickInBundle,
  type SelectedThread,
  type SelectedTodo,
  type SelectionAction,
  type SelectionBarAction,
  type SelectionLabelChoice,
  type SelectionOffer,
  type SelectionPlan,
  type SetAction,
  selectAll,
  selectionActions,
  selectionAfter,
  selectionBar,
  selectionCategory,
  selectionLabelChoice,
  selectionOffer,
  selectionPlan,
  selectRange,
  type TodoSelectionPlan,
  todoSelectionPlan,
  toggleSelected,
} from "./selection";

type Fixtures = {
  toggle: { name: string; selected: string[]; id: string; expect: string[] }[];
  range: {
    name: string;
    selected: string[];
    order: string[];
    anchor: string | null;
    id: string;
    expect: string[];
  }[];
  keepShown: {
    name: string;
    selected: string[];
    shown: string[];
    expect: string[];
  }[];
  after: Record<SetAction, "clear" | "keep">;
  plan: { name: string; threads: SelectedThread[]; expect: SelectionPlan }[];
  label: {
    name: string;
    threads: SelectedThread[];
    labelId: string;
    expect: LabelChoice;
  }[];
  category: {
    name: string;
    threads: SelectedThread[];
    expect: string | null;
  }[];
  todos: {
    name: string;
    threads: SelectedThread[];
    todos: SelectedTodo[];
    expect: TodoSelectionPlan;
  }[];
  all: {
    name: string;
    selected: string[];
    shown: string[];
    all: boolean;
    expect: string[];
  }[];
  bundlePick: {
    name: string;
    selected: string[];
    bundleRows: string[];
    id: string;
    expect: string[];
  }[];
  actions: {
    name: string;
    threads: number;
    todos: number;
    expect: SelectionAction[];
  }[];
  bar: {
    name: string;
    available: SelectionBarAction[];
    bar: SelectionBarAction[];
    more: SelectionBarAction[];
  }[];
  offer: {
    name: string;
    threads: SelectedThread[];
    todos: SelectedTodo[];
    bundlePins: boolean;
    expect: SelectionOffer;
  }[];
  selectionLabel: {
    name: string;
    threads: SelectedThread[];
    texts: string[];
    label: { id: string; name: string };
    expect: SelectionLabelChoice;
  }[];
};

const fixtures = JSON.parse(
  readFileSync(
    new URL("../testdata/selection-fixtures.json", import.meta.url),
    "utf8",
  ),
) as Fixtures;

describe("selection fixtures (must match Android)", () => {
  for (const { name, selected, id, expect: want } of fixtures.toggle) {
    test(`toggle: ${name}`, () => {
      expect(toggleSelected(selected, id)).toEqual(want);
    });
  }
  for (const {
    name,
    selected,
    order,
    anchor,
    id,
    expect: want,
  } of fixtures.range) {
    test(`range: ${name}`, () => {
      expect(selectRange(selected, order, anchor, id)).toEqual(want);
    });
  }
  for (const { name, selected, shown, expect: want } of fixtures.keepShown) {
    test(`keepShown: ${name}`, () => {
      expect(keepShown(selected, shown)).toEqual(want);
    });
  }
  for (const [action, want] of Object.entries(fixtures.after)) {
    test(`after: ${action}`, () => {
      expect(selectionAfter(action as SetAction)).toBe(want);
    });
  }
  for (const { name, threads, expect: want } of fixtures.plan) {
    test(`plan: ${name}`, () => {
      expect(selectionPlan(threads)).toEqual(want);
    });
  }
  for (const { name, threads, labelId, expect: want } of fixtures.label) {
    test(`label: ${name}`, () => {
      expect(labelChoice(threads, labelId)).toEqual(want);
    });
  }
  for (const { name, threads, expect: want } of fixtures.category) {
    test(`category: ${name}`, () => {
      expect(selectionCategory(threads)).toBe(want);
    });
  }
  for (const { name, threads, todos, expect: want } of fixtures.todos) {
    test(`todos: ${name}`, () => {
      expect(todoSelectionPlan(threads, todos)).toEqual(want);
    });
  }
  for (const { name, selected, shown, all, expect: want } of fixtures.all) {
    test(`all: ${name}`, () => {
      expect(allSelected(selected, shown)).toBe(all);
      expect(selectAll(selected, shown)).toEqual(want);
    });
  }
  for (const {
    name,
    selected,
    bundleRows,
    id,
    expect: want,
  } of fixtures.bundlePick) {
    test(`bundlePick: ${name}`, () => {
      expect(pickInBundle(selected, bundleRows, id)).toEqual(want);
    });
  }
  for (const { name, threads, todos, expect: want } of fixtures.actions) {
    test(`actions: ${name}`, () => {
      expect(selectionActions(threads, todos)).toEqual(want);
    });
  }
  for (const { name, available, bar, more } of fixtures.bar) {
    test(`bar: ${name}`, () => {
      expect(selectionBar(available)).toEqual({ bar, more });
    });
  }
  for (const {
    name,
    threads,
    todos,
    bundlePins,
    expect: want,
  } of fixtures.offer) {
    test(`offer: ${name}`, () => {
      expect(selectionOffer(threads, todos, bundlePins)).toEqual(want);
    });
  }
  for (const {
    name,
    threads,
    texts,
    label,
    expect: want,
  } of fixtures.selectionLabel) {
    test(`selectionLabel: ${name}`, () => {
      const todos = texts.map((text, position) => ({
        id: `t${position}`,
        text,
      }));
      expect(selectionLabelChoice(threads, todos, label)).toEqual(want);
    });
  }
});
