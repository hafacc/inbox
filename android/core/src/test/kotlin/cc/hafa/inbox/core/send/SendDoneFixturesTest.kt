package cc.hafa.inbox.core.send

import cc.hafa.inbox.core.testing.Fixtures
import org.junit.Assert.assertEquals
import org.junit.Test

/** runs `shared/testdata/send-done-fixtures.json`, so Send and its menu match web's. */
class SendDoneFixturesTest {
    private val fixtures = Fixtures.load("send-done-fixtures.json")

    private fun choice(value: Any?): SendChoice? = (value as? Map<*, *>)?.let { SendChoice(it["label"] as String, it["done"] as Boolean) }

    @Test
    fun choices() {
        for (case in Fixtures.cases(fixtures, "choices")) {
            val expect = case["expect"] as Map<*, *>
            val wanted = SendChoices(choice(expect["primary"])!!, choice(expect["other"]), expect["scheduleDone"] as Boolean?)
            assertEquals(case["name"] as String, wanted, SendDone.choices(case["inThread"] as Boolean, case["sendMarksDone"] as Boolean))
        }
    }
}
