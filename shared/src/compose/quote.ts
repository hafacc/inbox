import { escapeHtml, MONTH_ABBREVIATIONS, trimLines, zeroPad } from "../format";
import type { Mailbox } from "./address";
import { normalizeNewlines } from "./encoding";

/** The message a reply quotes. */
export type QuotedMessage = {
  /** its sender (the first `From` mailbox) */
  from: Mailbox;
  /** when it was sent, epoch milliseconds (its `Date`, or Gmail's `internalDate`) */
  date: number;
  /** its plain-text body */
  text: string;
  /** its HTML body, or null to quote `text` in the HTML part too */
  html: string | null;
};

/** A body split into what the sender wrote and the quoted message trailing it. */
export type QuoteSplit = {
  /** everything before the quote; the whole input when there is none */
  body: string;
  /** the trailing quote, attribution line included, or null when none was found */
  quote: string | null;
};

const WEEKDAYS = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];

/** Inline style Gmail puts on its quote blockquote. */
export const QUOTE_BLOCKQUOTE_STYLE =
  "margin:0px 0px 0px 0.8ex;border-left:1px solid rgb(204,204,204);padding-left:1ex";

/**
 * The line above a quote, in the device's time zone and 24-hour time:
 * `On Mon, Nov 2, 2026 at 11:50, Maya Chen <maya.chen@gmail.example.com> wrote:`; without a name the
 * address alone in angle brackets (`On …, <maya@example.com> wrote:`).
 */
export function quoteAttribution(from: Mailbox, date: number): string {
  const when = new Date(date);
  const day = `${WEEKDAYS[when.getDay()]}, ${MONTH_ABBREVIATIONS[when.getMonth()]} ${when.getDate()}, ${when.getFullYear()}`;
  const time = `${zeroPad(when.getHours())}:${zeroPad(when.getMinutes())}`;
  const name = from.name.trim();
  const who = name === "" ? `<${from.email}>` : `${name} <${from.email}>`;
  return `On ${day} at ${time}, ${who} wrote:`;
}

function textLines(text: string): string[] {
  const trimmed = trimLines(text);
  return trimmed === "" ? [] : trimmed.split("\n");
}

/**
 * The quote for the plain-text part: the attribution, a blank line, then each line of the
 * original's text (trailing spaces and leading/trailing blank lines removed) as `> line`, a blank
 * line as `>`. Lines already quoted gain another level (`> > …`).
 */
export function quoteText(quote: QuotedMessage): string {
  const lines = textLines(quote.text).map((line) =>
    line === "" ? ">" : `> ${line}`,
  );
  const attribution = quoteAttribution(quote.from, quote.date);
  return lines.length === 0
    ? attribution
    : `${attribution}\n\n${lines.join("\n")}`;
}

// what `quotableHtml` removes: from each opening match to the next closing match after it.
const UNQUOTED_SPANS: readonly (readonly [RegExp, RegExp])[] = [
  [/<!doctype/gi, />/g],
  [/<!--/g, /-->/g],
  [/<head\b/gi, /<\/head\s*>/gi],
  [/<script\b/gi, /<\/script\s*>/gi],
  [/<\/?(?:html|body)\b/gi, />/g],
];

/**
 * `html` without each span from a match of `opening` to the next match of `closing` after it: what
 * replacing `opening[\s\S]*?closing` would give, in linear time, since once one span has no end no
 * later one has either.
 */
function removeSpans(html: string, opening: RegExp, closing: RegExp): string {
  let kept = "";
  let from = 0;
  opening.lastIndex = 0;
  for (
    let start = opening.exec(html);
    start !== null;
    start = opening.exec(html)
  ) {
    closing.lastIndex = start.index + start[0].length;
    const end = closing.exec(html);
    if (end === null) break;
    kept += html.slice(from, start.index);
    from = end.index + end[0].length;
    opening.lastIndex = from;
  }
  return kept + html.slice(from);
}

/**
 * The original's HTML as it goes inside the quote: the inside of `<body>` when there is one, with
 * the doctype, `<head>`, comments, scripts and `<html>`/`<body>` tags removed. Styles inside the
 * body stay. Takes time linear in the length of `html`.
 */
