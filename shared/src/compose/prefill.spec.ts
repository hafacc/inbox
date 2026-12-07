import { describe, expect, test } from "bun:test";
import { readFileSync } from "node:fs";
import {
  type ComposePrefill,
  mergePrefill,
  parseMailtoPrefill,
  prefillAddresses,
} from "./prefill";

type ShareFields = {
  to: string[];
  cc: string[];
  bcc: string[];
  subject: string;
  body: string;
};

type Fixtures = {
  mailto: { name: string; uri: string; expect: ComposePrefill | null }[];
  merge: {
    name: string;
    link: string | null;
    share: ShareFields;
    expect: ComposePrefill;
  }[];
};

const fixtures = JSON.parse(
  readFileSync(
    new URL("../../testdata/prefill-fixtures.json", import.meta.url),
    "utf8",
  ),
) as Fixtures;

describe("parseMailtoPrefill", () => {
  for (const fixture of fixtures.mailto) {
    test(fixture.name, () => {
      expect(parseMailtoPrefill(fixture.uri)).toEqual(fixture.expect);
    });
  }
});

describe("mergePrefill", () => {
  for (const fixture of fixtures.merge) {
    test(fixture.name, () => {
      const share: ComposePrefill = {
        to: prefillAddresses(fixture.share.to),
        cc: prefillAddresses(fixture.share.cc),
        bcc: prefillAddresses(fixture.share.bcc),
        subject: fixture.share.subject,
        body: fixture.share.body,
      };
      const link =
        fixture.link === null ? null : parseMailtoPrefill(fixture.link);
      expect(mergePrefill(link, share)).toEqual(fixture.expect);
    });
  }
});
