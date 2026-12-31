// Gmail saves a draft from an address it can't send from (an @hafa.cc one not added to Gmail) as
// from the account's own address, so the address it was written from rides along in a header Gmail
// keeps. Android ports it to :core (compose/DraftFrom.kt), iPhone to InboxCore (DraftFrom.swift);
// all run shared/testdata/draft-from-fixtures.json.

import { ADDRESS_DOMAIN } from "../address-name";
import { isPlainAddress } from "./plain-address";

/** The header naming the address a draft was written from. */
export const DRAFT_FROM_HEADER = "X-Inbox-From";

// The address in a `From` value: inside its last `<…>`, else the value itself.
function fromAddressOf(value: string): string {
  const open = value.lastIndexOf("<");
  const close = value.lastIndexOf(">");
  return (
    open >= 0 && close > open ? value.slice(open + 1, close) : value
  ).trim();
}

/** Whether an address is plain and on the @hafa.cc domain. */
function isOwnDomain(address: string): boolean {
  return (
    isPlainAddress(address) &&
    address.toLowerCase().endsWith(`@${ADDRESS_DOMAIN}`)
  );
}

/**
 * A message (CRLF text) as it is saved to Gmail as a draft: with a `X-Inbox-From` header naming
 * its `From` address first when that is on @hafa.cc and the message has none, else unchanged.
 */
export function withDraftFrom(mime: string): string {
  const end = mime.indexOf("\r\n\r\n");
  const header = end < 0 ? mime : mime.slice(0, end);
  const lines = header.split(/\r\n(?![ \t])/);
  const named = (name: string) =>
    lines.filter((line) =>
      line.toLowerCase().startsWith(`${name.toLowerCase()}:`),
    );
  const froms = named("From");
  if (froms.length !== 1 || named(DRAFT_FROM_HEADER).length > 0) return mime;
  const value = (froms[0] ?? "")
    .slice("From:".length)
    .replace(/\r\n[ \t]/g, " ");
  const address = fromAddressOf(value);
  return isOwnDomain(address)
    ? `${DRAFT_FROM_HEADER}: ${address}\r\n${mime}`
    : mime;
}

/**
 * The address a draft read back from Gmail was written from: its `X-Inbox-From` (`marked`) when
 * that is one plain @hafa.cc address, else its `From` address (`from`).
 */
export function draftFrom(from: string, marked: string | null): string {
  const address = marked?.trim() ?? "";
  return isOwnDomain(address) ? address : from;
}
