import { expect, test } from "bun:test";
import { labelTags } from "@inbox/shared/todos";
import {
  DONE_QUERY,
  filteredView,
  listOptions,
  moreThreads,
  sameView,
  searchLabelName,
  searchOriginAfter,
  settingsSections,
  type View,
  viewKey,
} from "./views";

test("each view has its own key and Gmail query", () => {
  expect(viewKey({ kind: "label", labelId: "Label_1" })).toBe("label:Label_1");
  expect(sameView({ kind: "inbox" }, { kind: "inbox" })).toBe(true);
  expect(sameView({ kind: "inbox" }, { kind: "done" })).toBe(false);
  expect(listOptions({ kind: "inbox" })).toEqual({ labelIds: ["INBOX"] });
  expect(listOptions({ kind: "snoozed" })).toBeNull();
  expect(listOptions({ kind: "done" })).toEqual({ q: DONE_QUERY });
  expect(DONE_QUERY).toBe("-in:inbox -in:spam -in:trash -in:sent -in:draft");
  expect(listOptions({ kind: "spam" })).toEqual({
    labelIds: ["SPAM"],
    includeSpamTrash: true,
  });
  expect(listOptions({ kind: "search", query: "from:maya" })).toEqual({
    q: "from:maya",
  });
  expect(listOptions({ kind: "search", query: "is:snoozed lease" })).toEqual({
    q: "lease",
  });
  expect(listOptions({ kind: "search", query: "is:snoozed" })).toBeNull();
  expect(listOptions({ kind: "search", query: "is:todo milk" })).toBeNull();
  expect(listOptions({ kind: "search", query: "-is:todo" })).toEqual({
    q: "",
  });
  expect(listOptions({ kind: "search", query: "in:spam lottery" })).toEqual({
    q: "in:spam lottery",
    includeSpamTrash: true,
  });
  expect(listOptions({ kind: "settings", section: "filters" })).toBeNull();
  expect(viewKey({ kind: "settings", section: "filters" })).toBe(
    "settings:filters",
  );
});

test("each view of threads maps to its filter's view, others to none", () => {
  expect(filteredView({ kind: "inbox" })).toEqual({ kind: "inbox" });
  expect(filteredView({ kind: "label", labelId: "Label_1" })).toEqual({
    kind: "label",
    labelId: "Label_1",
  });
  expect(filteredView({ kind: "search", query: "lease" })).toEqual({
    kind: "search",
    query: "lease",
  });
  expect(filteredView({ kind: "todos" })).toBeNull();
  expect(filteredView({ kind: "outbox" })).toBeNull();
});

test("a search's #name naming a label runs as its label: term", () => {
  const labels = labelTags([{ id: "L1", name: "Home", type: "user" }]);
  const view: View = { kind: "search", query: "#Home milk" };
  expect(listOptions(view, labels)).toEqual({ q: "label:home milk" });
  expect(listOptions(view)).toBeNull();
  expect(filteredView(view, labels)).toEqual({
    kind: "search",
    query: "label:home milk",
  });
  expect(viewKey(view)).toBe("search:#Home milk");
});

test("a label's search name is lower case with dashes for spaces and slashes", () => {
  expect(searchLabelName("Work/Big Project")).toBe("work-big-project");
});

test("leaving search returns to the view it was started from", () => {
  const label: View = { kind: "label", labelId: "Label_1" };
  const first: View = { kind: "search", query: "from:maya" };
  const second: View = { kind: "search", query: "lease" };
  let origin: View = { kind: "inbox" };
  origin = searchOriginAfter(label, first, origin);
  expect(origin).toEqual(label);
  origin = searchOriginAfter(first, second, origin);
  expect(origin).toEqual(label);
  origin = searchOriginAfter(second, { kind: "done" }, origin);
  expect(origin).toEqual(label);
  expect(searchOriginAfter({ kind: "done" }, first, origin)).toEqual({
    kind: "done",
  });
});

test("a view that asks Gmail for nothing has no more threads to load", () => {
  const tags = labelTags([]);
  const tagOnly: View = { kind: "search", query: "#inbox" };
  expect(moreThreads(tagOnly, tags, undefined)).toBe(false);
  const words: View = { kind: "search", query: "lunch" };
  expect(moreThreads(words, tags, undefined)).toBe(true);
  expect(moreThreads(words, tags, { loaded: true, nextPageToken: null })).toBe(
    false,
  );
  expect(
    moreThreads(words, tags, { loaded: true, nextPageToken: "next" }),
  ).toBe(true);
});

test("settings list Encryption only while it is shown", () => {
  const shown = (encryption: boolean) =>
    settingsSections(encryption).map((entry) => entry.section);
  expect(shown(true)).toContain("encryption");
  expect(shown(false)).not.toContain("encryption");
  expect(shown(false)).toContain("general");
});
