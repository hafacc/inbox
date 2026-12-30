// latr's `#tags`, ported from latr's web/src/lib/utils/tags.ts with the changes
// `noUncheckedIndexedAccess` needs; unlike latr, a tag doesn't nest (`/` ends it), the tag being
// typed ends at the caret whatever follows it, and suggestions put the tags the user last typed or
// applied first rather than the most used.
// shared/testdata/tag-fixtures.json and tag-complete-fixtures.json started as latr's, with those
// changes.

/** A `#tag`, as UTF-16 offsets covering the `#` and the name. */
export type TagSpan = { start: number; end: number };

const NAME_CHAR = /[\p{L}\p{Nd}\p{M}_-]/u;
const LETTER = /\p{L}/u;
const LEADING_LETTER = /^\p{L}/u;
const WHITESPACE = /\s/u;
const OPENERS = new Set(["(", "[", "{", '"', "'", "*", "_", "“", "‘", "«"]);
const TRAILING = new Set(["_", "-"]);

function startsTag(prev: string | undefined): boolean {
  return prev === undefined || WHITESPACE.test(prev) || OPENERS.has(prev);
}

/** Every `#tag` in `text`: a `#` at a word start followed by a name that starts with a letter. */
export function parseTags(text: string): TagSpan[] {
  if (!text.includes("#")) return [];
  const tags: TagSpan[] = [];
  let index = 0;
  while (index < text.length) {
    if (text[index] !== "#" || !startsTag(text[index - 1])) {
      index++;
      continue;
    }
    let end = index + 1;
    let lastKept = index + 1;
    const first = text.codePointAt(end);
    const leadingLetter =
      first !== undefined && LETTER.test(String.fromCodePoint(first));
    while (end < text.length) {
      const char = String.fromCodePoint(text.codePointAt(end) as number);
      if (!NAME_CHAR.test(char)) break;
      end += char.length;
      if (!TRAILING.has(char)) lastKept = end;
    }
    if (leadingLetter) tags.push({ start: index, end: lastKept });
    index = Math.max(end, index + 1);
  }
  return tags;
}

/** A `#tag` being typed: `start` is its `#`, the caret ends the name typed so far. */
export type TypedTag = { start: number; prefix: string };

/** The tag being typed at the caret: from its `#` to the caret, whatever follows; the name may still be empty, and starts with a letter. */
export function typingTag(text: string, caret: number): TypedTag | null {
  if (caret <= 0) return null;
  const start = text.lastIndexOf("#", caret - 1);
  if (start < 0 || !startsTag(text[start - 1])) return null;
  const prefix = text.slice(start + 1, caret);
  const first = prefix.codePointAt(0);
  if (first !== undefined && !LETTER.test(String.fromCodePoint(first))) {
    return null;
  }
  for (const char of prefix) {
    if (!NAME_CHAR.test(char)) return null;
  }
  return { start, prefix };
}

/** Tag names (without `#`) by lowercased name: the first spelling seen and how many texts use it. */
export type TagCounts = Map<string, { name: string; count: number }>;

/** How many of `texts` use each tag; a text counts once per tag. */
export function countTags(texts: Iterable<string>): TagCounts {
  const counts: TagCounts = new Map();
  for (const text of texts) {
    for (const name of tagNames(text)) {
      const key = name.toLowerCase();
      const entry = counts.get(key);
      if (entry) entry.count++;
      else counts.set(key, { name, count: 1 });
    }
  }
  return counts;
}

/** A text that may hold tags, and when it last changed (epoch milliseconds), as a todo has. */
export type TaggedText = { text: string; modifiedAt: number };

/** Tag names (without `#`) by lowercased name: the first spelling seen and when a text last used it. */
export type TagUses = Map<string, { name: string; usedAt: number }>;

/** When each tag was last used: the newest `modifiedAt` of the `texts` holding it. */
export function tagUses(texts: Iterable<TaggedText>): TagUses {
  const uses: TagUses = new Map();
  for (const { text, modifiedAt } of texts) {
    for (const name of tagNames(text)) {
      const key = name.toLowerCase();
      const entry = uses.get(key);
      if (entry) entry.usedAt = Math.max(entry.usedAt, modifiedAt);
      else uses.set(key, { name, usedAt: modifiedAt });
    }
  }
  return uses;
}

function tagNames(text: string): Set<string> {
  const seen = new Map<string, string>();
  for (const tag of parseTags(text)) {
    const name = text.slice(tag.start + 1, tag.end);
    const key = name.toLowerCase();
    if (!seen.has(key)) seen.set(key, name);
  }
  return new Set(seen.values());
}

const NOT_KEY_CHARS = /[^\p{L}\p{Nd}\p{M}_]+/gu;
const KEY_EDGES = /^[-_]+|[-_]+$/g;

/**
 * The key a tag name (without `#`) or a label name matches by: lower case, each run of anything
 * but letters, digits, marks and `_` as one `-`, `-` and `_` trimmed from the ends. `Read Later`
 * and `read--later` both give `read-later`.
 */
export function tagKey(name: string): string {
  return name.toLowerCase().replace(NOT_KEY_CHARS, "-").replace(KEY_EDGES, "");
}

/**
 * when the user last typed or applied each tag or label, by {@link tagKey}: epoch milliseconds.
 * Synced across devices (`users/{uid}/meta/tagUses`) and kept to {@link TAG_RECORD_LIMIT} entries.
 */
