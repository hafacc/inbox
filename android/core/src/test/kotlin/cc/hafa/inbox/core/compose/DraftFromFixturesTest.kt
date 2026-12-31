package cc.hafa.inbox.core.compose

import cc.hafa.inbox.core.testing.Fixtures
import org.junit.Assert.assertEquals
import org.junit.Test

/** Runs `shared/testdata/draft-from-fixtures.json`, so a draft keeps its @hafa.cc sender as on web. */
class DraftFromFixturesTest {
    private val fixtures = Fixtures.load("draft-from-fixtures.json")

    @Test
    fun header() {
        assertEquals(fixtures["header"], DRAFT_FROM_HEADER)
    }

    @Test
    fun mark() {
        for (case in Fixtures.cases(fixtures, "mark")) {
            assertEquals(case["name"] as String, case["expect"], withDraftFrom(case["mime"] as String))
        }
    }

    @Test
    fun read() {
        for (case in Fixtures.cases(fixtures, "read")) {
            assertEquals(case["name"] as String, case["expect"], draftFrom(case["from"] as String, case["marked"] as String?))
        }
    }
}