export function quotableHtml(html: string): string {
  let inner = html;
  const body = /<body\b/i.exec(html);
  const bodyTagEnd = body === null ? -1 : html.indexOf(">", body.index);
  if (bodyTagEnd >= 0) {
    const bodyEnd = /<\/body\s*>/gi;
    bodyEnd.lastIndex = bodyTagEnd + 1;
    inner = html.slice(
      bodyTagEnd + 1,
      bodyEnd.exec(html)?.index ?? html.length,
    );
  }
  return UNQUOTED_SPANS.reduce(
    (text, [opening, closing]) => removeSpans(text, opening, closing),
    inner,
  ).trim();
}

/**
 * The Content-IDs a quoted original's HTML refers to as `cid:` URLs, in order of first use, each
 * once: the reply must attach those inline parts of the original again (`ComposeInput.inlineImages`,
 * same Content-ID) or they show broken. Looks only at what `quotableHtml` keeps; a `cid:` URL ends
 * at a quote, whitespace, `)`, `>` or `;`, and is percent-decoded (RFC 2392; kept as is when that
 * fails). Empty for null.
 */
export function quotedContentIds(html: string | null): string[] {
  if (html === null) return [];
  const ids: string[] = [];
  for (const match of quotableHtml(html).matchAll(/\bcid:([^"'\s)>;]+)/gi)) {
    let id = match[1] ?? "";
    try {
      id = decodeURIComponent(id);
    } catch {}
    if (id !== "" && !ids.includes(id)) ids.push(id);
  }
  return ids;
}

/** Plain text as HTML for a quote: escaped, lines joined by `<br>`, in `<div dir="auto">`. */
function textAsHtml(text: string): string {
  return `<div dir="auto">${textLines(text).map(escapeHtml).join("<br>")}</div>`;
}

/**
 * The quote for the HTML part, in Gmail's markup so Gmail (and clients that know it) fold it away:
 * `<div class="gmail_quote gmail_quote_container">` holding `<div dir="ltr" class="gmail_attr">`
 * with the attribution and `<br>`, then `<blockquote class="gmail_quote" style="…">` holding the
 * original (`quotableHtml` of its HTML, or its text as HTML).
 */
export function quoteHtml(quote: QuotedMessage): string {
  const inner =
    quote.html === null ? textAsHtml(quote.text) : quotableHtml(quote.html);
  return (
    '<div class="gmail_quote gmail_quote_container">' +
    `<div dir="ltr" class="gmail_attr">${escapeHtml(quoteAttribution(quote.from, quote.date))}<br></div>` +
    `<blockquote class="gmail_quote" style="${QUOTE_BLOCKQUOTE_STYLE}">${inner}</blockquote>` +
    "</div>"
  );
}

const ORIGINAL_MESSAGE = /^-{2,}\s*Original Message\s*-{2,}$/i;

/**
 * Find the quote trailing a plain-text body.
 *
 * A quote is the last run of lines starting with `>` (blank lines allowed inside), with nothing but
 * blank lines after it, under an attribution: the nearest non-blank line above it, ending in `:`
 * and not itself quoted (two lines when the attribution wrapped: the line above starts with `On `
 * and this one doesn't). Outlook's `-----Original Message-----` line starts a quote that runs to
 * the end. The body keeps everything above, trailing blank lines removed. Without an attribution,
 * or when the body above would be blank, there is no quote.
 */
export function splitQuotedText(text: string): QuoteSplit {
  const lines = normalizeNewlines(text).split("\n");
  const isBlank = (index: number) => (lines[index] ?? "").trim() === "";
  const bodyBefore = (index: number) =>
    lines.slice(0, index).join("\n").replace(/\s+$/, "");
  const split = (index: number): QuoteSplit => {
    const body = bodyBefore(index);
    return body.trim() === ""
      ? { body: text, quote: null }
      : {
          body,
          quote: lines.slice(index).join("\n").replace(/\s+$/, ""),
        };
  };

  const outlook = lines.findIndex((line) => ORIGINAL_MESSAGE.test(line.trim()));
  if (outlook >= 0) return split(outlook);

  let end = lines.length - 1;
  while (end >= 0 && isBlank(end)) end--;
  let start = end + 1;
  for (let index = end; index >= 0; index--) {
    const line = lines[index] ?? "";
    if (line.startsWith(">")) start = index;
    else if (line.trim() !== "") break;
  }
  if (start > end) return { body: text, quote: null };

  let attribution = start - 1;
  while (attribution >= 0 && isBlank(attribution)) attribution--;
  const line = (lines[attribution] ?? "").trim();
  if (attribution < 0 || !line.endsWith(":")) {
    return { body: text, quote: null };
  }
  const above = (lines[attribution - 1] ?? "").trim();
  if (!/^On\s/.test(line) && /^On\s/.test(above)) attribution--;
  return split(attribution);
}

// quote markers, each tried at an opening div or blockquote tag (the sticky index).
const QUOTE_MARKERS: readonly RegExp[] = [
  /<(div|blockquote)\b[^>]*\bclass\s*=\s*["'][^"']*\bgmail_quote(?:_container)?\b[^>]*>/iy,
  /<(blockquote)\b[^>]*\btype\s*=\s*["']?cite\b[^>]*>/iy,
  /<(div)\b[^>]*\bclass\s*=\s*["'][^"']*\b(?:moz-cite-prefix|yahoo_quoted)\b[^>]*>/iy,
  /<(div)\b[^>]*\bid\s*=\s*["']?(?:divRplyFwdMsg|appendonsend)\b[^>]*>/iy,
];
const OUTLOOK_MARKER = /divRplyFwdMsg|appendonsend/i;
// a div or blockquote tag at the sticky index, `/` captured on a closing tag.
const ELEMENT_TAG = /<(\/?)(div|blockquote)\b/iy;
const RAW_TEXT_TAG = /<(style|script)\b/iy;
const RAW_TEXT_ENDS: Readonly<Record<string, RegExp>> = {
  style: /<\/style\s*>/gi,
  script: /<\/script\s*>/gi,
};
const SPACE_ENTITY = /&nbsp;|&#160;/iy;

type QuoteMarker = {
  /** index of the opening tag */
  start: number;
  /** index just past the tag closing the element, or the end of the body */
  end: number;
  /** whether the quote runs to the end of the body whatever follows (Outlook) */
  toEnd: boolean;
};

/** what `splitQuotedHtml` needs of a body, read in one pass. */
type HtmlOutline = {
  /** quote markers in order */
  markers: QuoteMarker[];
  /** count of visible characters before each index, one entry past the end */
  visibleBefore: Int32Array;
};

/**
 * read a body's quote markers and visible text in one linear pass. A tag runs from `<` to the next
 * `>`; `<style>` and `<script>` elements, tags, `&nbsp;` and whitespace are invisible. An element
 * ends at its matching close tag, counting nested tags of the same name.
 */
function outlineHtml(html: string): HtmlOutline {
  const markers: QuoteMarker[] = [];
  const visibleBefore = new Int32Array(html.length + 1);
  // per element name, the open elements: a marker's index in `markers`, or -1.
  const open: Record<string, number[]> = { div: [], blockquote: [] };
  // once a raw-text element has no end, none later has one either.
  const unclosed = new Set<string>();
  let visible = 0;
  let index = 0;
  // past the last `>`, no `<` starts a tag.
  const lastTagEnd = html.lastIndexOf(">");
  const skip = (to: number) => {
    visibleBefore.fill(visible, index + 1, to + 1);
    index = to;
  };
  while (index < html.length) {
    const char = html[index]!;
    if (char === "<" && index < lastTagEnd) {
      const tagEnd = html.indexOf(">", index) + 1;
      RAW_TEXT_TAG.lastIndex = index;
      const rawName = RAW_TEXT_TAG.exec(html)?.[1]?.toLowerCase();
      if (rawName !== undefined && !unclosed.has(rawName)) {
        const ends = RAW_TEXT_ENDS[rawName]!;
        ends.lastIndex = index + rawName.length + 1;
        const end = ends.exec(html);
        if (end !== null) {
          skip(end.index + end[0].length);
          continue;
        }
        unclosed.add(rawName);
      }
      ELEMENT_TAG.lastIndex = index;
      const element = ELEMENT_TAG.exec(html);
      if (element !== null) {
        const name = element[2]!.toLowerCase();
        const stack = open[name]!;
        if (element[1] === "/") {
          const closed = stack.pop();
          if (closed !== undefined && closed >= 0)
            markers[closed]!.end = tagEnd;
        } else {
          let marker: RegExpExecArray | null = null;
          for (const pattern of QUOTE_MARKERS) {
            pattern.lastIndex = index;
            marker ??= pattern.exec(html);
          }
          if (marker === null) {
            stack.push(-1);
          } else {
            stack.push(markers.length);
            markers.push({
              start: index,
              end: html.length,
              toEnd: OUTLOOK_MARKER.test(marker[0]),
            });
          }
        }
      }
      skip(tagEnd);
      continue;
    }
    if (char === "&") {
      SPACE_ENTITY.lastIndex = index;
      if (SPACE_ENTITY.test(html)) {
        skip(index + 6);
        continue;
      }
    }
    if (!/\s/.test(char)) visible++;
    index++;
    visibleBefore[index] = visible;
  }
  return { markers, visibleBefore };
}

/**
 * Find the quote trailing an HTML body, by the markup mail clients put around one: Gmail's
 * `gmail_quote` (or `gmail_quote_container`) div or blockquote, Apple Mail's and Thunderbird's
 * `<blockquote type="cite">`, Thunderbird's `moz-cite-prefix` and Yahoo's `yahoo_quoted` divs, and
 * Outlook's `divRplyFwdMsg` / `appendonsend` divs. The quote starts at the first such element
 * after which every bit of visible text lies inside other such elements (so Apple Mail's separate
 * attribution blockquote goes with the quote, while an inline reply's interleaved answers stop it);
 * Outlook's markers start a quote that runs to the end whatever follows.
 *
 * The split is plain string slicing at the element's opening tag, so either half may hold
 * unbalanced tags; render each through the HTML sanitizer, which balances them. When the body
 * before would have no visible text, there is no quote. Either way the body ends at its last
 * visible content (`trimTrailingBlankHtml`), so the line break mail puts before a quote doesn't
 * show as a blank line. Takes time about linear in the body's length, whatever it holds.
 */
export function splitQuotedHtml(html: string): QuoteSplit {
  const { markers, visibleBefore } = outlineHtml(html);
  const hasVisible = (from: number, to: number) =>
    visibleBefore[to]! > visibleBefore[from]!;
  // the first marker starting at or after `position`.
  const markerFrom = (position: number): number => {
    let low = 0;
    let high = markers.length;
    while (low < high) {
      const middle = (low + high) >>> 1;
      if (markers[middle]!.start < position) low = middle + 1;
      else high = middle;
    }
    return low;
  };
  // Whether only quotes follow a marker's element. The walk from one marker reaches the next
  // marker after it and then goes on exactly as that marker's own walk does, so answers are shared.
  const quotesOnly: (boolean | undefined)[] = [];
  const onlyQuotesAfter = (index: number): boolean => {
    const chain: number[] = [];
    let current = index;
    let answer: boolean | undefined;
    while (answer === undefined) {
      const known = quotesOnly[current];
      if (known !== undefined) {
        answer = known;
        break;
      }
      chain.push(current);
      const cursor = markers[current]!.end;
      const next = markerFrom(cursor);
      const nextMarker = markers[next];
      if (nextMarker === undefined) {
        answer = !hasVisible(cursor, html.length);
      } else if (hasVisible(cursor, nextMarker.start)) {
        answer = false;
      } else if (nextMarker.toEnd) {
        answer = true;
      } else {
        current = next;
      }
    }
    for (const visited of chain) quotesOnly[visited] = answer;
    return answer;
  };
  for (const [index, marker] of markers.entries()) {
    if (!marker.toEnd && !onlyQuotesAfter(index)) continue;
    return hasVisible(0, marker.start)
      ? {
          body: trimTrailingBlankHtml(html.slice(0, marker.start)),
          quote: html.slice(marker.start),
        }
      : { body: trimTrailingBlankHtml(html), quote: null };
  }
  return { body: trimTrailingBlankHtml(html), quote: null };
}

// Elements that are blank when they hold nothing visible, unless sized or colored by attributes.
const BLANK_ELEMENTS = new Set([
  "div",
  "p",
  "span",
  "font",
  "b",
  "i",
  "u",
  "strong",
  "em",
]);
// tags read at a sticky index; each counts only when it ends where the tag being read does.
const OPENING_TAG =
  /<([a-z]+)\b(?:[^>]*?\s(style|height|bgcolor|background)\s*=)?[^>]*>/iy;
const CLOSING_TAG = /<\/([a-z]+)\s*>/iy;
const LINE_BREAK = /<br\b[^>]*>/iy;
// each six characters long.
const SPACE_ENTITY_BEFORE = /&nbsp;|&#160;|&#xa0;/iy;

/** whether `pattern` matches `html` exactly from `start` to `end`, and the match if so. */
function tagAt(
  pattern: RegExp,
  html: string,
  start: number,
  end: number,
): RegExpExecArray | null {
  pattern.lastIndex = start;
  const match = pattern.exec(html);
  return match !== null && pattern.lastIndex === end ? match : null;
}

/** whether `html` from `start` to `end` opens a blank element named `name` (any such name when omitted). */
function opensBlank(
  html: string,
  start: number,
  end: number,
  name?: string,
): boolean {
  const match = tagAt(OPENING_TAG, html, start, end);
  const tagName = match?.[1]?.toLowerCase();
  return (
    tagName !== undefined &&
    BLANK_ELEMENTS.has(tagName) &&
    (name === undefined || tagName === name) &&
    match?.[2] === undefined
  );
}

/**
 * where `html` up to `end` stops once trailing blanks are cut. Walks back without recursion: each
 * closed blank element entered is a frame holding its name and where the cut stood before it, and
 * inside one only line breaks, blanks and closed blank elements are cut, not opening tags.
 */
function blankStart(html: string, end: number): number {
  const frames: { name: string; cut: number }[] = [];
  let cut = end;
  for (;;) {
    for (;;) {
      while (cut > 0 && /\s/.test(html[cut - 1]!)) cut--;
      SPACE_ENTITY_BEFORE.lastIndex = cut - 6;
      if (cut < 6 || !SPACE_ENTITY_BEFORE.test(html)) break;
      cut -= 6;
    }
    let reached = cut;
    const tagStart =
      html[cut - 1] === ">" ? html.lastIndexOf("<", cut - 1) : -1;
    if (tagStart >= 0) {
      if (
        tagAt(LINE_BREAK, html, tagStart, cut) !== null ||
        (frames.length === 0 && opensBlank(html, tagStart, cut))
      ) {
        cut = tagStart;
        continue;
      }
      const closing = tagAt(
        CLOSING_TAG,
        html,
        tagStart,
        cut,
      )?.[1]?.toLowerCase();
      if (closing !== undefined && BLANK_ELEMENTS.has(closing)) {
        frames.push({ name: closing, cut });
        cut = tagStart;
        continue;
      }
    }
    // the innermost element entered is cut whole when its opening tag ends at the blanks before
    // its closing tag; otherwise everything is kept from where the cut stood before it.
    for (;;) {
      const frame = frames.pop();
      if (frame === undefined) return reached;
      const openStart =
        html[reached - 1] === ">" ? html.lastIndexOf("<", reached - 1) : -1;
      if (openStart >= 0 && opensBlank(html, openStart, reached, frame.name)) {
        cut = openStart;
        break;
      }
      reached = frame.cut;
    }
  }
}

/**
 * HTML without the blank lines at its end: trailing whitespace, `&nbsp;`, `<br>`s, and `div`, `p`,
 * `span`, `font`, `b`, `i`, `u`, `strong` and `em` elements holding only those, left open or closed.
 * An element with a `style`, `height`, `bgcolor` or `background` attribute counts as drawn and stays.
 */
export function trimTrailingBlankHtml(html: string): string {
  return html.slice(0, blankStart(html, html.length));
}