export type TagRecord = Readonly<Record<string, number>>;

/** the most entries {@link recordTags} keeps in a {@link TagRecord}. */
export const TAG_RECORD_LIMIT = 300;

/**
 * known tags starting with `prefix` (ignoring case), the ones in `recent` first, the latest there
 * first; then the rest most recently used first, then by name.
 *
 * `ownText` is the saved text of the todo being edited: its tags are left out, being there
 * already (and so is the half-typed one it holds). A tag spelled exactly as typed is left out too.
 * `offered` adds tags no text uses yet (the user's labels as tags), after every tag in use that
 * `recent` doesn't hold; one that matches a tag in use or in `ownText` (by {@link tagKey}) is left
 * out. `recent` is looked up by {@link tagKey}; an empty one leaves the order to the texts alone.
 */
export function suggestTags(
  uses: TagUses,
  ownText: string,
  prefix: string,
  limit = 5,
  offered: readonly string[] = [],
  recent: TagRecord = {},
): string[] {
  const ownNames = [...tagNames(ownText)];
  const own = new Set(ownNames.map((name) => name.toLowerCase()));
  const wanted = prefix.toLowerCase();
  const matches: {
    name: string;
    key: string;
    recentAt: number | null;
    usedAt: number | null;
  }[] = [];
  const recentAt = (name: string): number | null => {
    const key = tagKey(name);
    return Object.hasOwn(recent, key) ? (recent[key] ?? null) : null;
  };
  for (const [key, { name, usedAt }] of uses) {
    if (!own.has(key) && key.startsWith(wanted) && key !== wanted) {
      matches.push({ name, key, recentAt: recentAt(name), usedAt });
    }
  }
  const taken = new Set([
    ...ownNames.map(tagKey),
    ...[...uses.values()].map((entry) => tagKey(entry.name)),
  ]);
  for (const name of offered) {
    const key = name.toLowerCase();
    const matchKey = tagKey(name);
    if (taken.has(matchKey)) continue;
    taken.add(matchKey);
    if (key.startsWith(wanted) && key !== wanted) {
      matches.push({ name, key, recentAt: recentAt(name), usedAt: null });
    }
  }
  matches.sort(
    (left, right) =>
      compareUse(right.recentAt, left.recentAt) ||
      compareUse(right.usedAt, left.usedAt) ||
      (left.key < right.key ? -1 : left.key > right.key ? 1 : 0),
  );
  return matches.slice(0, limit).map((match) => match.name);
}

// Orders uses oldest first, never used (null) before any.
function compareUse(left: number | null, right: number | null): number {
  if (left === right) return 0;
  if (left === null) return -1;
  if (right === null) return 1;
  return left < right ? -1 : 1;
}

/** the tags of `after` that `before` hasn't (matched by {@link tagKey}), as `after` spells them, in order. */
export function gainedTags(before: string, after: string): string[] {
  const had = new Set([...tagNames(before)].map(tagKey));
  return [...tagNames(after)].filter((name) => !had.has(tagKey(name)));
}

/** what {@link recordTags} changes in a {@link TagRecord}. */
export type TagRecordChange = {
  /** the keys to set to the time of use, each once, in the order first named */
  set: string[];
  /** the keys to remove, oldest first, to keep the record within its limit */
  drop: string[];
};

/**
 * record that the user typed or applied the tags or labels `names` just now: each one's
 * {@link tagKey} is set, a name whose key doesn't start with a letter left out, and the oldest other entries
 * (ties by key) dropped past `limit`.
 */
export function recordTags(
  record: TagRecord,
  names: readonly string[],
  limit = TAG_RECORD_LIMIT,
): TagRecordChange {
  const set = [
    ...new Set(names.map(tagKey).filter((key) => LEADING_LETTER.test(key))),
  ];
  const fresh = new Set(set);
  const kept = Object.entries(record).filter(([key]) => !fresh.has(key));
  const over = kept.length + set.length - limit;
  if (over <= 0) {
    return { set, drop: [] };
  } else {
    kept.sort(([leftKey, leftAt], [rightKey, rightAt]) =>
      leftAt !== rightAt
        ? leftAt - rightAt
        : leftKey < rightKey
          ? -1
          : leftKey > rightKey
            ? 1
            : 0,
    );
    return { set, drop: kept.slice(0, over).map(([key]) => key) };
  }
}

/** `record` with a {@link recordTags} change applied, its keys set to `now`. */
export function withTagRecord(
  record: TagRecord,
  change: TagRecordChange,
  now: number,
): TagRecord {
  const next: Record<string, number> = { ...record };
  for (const key of change.drop) delete next[key];
  for (const key of change.set) next[key] = now;
  return next;
}

/** `text` with the typed tag replaced by `#name` and a space, caret after the space. */
export function completeTag(
  text: string,
  typed: TypedTag,
  caret: number,
  name: string,
): { text: string; caret: number } {
  const before = text.slice(0, typed.start);
  const after = text.slice(caret);
  const tag = `#${name}`;
  if (after.startsWith(" ")) {
    return {
      text: before + tag + after,
      caret: before.length + tag.length + 1,
    };
  } else {
    return {
      text: `${before}${tag} ${after}`,
      caret: before.length + tag.length + 1,
    };
  }
}
