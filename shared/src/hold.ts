// pressing and holding, and moving the round corner buttons (Compose, Reply) between the bottom
// corners, the same on the web and Android (Android :core `hold/Hold.kt`, hold-fixtures.json).
// Points are window pixels (dp on Android) with y growing downward.

/** how long a press rests on a row before it selects the row (or a link before its menu opens). */
export const HOLD_MS = 450;
/** how far a press may wander before it stops counting as a hold. */
export const HOLD_SLOP_PX = 10;
/** a release this close to where a press on a corner button started counts as a tap. */
export const HOLD_TAP_PX = 14;
/** how far below where it pressed a finger drags before a corner button lifts to move. */
export const CORNER_DRAG_DOWN_PX = 24;

/** the bottom corner the round buttons sit in. */
export type CornerSide = "left" | "right";

/**
 * whether a press on a corner button that began at height `pressY` and is now at `currentY`
 * drags the button to move it: it went more than {@link CORNER_DRAG_DOWN_PX} down.
 */
export function cornerDragStarts(pressY: number, currentY: number): boolean {
  return currentY - pressY > CORNER_DRAG_DOWN_PX;
}

/** the bottom corner nearer to `pointX` in a window `width` wide; the middle goes right. */
export function cornerSide(pointX: number, width: number): CornerSide {
  if (pointX < width / 2) return "left";
  else return "right";
}
