package cc.hafa.inbox.core.hold

// pressing and holding, and moving the round corner buttons (Compose, Reply) between the bottom
// corners: the same rules as web's shared/src/hold.ts, pinned by shared/testdata/hold-fixtures.json.
// Points are dp with y growing downward.

/** how long a finger rests on a row before it selects the row (or on a link before its menu opens), in milliseconds. */
const val HOLD_MS = 450L

/** a release this close (dp) to where a press on a corner button started counts as a tap. */
const val HOLD_TAP = 14f

/** how far (dp) below where it pressed a finger drags before a corner button lifts to move. */
const val CORNER_DRAG_DOWN = 24f

/** the bottom corner the round buttons sit in. */
enum class CornerSide {
    /** the bottom left */
    LEFT,

    /** the bottom right, the default */
    RIGHT,
}

/** whether a press on a corner button that began at height [pressY] and is now at [currentY] drags the button: it went more than [CORNER_DRAG_DOWN] down. */
fun cornerDragStarts(pressY: Float, currentY: Float): Boolean = currentY - pressY > CORNER_DRAG_DOWN

/** the bottom corner nearer to [pointX] on a screen [width] wide; the middle goes right. */
fun cornerSide(pointX: Float, width: Float): CornerSide = if (pointX < width / 2f) CornerSide.LEFT else CornerSide.RIGHT
