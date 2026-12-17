/** How far, in CSS px, a touch must move before it can be a swipe along the bar: twice a usual touch slop, so taps stay taps. */
export const SWIPE_START = 16;

/** How fast a short swipe must end, in CSS px per millisecond, to page anyway (Android's 800 px/s). */
export const PAGE_FLICK = 0.3;

// How much faster the views page than the finger drags along the bar, which is narrower than they are.
const PAGE_DRAG_SCALE = 1.5;

/** Whether a touch that moved by `dx`, `dy` from its start is a sideways swipe along the bar. */
export function swipeStarts(dx: number, dy: number): boolean {
  return Math.abs(dx) > SWIPE_START && Math.abs(dx) > Math.abs(dy);
}

/**
 * The index of the tab a swipe along the bar lands on, from the `current` index among `count` tabs: the
 * next one when the finger has gone left (`offset` negative) far enough to page half of `width` at 1.5
 * times its speed, or let go moving left faster than {@link PAGE_FLICK} (`velocity`, px per ms), the
 * previous one the other way, and `current` otherwise or past either end.
 */
export function swipeTarget(
  current: number,
  count: number,
  offset: number,
  width: number,
  velocity = 0,
): number {
  const paged = offset * PAGE_DRAG_SCALE;
  let step: number;
  if (paged < -width / 2) step = 1;
  else if (paged > width / 2) step = -1;
  else if (velocity < -PAGE_FLICK) step = 1;
  else if (velocity > PAGE_FLICK) step = -1;
  else step = 0;
  return Math.min(Math.max(current + step, 0), count - 1);
}
