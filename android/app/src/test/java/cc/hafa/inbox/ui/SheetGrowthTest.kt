package cc.hafa.inbox.ui

import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import org.junit.Assert.assertEquals
import org.junit.Test

class SheetGrowthTest {
    private val growth = SheetGrowth(Rect(0f, 1200f, 1080f, 2400f), emptyList())
    private val pageOrigin = Offset(0f, 100f)
    private val pageSize = Size(1080f, 2300f)

    @Test
    fun theSurfaceStartsAtTheSheetRoundedAndEndsAsThePageSquare() {
        val start = growthBounds(growth, 0f, pageOrigin, pageSize, CORNER)
        assertEquals(1100f, start.top)
        assertEquals(CORNER, start.topLeftCornerRadius.x)
        assertEquals(pageSize.height, start.bottom)
        val end = growthBounds(growth, 1f, pageOrigin, pageSize, CORNER)
        assertEquals(0f, end.top)
        assertEquals(0f, end.topLeftCornerRadius.x)
        assertEquals(pageSize.width, end.right)
    }

    @Test
    fun aSheetUnderTheStatusBarStartsAtThePageTop() {
        val tall = SheetGrowth(Rect(0f, 40f, 1080f, 2400f), emptyList())
        assertEquals(0f, growthBounds(tall, 0f, pageOrigin, pageSize, CORNER).top)
    }

    @Test
    fun theSheetFadesOutBeforeThePageFadesIn() {
        assertEquals(1f, outgoingAlpha(0f))
        assertEquals(0f, outgoingAlpha(0.3f))
        assertEquals(0f, incomingAlpha(0.3f))
        assertEquals(1f, incomingAlpha(1f))
    }

    private companion object {
        const val CORNER = 74f
    }
}
