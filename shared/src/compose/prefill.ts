// A new message another app asks for: a `mailto:` link's fields, or a share's. Android's `:core`
// and Apple's InboxCore port this and run `testdata/prefill-fixtures.json`.

import { type Person, parseAddressList } from "../mime";
import { addressKey, isEmailAddress, isPlainAddress } from "./plain-address";

/** What another app asks a new message to start with. */
export type ComposePrefill = {
  /** `To` */
  to: Person[];
  /** `Cc` */
  cc: Person[];
  /** `Bcc` */
  bcc: Person[];
  /** subject, on one line */
  subject: string;
  /** body text */
  body: string;
};

/** A prefill with nothing in it. */
export const EMPTY_PREFILL: ComposePrefill = {
  to: [],
  cc: [],
  bcc: [],
  subject: "",
  body: "",
};

/** The deliverable addresses in `lists` (each an address header value), once each, in order. */
export function prefillAddresses(lists: string[]): Person[] {
  return onceEach(
    lists
      .flatMap((list) => parseAddressList(list))
      .filter(
        (person) =>
          isPlainAddress(person.email) && isEmailAddress(person.email),
      ),
  );
}

/**
 * A `mailto:` URI (RFC 6068) as a new message's start, or null when `uri` isn't one. The addresses
 * before `?` and in `to=` go to To, `cc=` and `bcc=` to Cc and Bcc; `subject=` and `body=` fill
 * those. Addresses that aren't deliverable are dropped, and the subject is kept to one line.
 */
export function parseMailtoPrefill(uri: string): ComposePrefill | null {
  const trimmed = uri.trim();
  if (!/^mailto:/i.test(trimmed)) return null;
  const rest = trimmed.slice("mailto:".length);
  const query = rest.indexOf("?");
  const to = [percentDecodedLossy(query < 0 ? rest : rest.slice(0, query))];
  const cc: string[] = [];
  const bcc: string[] = [];
  let subject = "";
  let body = "";
  const pairs = query < 0 ? [] : rest.slice(query + 1).split("&");
  for (const pair of pairs) {
    const equals = pair.indexOf("=");
    if (equals < 0) continue;
    const value = percentDecodedLossy(pair.slice(equals + 1));
    switch (pair.slice(0, equals).toLowerCase()) {
      case "to":
        to.push(value);
        break;
      case "cc":
        cc.push(value);
        break;
      case "bcc":
        bcc.push(value);
        break;
      case "subject":
        subject = value;
        break;
      case "body":
        body = value;
        break;
    }
  }
  return {
    to: prefillAddresses(to),
    cc: prefillAddresses(cc),
    bcc: prefillAddresses(bcc),
    subject: oneLine(subject),
    body,
  };
}

/**
 * A share's fields added to a `mailto:` link's (`link`, when the share had one): addresses joined
 * once each, the share's subject over the link's, and the two bodies one after the other.
 */
export function mergePrefill(
  link: ComposePrefill | null,
  share: ComposePrefill,
): ComposePrefill {
  const base = link ?? EMPTY_PREFILL;
  return {
    to: onceEach([...base.to, ...share.to]),
    cc: onceEach([...base.cc, ...share.cc]),
    bcc: onceEach([...base.bcc, ...share.bcc]),
    subject: oneLine(share.subject) || base.subject,
    body: [base.body, share.body]
      .filter((part) => part.trim() !== "")
      .join("\n\n"),
  };
}

function onceEach(people: Person[]): Person[] {
  const seen = new Set<string>();
  return people.filter((person) => {
    const key = addressKey(person.email);
    if (seen.has(key)) return false;
    seen.add(key);
    return true;
  });
}

function oneLine(text: string): string {
  return text.replace(/[\r\n]+/g, " ").trim();
}

// Percent-decode as UTF-8, a run that isn't valid UTF-8 decoded with replacement characters; a `%`
// without two hex digits stays, and `+` is not a space.
function percentDecodedLossy(text: string): string {
  return text.replace(/(%[0-9A-Fa-f]{2})+/g, (run) => {
    const bytes = new Uint8Array(run.length / 3);
    for (let index = 0; index < bytes.length; index++) {
      bytes[index] = Number.parseInt(
        run.slice(index * 3 + 1, index * 3 + 3),
        16,
      );
    }
    return new TextDecoder().decode(bytes);
  });
}
