package cc.hafa.inbox.core.mail

import cc.hafa.inbox.core.testing.Fixtures
import org.junit.Assert.assertEquals
import org.junit.Test

/** Runs `shared/testdata/selection-fixtures.json`, so selecting and acting on several threads matches web. */
class SelectionFixturesTest {
    @Suppress("UNCHECKED_CAST")
    private fun strings(value: Any?): List<String> = value as List<String>

    private fun threads(value: Any?): List<SelectedThread> = (value as List<*>).map { entry ->
        val thread = entry as Map<*, *>
        SelectedThread(thread["id"] as String, strings(thread["labelIds"]), SelectedStatus.valueOf((thread["status"] as String).uppercase()))
    }

    private fun todos(value: Any?): List<SelectedTodo> = (value as List<*>).map { entry ->
        val todo = entry as Map<*, *>
        SelectedTodo(todo["id"] as String, todo["done"] as Boolean, todo["pinned"] as Boolean)
    }

    private fun toggle(value: Any?): SetToggle {
        val toggle = value as Map<*, *>
        return SetToggle(toggle["on"] as Boolean, strings(toggle["ids"]))
    }

    @Test
    fun toggle() {
        for (case in Fixtures.cases(Fixtures.selection, "toggle")) {
            assertEquals(case["name"] as String, strings(case["expect"]), toggleSelected(strings(case["selected"]), case["id"] as String))
        }
    }

    @Test
    fun range() {
        for (case in Fixtures.cases(Fixtures.selection, "range")) {
            assertEquals(
                case["name"] as String,
                strings(case["expect"]),
                selectRange(strings(case["selected"]), strings(case["order"]), case["anchor"] as String?, case["id"] as String),
            )
        }
    }

    @Test
    fun keepShown() {
        for (case in Fixtures.cases(Fixtures.selection, "keepShown")) {
            assertEquals(case["name"] as String, strings(case["expect"]), keepShown(strings(case["selected"]), strings(case["shown"])))
        }
    }

    @Test
    fun after() {
        val after = Fixtures.selection["after"] as Map<*, *>
        assertEquals(SetAction.entries.size, after.size)
        for ((action, want) in after) {
            val kind = SetAction.valueOf((action as String).uppercase())
            assertEquals(action, want == "clear", clearsSelection(kind))
        }
    }

    @Test
    fun plan() {
        for (case in Fixtures.cases(Fixtures.selection, "plan")) {
            val expect = case["expect"] as Map<*, *>
            assertEquals(
                case["name"] as String,
                SelectionPlan(
                    done = strings(expect["done"]),
                    wake = strings(expect["wake"]),
                    pin = toggle(expect["pin"]),
                    unread = toggle(expect["unread"]),
                    spam = toggle(expect["spam"]),
                ),
                selectionPlan(threads(case["threads"])),
            )
        }
    }

    @Test
    fun label() {
        for (case in Fixtures.cases(Fixtures.selection, "label")) {
            val expect = case["expect"] as Map<*, *>
            assertEquals(
                case["name"] as String,
                LabelChoice(LabelState.valueOf((expect["state"] as String).uppercase()), strings(expect["add"]), strings(expect["remove"])),
                labelChoice(threads(case["threads"]), case["labelId"] as String),
            )
        }
    }

    @Test
    fun category() {
        for (case in Fixtures.cases(Fixtures.selection, "category")) {
            assertEquals(case["name"] as String, case["expect"], selectionCategory(threads(case["threads"])))
        }
    }

    @Test
    fun todos() {
        for (case in Fixtures.cases(Fixtures.selection, "todos")) {
            val expect = case["expect"] as Map<*, *>
            val pin = expect["pin"] as Map<*, *>
            val delete = expect["delete"] as Map<*, *>
            val todos = todos(case["todos"])
            assertEquals(
                case["name"] as String,
                TodoSelectionPlan(
                    done = strings(expect["done"]),
                    snooze = strings(expect["snooze"]),
                    pin = MixedPin(pin["on"] as Boolean, strings(pin["threads"]), strings(pin["todos"])),
                    delete = MixedDelete(delete["untrash"] as Boolean, strings(delete["threads"]), strings(delete["todos"])),
                ),
                todoSelectionPlan(threads(case["threads"]), todos),
            )
        }
    }

    @Test
    fun all() {
        for (case in Fixtures.cases(Fixtures.selection, "all")) {
            val name = case["name"] as String
            assertEquals(name, case["all"], allSelected(strings(case["selected"]), strings(case["shown"])))
            assertEquals(name, strings(case["expect"]), selectAll(strings(case["selected"]), strings(case["shown"])))
        }
    }

    @Test
    fun bundlePick() {
        for (case in Fixtures.cases(Fixtures.selection, "bundlePick")) {
            assertEquals(
                case["name"] as String,
                strings(case["expect"]),
                pickInBundle(strings(case["selected"]), strings(case["bundleRows"]), case["id"] as String),
            )
        }
    }

    @Test
    fun actions() {
        for (case in Fixtures.cases(Fixtures.selection, "actions")) {
            assertEquals(
                case["name"] as String,
                strings(case["expect"]).map { SelectionAction.valueOf(it.uppercase()) },
                selectionActions((case["threads"] as Number).toInt(), (case["todos"] as Number).toInt()),
            )
        }
    }

    @Test
    fun bar() {
        for (case in Fixtures.cases(Fixtures.selection, "bar")) {
            val actions = { key: String -> strings(case[key]).map { SelectionBarAction.valueOf(it.uppercase()) } }
            assertEquals(case["name"] as String, SelectionBar(actions("bar"), actions("more")), selectionBar(actions("available")))
        }
    }

    @Test
    fun offer() {
        for (case in Fixtures.cases(Fixtures.selection, "offer")) {
            val expect = case["expect"] as Map<*, *>
            assertEquals(
                case["name"] as String,
                SelectionOffer(
                    available = strings(expect["available"]).map { SelectionBarAction.valueOf(it.uppercase()) },
                    pinOn = expect["pinOn"] as Boolean,
                    unreadOn = expect["unreadOn"] as Boolean,
                    spamOn = expect["spamOn"] as Boolean,
                    untrash = expect["untrash"] as Boolean,
                ),
                selectionOffer(threads(case["threads"]), todos(case["todos"]), case["bundlePins"] as Boolean),
            )
        }
    }

    @Test
    fun selectionLabel() {
        for (case in Fixtures.cases(Fixtures.selection, "selectionLabel")) {
            val expect = case["expect"] as Map<*, *>
            val label = case["label"] as Map<*, *>
            val todos = strings(case["texts"]).mapIndexed { position, text -> "t$position" to text }
            assertEquals(
                case["name"] as String,
                SelectionLabelChoice(
                    LabelState.valueOf((expect["state"] as String).uppercase()),
                    strings(expect["add"]),
                    strings(expect["remove"]),
                    (expect["edits"] as List<*>).map { entry ->
                        val edit = entry as Map<*, *>
                        edit["id"] as String to edit["text"] as String
                    },
                    expect["untaggable"] as Boolean,
                ),
                selectionLabelChoice(threads(case["threads"]), todos, label["id"] as String, label["name"] as String),
            )
        }
    }
}
