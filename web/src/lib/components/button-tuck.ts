// The floating Compose and New todo buttons step aside while the user scrolls the list down.

// How far the page moves before the buttons tuck away or come back.
const SLOP = 4;

/** How long after the user's touch, wheel, click, key or release of a pointer a scroll down counts as theirs. */
export const USER_SCROLL_MS = 1_000;

/** The user's input that scrolls the page, which a scroll down must follow to tuck the buttons. */
export const USER_SCROLL_EVENTS = [
  "wheel",
  "touchstart",
  "touchmove",
  "pointerdown",
  "pointermove",
  "pointerup",
  "pointercancel",
  "keydown",
] as const;

/** One of {@link USER_SCROLL_EVENTS}, with the pointer buttons held for a pointer event. */
export type ScrollInput = {
  type: (typeof USER_SCROLL_EVENTS)[number];
  buttons?: number;
};

/**
 * Tells the user's scrolls from the browser's: a scroll is the user's while a pointer is held
 * (dragging the scrollbar, however long) and for {@link USER_SCROLL_MS} after their other input.
 */
export class UserScrolls {
  #inputAt = Number.NEGATIVE_INFINITY;
  #held = false;

  /** Note the user's `input` at `now` (milliseconds). */
  note(input: ScrollInput, now: number): void {
    const { type, buttons = 0 } = input;
    if (type === "pointermove") {
      // A move with no button down also ends a press whose release the page never got.
      if (!this.#held) return;
      this.#held = buttons !== 0;
    } else if (type === "pointerdown") {
      this.#held = true;
    } else if (type === "pointerup" || type === "pointercancel") {
      this.#held = false;
    }
    this.#inputAt = now;
  }

  /** Forget a held pointer, as when the window loses focus mid-press. */
  release(): void {
    this.#held = false;
  }

  /** Whether a scroll at `now` counts as the user's. */
  byUser(now: number): boolean {
    return this.#held || now - this.#inputAt < USER_SCROLL_MS;
  }
}

/** Whether the buttons are tucked away, and the scroll position the next scroll is measured from. */
export type ButtonTuck = { hidden: boolean; lastY: number };

/**
 * The buttons after the page scrolled to `y`: a scroll down by the user (`byUser`) tucks them, a
 * scroll up or to the top brings them back. A scroll the browser made (restoring a position,
 * keeping a row in place) moves the measuring point without tucking them.
 */
export function scrolledTo(
  tuck: ButtonTuck,
  y: number,
  byUser: boolean,
): ButtonTuck {
  const { hidden, lastY } = tuck;
  let nextHidden = hidden;
  if (y <= 0 || y < lastY - SLOP) nextHidden = false;
  else if (y > lastY + SLOP && byUser) nextHidden = true;
  const moved = Math.abs(y - lastY) > SLOP || y <= 0;
  return { hidden: nextHidden, lastY: moved ? y : lastY };
}
