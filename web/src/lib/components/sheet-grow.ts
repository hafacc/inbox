/** how long a sheet takes to grow into the page it opens, as on Android. */
export const GROW_MS = 300;

// the share of the growth over which the sheet's own content fades out.
const CONTENT_FADE_SHARE = 0.3;
// the web's easing for opening a thread, which Android's growth uses too.
const GROW_EASING = "cubic-bezier(0.33, 1, 0.68, 1)";

/** the part of an element a sheet's growth animates. */
export type Animated = Pick<Element, "animate">;

/** build the keyframes that take a sheet `startHeight` pixels tall to the whole screen, square and in the page's color. */
export function growKeyframes(startHeight: number): Keyframe[] {
  return [
    {
      height: `${startHeight}px`,
      maxHeight: "none",
      borderTopLeftRadius: "28px",
      borderTopRightRadius: "28px",
      backgroundColor: "var(--color-surface-raised)",
    },
    {
      height: "100dvh",
      maxHeight: "none",
      borderTopLeftRadius: "0px",
      borderTopRightRadius: "0px",
      backgroundColor: "var(--color-bg)",
    },
  ];
}

/**
 * grow a bottom sheet (`sheet`, `startHeight` pixels tall) up to fill the screen as a page would,
 * its `content` fading out early and its backdrop lifting, and resolve once it has. The sheet keeps
 * its grown look afterward, for the page to show under it as it fades away.
 */
export async function growSheet(
  sheet: Animated,
  content: Animated,
  startHeight: number,
): Promise<void> {
  const options: KeyframeAnimationOptions = {
    duration: GROW_MS,
    easing: GROW_EASING,
    fill: "forwards",
  };
  const growth = sheet.animate(growKeyframes(startHeight), options);
  content.animate([{ opacity: 1 }, { opacity: 0 }], {
    duration: GROW_MS * CONTENT_FADE_SHARE,
    fill: "forwards",
  });
  try {
    sheet.animate([{ opacity: 1 }, { opacity: 0 }], {
      ...options,
      pseudoElement: "::backdrop",
    });
  } catch {
    // a browser that can't animate the backdrop leaves it until the sheet closes.
  }
  await growth.finished.catch(() => {});
}
