import { expect, test } from "bun:test";
import { scrolledTo, USER_SCROLL_MS, UserScrolls } from "./button-tuck";

test("a scroll down by the user tucks the buttons and a scroll up brings them back", () => {
  const down = scrolledTo({ hidden: false, lastY: 0 }, 120, true);
  expect(down).toEqual({ hidden: true, lastY: 120 });
  expect(scrolledTo(down, 60, true)).toEqual({ hidden: false, lastY: 60 });
  expect(scrolledTo(down, 60, false)).toEqual({ hidden: false, lastY: 60 });
});

test("a scroll down the browser made leaves the buttons shown", () => {
  expect(scrolledTo({ hidden: false, lastY: 0 }, 900, false)).toEqual({
    hidden: false,
    lastY: 900,
  });
});

test("small moves change nothing until they add up", () => {
  const start = { hidden: false, lastY: 100 };
  expect(scrolledTo(start, 103, true)).toEqual(start);
  expect(scrolledTo({ hidden: true, lastY: 100 }, 0, false)).toEqual({
    hidden: false,
    lastY: 0,
  });
});

test("a scroll counts as the user's shortly after their input", () => {
  const scrolls = new UserScrolls();
  expect(scrolls.byUser(0)).toBe(false);
  scrolls.note({ type: "wheel" }, 100);
  expect(scrolls.byUser(100 + USER_SCROLL_MS - 1)).toBe(true);
  expect(scrolls.byUser(100 + USER_SCROLL_MS)).toBe(false);
});

test("a scroll counts as the user's for as long as a pointer is held", () => {
  const scrolls = new UserScrolls();
  scrolls.note({ type: "pointerdown", buttons: 1 }, 0);
  expect(scrolls.byUser(5 * USER_SCROLL_MS)).toBe(true);
  scrolls.note({ type: "pointerup", buttons: 0 }, 6 * USER_SCROLL_MS);
  expect(scrolls.byUser(6 * USER_SCROLL_MS + 1)).toBe(true);
  expect(scrolls.byUser(7 * USER_SCROLL_MS)).toBe(false);
});

test("a move with no button down ends a press whose release was missed", () => {
  const scrolls = new UserScrolls();
  scrolls.note({ type: "pointerdown", buttons: 1 }, 0);
  scrolls.note({ type: "pointermove", buttons: 1 }, 10);
  expect(scrolls.byUser(5 * USER_SCROLL_MS)).toBe(true);
  scrolls.note({ type: "pointermove", buttons: 0 }, 5 * USER_SCROLL_MS);
  expect(scrolls.byUser(7 * USER_SCROLL_MS)).toBe(false);
});

test("moving a pointer with no button down isn't input that scrolls", () => {
  const scrolls = new UserScrolls();
  scrolls.note({ type: "pointermove", buttons: 0 }, 0);
  expect(scrolls.byUser(1)).toBe(false);
});

test("losing focus forgets a held pointer", () => {
  const scrolls = new UserScrolls();
  scrolls.note({ type: "pointerdown", buttons: 1 }, 0);
  scrolls.release();
  expect(scrolls.byUser(5 * USER_SCROLL_MS)).toBe(false);
});
