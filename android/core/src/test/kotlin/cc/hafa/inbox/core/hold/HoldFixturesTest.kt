package cc.hafa.inbox.core.hold

import cc.hafa.inbox.core.testing.Fixtures
import org.junit.Assert.assertEquals
import org.junit.Test

/** runs `shared/testdata/hold-fixtures.json`, as `shared/src/hold.spec.ts` does on web. */
class HoldFixturesTest {
    private val fixtures = Fixtures.load("hold-fixtures.json")

    private fun number(value: Any?): Float = (value as Number).toFloat()

    @Test
    fun drag() {
        for (case in Fixtures.cases(fixtures, "drag")) {
            val press = case["press"] as List<*>
            val at = case["at"] as List<*>
            assertEquals(case["name"] as String, case["expect"] as Boolean, cornerDragStarts(number(press[1]), number(at[1])))
        }
    }

    @Test
    fun side() {
        for (case in Fixtures.cases(fixtures, "side")) {
            val expected = CornerSide.valueOf((case["expect"] as String).uppercase())
            assertEquals(case["name"] as String, expected, cornerSide(number(case["x"]), number(case["width"])))
        }
    }
}
