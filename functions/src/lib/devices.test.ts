import { describe, expect, it } from "bun:test";
import { inboxTokens } from "./devices.js";

describe("inboxTokens", () => {
  it("leaves out latr's phones and keeps devices with no app or inbox's", () => {
    expect(
      inboxTokens([
        { token: "web", data: { platform: "web" } },
        { token: "latr", data: { platform: "android", app: "latr" } },
        { token: "inbox", data: { platform: "android", app: "inbox" } },
        { token: "phone", data: { platform: "ios" } },
      ]),
    ).toEqual(["web", "inbox", "phone"]);
  });
});
