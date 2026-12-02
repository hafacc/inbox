import { describe, expect, test } from "bun:test";
import { readFileSync } from "node:fs";
import { signInCode } from "./sign-in-code";

const fixtures = JSON.parse(
  readFileSync(
    new URL("../testdata/sign-in-code-fixtures.json", import.meta.url),
    "utf8",
  ),
) as {
  signInCode: {
    name: string;
    subject: string;
    text: string;
    encrypted?: boolean;
    expect: string | null;
  }[];
};

describe("signInCode", () => {
  for (const fixture of fixtures.signInCode) {
    test(fixture.name, () => {
      expect(
        signInCode({
          subject: fixture.subject,
          text: fixture.text,
          encrypted: fixture.encrypted ?? false,
        }),
      ).toBe(fixture.expect);
    });
  }
});
