import { describe, expect, test } from "bun:test";
import { readFileSync } from "node:fs";
import { type SendChoices, sendChoices } from "./send-done";

type Fixtures = {
  choices: {
    name: string;
    inThread: boolean;
    sendMarksDone: boolean;
    expect: SendChoices;
  }[];
};

const fixtures = JSON.parse(
  readFileSync(
    new URL("../testdata/send-done-fixtures.json", import.meta.url),
    "utf8",
  ),
) as Fixtures;

describe("sendChoices", () => {
  for (const fixture of fixtures.choices) {
    test(fixture.name, () => {
      expect(sendChoices(fixture.inThread, fixture.sendMarksDone)).toEqual(
        fixture.expect,
      );
    });
  }
});
