import { expect, test } from "bun:test";
import { swipeStarts, swipeTarget } from "./bar-swipe";

test("a swipe starts only once the touch has gone clearly sideways", () => {
  expect(swipeStarts(10, 0)).toBe(false);
  expect(swipeStarts(-17, 4)).toBe(true);
  expect(swipeStarts(20, 30)).toBe(false);
});

test("a long swipe pages one view, left to the next and right to the previous", () => {
  expect(swipeTarget(1, 4, -140, 400)).toBe(2);
  expect(swipeTarget(1, 4, 140, 400)).toBe(0);
  expect(swipeTarget(1, 4, -500, 400)).toBe(2);
});

test("a short swipe pages only as a flick", () => {
  expect(swipeTarget(1, 4, -100, 400)).toBe(1);
  expect(swipeTarget(1, 4, -20, 400, -0.5)).toBe(2);
  expect(swipeTarget(1, 4, 20, 400, 0.5)).toBe(0);
  expect(swipeTarget(1, 4, -20, 400, -0.2)).toBe(1);
});

test("a swipe past either end stays put", () => {
  expect(swipeTarget(3, 4, -400, 400)).toBe(3);
  expect(swipeTarget(0, 4, 400, 400, 1)).toBe(0);
});
