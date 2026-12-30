import { expect, test } from "bun:test";
import { GROW_MS, growKeyframes, growSheet } from "./sheet-grow";

type Call = { keyframes: Keyframe[]; options: KeyframeAnimationOptions };

function recorder(): {
  element: { animate: Element["animate"] };
  calls: Call[];
} {
  const calls: Call[] = [];
  const element = {
    animate(
      keyframes: Keyframe[] | PropertyIndexedKeyframes | null,
      options?: number | KeyframeAnimationOptions,
    ) {
      calls.push({
        keyframes: keyframes as Keyframe[],
        options: options as KeyframeAnimationOptions,
      });
      return { finished: Promise.resolve() } as unknown as Animation;
    },
  };
  return { element, calls };
}

test("a sheet grows from its own height to the whole screen, its rounded top squared off", () => {
  const [start, end] = growKeyframes(420);
  expect(start).toMatchObject({ height: "420px", borderTopLeftRadius: "28px" });
  expect(end).toMatchObject({
    height: "100dvh",
    borderTopLeftRadius: "0px",
    backgroundColor: "var(--color-bg)",
  });
});

test("growing fades the sheet's content out early and lifts its backdrop", async () => {
  const sheet = recorder();
  const content = recorder();
  await growSheet(sheet.element, content.element, 300);
  expect(sheet.calls[0]?.options.duration).toBe(GROW_MS);
  expect(sheet.calls[1]?.options.pseudoElement).toBe("::backdrop");
  expect(content.calls[0]?.keyframes.at(-1)).toEqual({ opacity: 0 });
  expect(Number(content.calls[0]?.options.duration)).toBeLessThan(GROW_MS);
});
