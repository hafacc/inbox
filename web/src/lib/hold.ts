// presses that may become holds, and the click a held or dragged press leaves behind. The timing
// is shared (`@inbox/shared/hold`).
import { HOLD_MS, HOLD_SLOP_PX } from "@inbox/shared/hold";

/**
 * swallow the click a browser may send on `target` after a held or dragged press lets go, which
 * belongs to the press, not to the page: the first click within `ms`. A new press ends it at once,
 * since the click that follows is that press's own (a long touch often sends no click of its own,
 * and the next quick tap must still land). Returns what ends it early.
 */
export function swallowReleaseClick(
  target: EventTarget,
  ms: number,
): () => void {
  const swallow = (event: Event) => {
    event.preventDefault();
    event.stopPropagation();
    stop();
  };
  const stop = () => {
    clearTimeout(timer);
    target.removeEventListener("click", swallow, true);
    target.removeEventListener("pointerdown", stop, true);
  };
  const timer = setTimeout(stop, ms);
  target.addEventListener("click", swallow, true);
  target.addEventListener("pointerdown", stop, true);
  return stop;
}

/** The timers a {@link HoldPress} waits on. */
export type HoldTimers = {
  /** run `run` after `ms`, returning what cancels it */
  set: (run: () => void, ms: number) => number;
  /** cancel a timer `set` started */
  clear: (timer: number) => void;
};

const WINDOW_TIMERS: HoldTimers = {
  set: (run, ms) => window.setTimeout(run, ms),
  clear: (timer) => window.clearTimeout(timer),
};

/**
 * One press at a time that may become a hold: it runs its callback once the press rests
 * {@link HOLD_MS} without wandering more than {@link HOLD_SLOP_PX} from where it began. A move past
 * that, a lift or a cancel ends it, leaving the press to whatever else wants it (a scroll, a swipe).
 */
export class HoldPress {
  #timers: HoldTimers;
  #press: { pointerId: number; x: number; y: number; timer: number } | null =
    null;

  constructor(timers: HoldTimers = WINDOW_TIMERS) {
    this.#timers = timers;
  }

  /** Whether a press is waiting to become a hold. */
  get pending(): boolean {
    return this.#press !== null;
  }

  /** Start waiting on press `pointerId` at `x`, `y`, ending any other first; `onHold` runs once it holds. */
  start(pointerId: number, x: number, y: number, onHold: () => void): void {
    this.cancel();
    const timer = this.#timers.set(() => {
      this.#press = null;
      onHold();
    }, HOLD_MS);
    this.#press = { pointerId, x, y, timer };
  }

  /** Press `pointerId` moved to `x`, `y`: too far, and it is no longer a hold. */
  move(pointerId: number, x: number, y: number): void {
    const press = this.#press;
    if (press === null || press.pointerId !== pointerId) return;
    if (Math.hypot(x - press.x, y - press.y) > HOLD_SLOP_PX) this.cancel();
  }

  /** Stop waiting: the press lifted, was taken or the row went. */
  cancel(): void {
    if (this.#press !== null) {
      this.#timers.clear(this.#press.timer);
      this.#press = null;
    }
  }
}
