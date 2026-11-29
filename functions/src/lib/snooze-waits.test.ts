import { describe, expect, it } from "bun:test";
import {
  orphanWaits,
  phonesToPing,
  readWaits,
  type SnoozeWait,
  todoItemId,
  todoSnoozeUntil,
} from "./snooze-waits.js";

const at = (millis: number) => ({ toMillis: () => millis });

describe("readWaits", () => {
  it("reads each phone's entry and skips malformed ones", () => {
    expect(
      readWaits({
        waits: {
          phone1: {
            itemId: "t1",
            snoozeUntil: "2027-01-15T08:00:00",
            updatedAt: at(5),
          },
          phone2: { updatedAt: at(6) },
          phone5: {
            scheduledThrough: "2027-01-16T08:00:00",
            updatedAt: at(7),
          },
          phone3: { itemId: "t1" },
          phone4: "x",
        },
      }),
    ).toEqual(
      new Map<string, SnoozeWait>([
        [
          "phone1",
          { itemId: "t1", snoozeUntil: "2027-01-15T08:00:00", updatedAt: 5 },
        ],
        ["phone2", { updatedAt: 6 }],
        ["phone5", { scheduledThrough: "2027-01-16T08:00:00", updatedAt: 7 }],
      ]),
    );
    expect(readWaits(undefined)).toEqual(new Map());
  });
});

describe("phonesToPing", () => {
  const waits = new Map<string, SnoozeWait>([
    [
      "waiting",
      { itemId: "t1", snoozeUntil: "2027-01-15T08:00:00", updatedAt: 100 },
    ],
    ["idle", { updatedAt: 100 }],
  ]);

  it("pings a phone whose awaited snooze moved or went", () => {
    expect(phonesToPing(waits, "t1", null, "2027-01-15T09:00:00", 50)).toEqual([
      "waiting",
    ]);
    expect(phonesToPing(waits, "t1", null, null, 200)).toEqual(["waiting"]);
    expect(phonesToPing(waits, "t1", null, "2027-01-15T08:00:00", 200)).toEqual(
      ["idle"],
    );
  });

  it("pings for an earlier snooze, or any for an idle phone, written after the phone looked", () => {
    expect(phonesToPing(waits, "t2", null, "2027-01-15T07:00:00", 200)).toEqual(
      ["waiting", "idle"],
    );
    expect(phonesToPing(waits, "t2", null, "2027-01-15T09:00:00", 200)).toEqual(
      ["idle"],
    );
    expect(phonesToPing(waits, "t2", null, "2027-01-15T07:00:00", 100)).toEqual(
      [],
    );
    expect(phonesToPing(waits, "t2", null, null, 200)).toEqual([]);
  });

  it("pings a phone with alarms set ahead when the old or new time is within them, or a new time is unseen", () => {
    const booked = new Map<string, SnoozeWait>([
      [
        "booked",
        {
          itemId: "t1",
          snoozeUntil: "2027-01-15T08:00:00",
          scheduledThrough: "2027-01-17T08:00:00",
          updatedAt: 100,
        },
      ],
    ]);
    const later = "2027-01-16T09:00:00";
    const past = "2027-01-18T09:00:00";
    expect(phonesToPing(booked, "t2", later, past, 50)).toEqual(["booked"]);
    expect(phonesToPing(booked, "t2", later, null, 50)).toEqual(["booked"]);
    expect(phonesToPing(booked, "t2", null, later, 50)).toEqual(["booked"]);
    expect(phonesToPing(booked, "t2", null, "2027-01-17T08:00:00", 50)).toEqual(
      ["booked"],
    );
    expect(phonesToPing(booked, "t2", past, null, 200)).toEqual([]);
    expect(phonesToPing(booked, "t2", null, past, 50)).toEqual([]);
    expect(phonesToPing(booked, "t2", null, past, 200)).toEqual(["booked"]);
    expect(phonesToPing(booked, "t2", later, past, 200)).toEqual(["booked"]);
  });

  it("counts no alarm for a time already past everywhere", () => {
    const booked = new Map<string, SnoozeWait>([
      ["booked", { scheduledThrough: "2027-01-17T08:00:00", updatedAt: 100 }],
    ]);
    const writtenAt = Date.parse("2027-01-16T12:00:00Z");
    expect(
      phonesToPing(booked, "t2", "2027-01-10T08:00:00", null, writtenAt),
    ).toEqual([]);
    expect(
      phonesToPing(booked, "t2", "2027-01-16T08:00:00", null, writtenAt),
    ).toEqual(["booked"]);
  });
});

describe("todoSnoozeUntil", () => {
  it("is the snooze of a live todo not done", () => {
    expect(
      todoSnoozeUntil({
        snoozeUntil: "2027-01-15T08:00:00",
        state: "ACTIVE",
        deleted: false,
      }),
    ).toBe("2027-01-15T08:00:00");
  });

  it("is null once done, deleted, gone or never snoozed", () => {
    const until = "2027-01-15T08:00:00";
    expect(todoSnoozeUntil({ snoozeUntil: until, state: "DONE" })).toBeNull();
    expect(todoSnoozeUntil({ snoozeUntil: until, deleted: true })).toBeNull();
    expect(todoSnoozeUntil(undefined)).toBeNull();
    expect(todoSnoozeUntil({ snoozeUntil: null, state: "ACTIVE" })).toBeNull();
  });

  it("names todos apart from threads", () => {
    expect(todoItemId("abc")).toBe("todo:abc");
  });
});

describe("orphanWaits", () => {
  it("names the phones whose device doc is gone", () => {
    const waits = new Map([
      ["kept", { updatedAt: 1 }],
      [
        "gone",
        { itemId: "t1", snoozeUntil: "2026-11-10T08:00:00", updatedAt: 2 },
      ],
    ]);
    expect(orphanWaits(waits, ["kept", "web-only"])).toEqual(["gone"]);
    expect(orphanWaits(waits, ["kept", "gone"])).toEqual([]);
  });
});
