import { describe, expect, test } from "bun:test";
import { HOLD_SLOP_PX } from "@inbox/shared/hold";
import { HoldPress, swallowReleaseClick } from "./hold";

describe("swallowReleaseClick", () => {
  function click(target: EventTarget): boolean {
    const event = new Event("click", { cancelable: true });
    target.dispatchEvent(event);
    return event.defaultPrevented;
  }

  test("swallows the release's click, and only that one", () => {
    const target = new EventTarget();
    swallowReleaseClick(target, 400);
    expect(click(target)).toBe(true);
    expect(click(target)).toBe(false);
  });

  test("a quick tap after a release that sent no click still lands", () => {
    const target = new EventTarget();
    swallowReleaseClick(target, 400);
    target.dispatchEvent(new Event("pointerdown"));
    expect(click(target)).toBe(false);
  });

  test("lets go once its time is up", async () => {
    const target = new EventTarget();
    swallowReleaseClick(target, 5);
    await new Promise((resolve) => setTimeout(resolve, 20));
    expect(click(target)).toBe(false);
  });
});

describe("HoldPress", () => {
  function fakeTimers() {
    const pending = new Map<number, () => void>();
    let next = 1;
    return {
      timers: {
        set: (run: () => void, _ms: number) => {
          const timer = next++;
          pending.set(timer, run);
          return timer;
        },
        clear: (timer: number) => {
          pending.delete(timer);
        },
      },
      fire: () => {
        const runs = [...pending.values()];
        pending.clear();
        for (const run of runs) run();
      },
    };
  }

  test("a press that rests holds", () => {
    const { timers, fire } = fakeTimers();
    const press = new HoldPress(timers);
    const held: string[] = [];
    press.start(1, 100, 100, () => held.push("held"));
    press.move(1, 100 + HOLD_SLOP_PX, 100);
    expect(press.pending).toBe(true);
    fire();
    expect(held).toEqual(["held"]);
    expect(press.pending).toBe(false);
  });

  test("a drag before the hold is left to the scroll or swipe", () => {
    const { timers, fire } = fakeTimers();
    const press = new HoldPress(timers);
    const held: string[] = [];
    press.start(1, 100, 100, () => held.push("held"));
    press.move(1, 100, 100 + HOLD_SLOP_PX + 1);
    fire();
    expect(held).toEqual([]);
    expect(press.pending).toBe(false);
  });

  test("another finger's move and a lift", () => {
    const { timers, fire } = fakeTimers();
    const press = new HoldPress(timers);
    const held: string[] = [];
    press.start(1, 100, 100, () => held.push("held"));
    press.move(2, 400, 400);
    expect(press.pending).toBe(true);
    press.cancel();
    fire();
    expect(held).toEqual([]);
  });
});
