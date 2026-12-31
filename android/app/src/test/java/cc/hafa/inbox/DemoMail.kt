package cc.hafa.inbox

import cc.hafa.inbox.core.gmail.HttpResponse
import cc.hafa.inbox.core.gmail.HttpTransport
import cc.hafa.inbox.core.mail.Person
import cc.hafa.inbox.core.pgp.KeyPair
import cc.hafa.inbox.core.pgp.OBSCURED_SUBJECT
import cc.hafa.inbox.core.pgp.encryptMime
import cc.hafa.inbox.core.pgp.generateKeyPair
import cc.hafa.screenshots.DemoClock
import java.net.URLDecoder
import java.time.Instant
import java.time.LocalTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Base64
import java.util.Date
import java.util.Locale
import kotlinx.serialization.json.JsonArrayBuilder
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonObjectBuilder
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.addJsonObject
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonArray
import kotlinx.serialization.json.putJsonObject

/** The zone the demo's mail is dated in. */
val DEMO_ZONE: ZoneId = ZoneId.of("America/New_York")

/** The signed-in account of the screenshots. */
val DEMO_ME = Person("Sam Rivera", "sam@example.com")

private val JORDAN = Person("Jordan Lee", "jordan.lee@example.net")
private val PRIYA = Person("Priya Patel", "priya@example.org")
private val ALEX = Person("Alex Kim", "alex.kim@example.org")
private val MAYA = Person("Maya Chen", "maya.chen@example.com")
/** A friend who writes encrypted mail. */
val ELENA = Person("Elena Garcia", "elena.garcia@example.net")
private val DENTIST = Person("Bright Smile Dental", "reminders@brightsmile.example.com")
private val PARCELS = Person("Parcel Post", "updates@parcelpost.example.org")
private val LIBRARY = Person("Maple Grove Library", "holds@library.example.org")
private val REC_CENTER = Person("Riverside Rec Center", "programs@riverside.example.org")
private val GARDENER = Person("The Weekend Gardener", "letters@weekendgardener.example.com")
private val OAK = Person("Oak & Thread", "hello@oakandthread.example.com")
private val KITCHEN = Person("Weeknight Kitchen", "recipes@weeknightkitchen.example.net")
private val AIRLINE = Person("Atlantic Air", "noreply@atlanticair.example.com")
private val STAYS = Person("Alfama Stays", "bookings@alfamastays.example.com")

/** Gmail's label for its Promotions tab, which the demo's inbox folds into one bundle. */
const val PROMOTIONS = "CATEGORY_PROMOTIONS"

/** The demo's own Travel label, which the inbox folds into one bundle. */
const val TRAVEL = "Label_1"

/** The epoch milliseconds of [clock] (`HH:mm`), [daysAgo] days before the demo's day, in [DEMO_ZONE]. */
fun demoTime(daysAgo: Long, clock: String): Long {
    val day = Instant.ofEpochMilli(DemoClock.START).atZone(DEMO_ZONE).toLocalDate().minusDays(daysAgo)
    return day.atTime(LocalTime.parse(clock)).atZone(DEMO_ZONE).toInstant().toEpochMilli()
}

/** One message of a demo thread. */
data class DemoMessage(
    /** who sent it */
    val from: Person,
    /** who it went to */
    val to: List<Person>,
    /** when, epoch milliseconds */
    val date: Long,
    /** its plain-text body */
    val body: String,
    /** whether it is still unread */
    val unread: Boolean = false,
    /** whether it went as PGP/MIME, signed by its sender and encrypted to everyone on it */
    val encrypted: Boolean = false,
    /** more headers, name to value, on a plain message */
    val headers: List<Pair<String, String>> = emptyList(),
)

/** A demo thread, its messages oldest first. */
data class DemoThread(
    /** Gmail thread id */
    val id: String,
    /** subject */
    val subject: String,
    /** labels beyond INBOX, UNREAD and SENT, which the messages decide */
    val labels: List<String>,
    /** messages, oldest first */
    val messages: List<DemoMessage>,
    /** whether it is in the inbox */
    val inbox: Boolean = true,
)

/** The spring offsite thread, long enough that its older messages fold. */
const val OFFSITE_THREAD = "t-offsite"

/** The house-sitting note, sent encrypted. */
const val HOUSE_THREAD = "t-house"

// The offsite planning, oldest first: who wrote, days before the demo's day, when, and what.
private val OFFSITE_MAIL = listOf(
    DemoMessage(
        PRIYA,
        listOf(DEMO_ME, ALEX, MAYA),
        demoTime(2, "08:20"),
        "Hi all,\n\nHere's a first pass at the agenda for the spring offsite: roadmap review in the morning, lunch " +
            "by the lake, then team workshops. Could you each add your sessions by Friday?\n\nPriya",
    ),
    DemoMessage(ALEX, listOf(PRIYA, DEMO_ME, MAYA), demoTime(2, "09:05"), "Could we move the workshops to the afternoon?"),
    DemoMessage(MAYA, listOf(PRIYA, DEMO_ME, ALEX), demoTime(2, "10:40"), "Works for me. I'll ask the venue about lunch."),
    DemoMessage(DEMO_ME, listOf(PRIYA, ALEX, MAYA), demoTime(2, "13:15"), "The lake room is free on both days."),
    DemoMessage(PRIYA, listOf(DEMO_ME, ALEX, MAYA), demoTime(1, "08:45"), "Adding a short roadmap review at 09:00."),
    DemoMessage(MAYA, listOf(PRIYA, DEMO_ME, ALEX), demoTime(1, "11:30"), "I'll take travel. The sheet is in the shared folder."),
    DemoMessage(
        PRIYA,
        listOf(DEMO_ME, ALEX, MAYA),
        demoTime(1, "16:10"),
        "Updated the agenda with everyone's sessions. One more thing: we need a projector in the lake room.",
    ),
    DemoMessage(
        DEMO_ME,
        listOf(PRIYA, ALEX, MAYA),
        demoTime(0, "08:05"),
        "Projector booked, and the venue confirmed lunch for twelve.\n\nSam",
    ),
    DemoMessage(
        ALEX,
        listOf(PRIYA, DEMO_ME, MAYA),
        demoTime(0, "09:15"),
        "Looks great. I'll take the design workshop after lunch, and I can book the bus.\n\nAlex",
        unread = true,
    ),
)

/** The demo's mail: what an ordinary Thursday morning's inbox might hold. */
val DEMO_THREADS: List<DemoThread> = listOf(
    DemoThread(
        "t-dinner",
        "Dinner at ours on Saturday?",
        emptyList(),
        listOf(
            DemoMessage(
                JORDAN,
                listOf(DEMO_ME),
                demoTime(1, "19:12"),
                "Hi Sam,\n\nWe finally finished painting the living room, so we'd love to have you and Alex over " +
                    "for dinner on Saturday. Does 18:30 work? I'm making the lemon pasta you liked last time.\n\nJordan",
            ),
            DemoMessage(
                DEMO_ME,
                listOf(JORDAN),
                demoTime(1, "20:05"),
                "That sounds lovely, count us in! Can we bring anything? Alex has been wanting to try a new apple " +
                    "crumble recipe.\n\nSam",
            ),
            DemoMessage(
                JORDAN,
                listOf(DEMO_ME),
                demoTime(0, "08:52"),
                "Crumble would be perfect. See you Saturday at 18:30!\n\nParking is easiest on Maple Street, and " +
                    "the side gate is open, so come around the back.\n\nJordan",
                unread = true,
            ),
        ),
    ),
    DemoThread(OFFSITE_THREAD, "Spring offsite: agenda draft", emptyList(), OFFSITE_MAIL),
    DemoThread(
        "t-weekend-gardener",
        "November: planting garlic and putting the beds to rest",
        listOf(PROMOTIONS),
        listOf(
            DemoMessage(
                GARDENER,
                listOf(DEMO_ME),
                demoTime(0, "06:00"),
                "This month: why fall is the best time to plant garlic, mulching 101, and a reader's tour of a tiny " +
                    "balcony garden.",
                unread = true,
            ),
        ),
    ),
    DemoThread(
        "t-checkin",
        "Your flight to Lisbon is booked",
        listOf(TRAVEL),
        listOf(
            DemoMessage(
                AIRLINE,
                listOf(DEMO_ME),
                demoTime(12, "07:10"),
                "Your flight AA 214 to Lisbon departs Friday, November 20 at 21:40. Choose your seats any time before check-in.",
            ),
        ),
    ),
    DemoThread(
        "t-package",
        "Your package has shipped",
        emptyList(),
        listOf(
            DemoMessage(
                PARCELS,
                listOf(DEMO_ME),
                demoTime(0, "07:34"),
                "Good news: your order of 1 item is on its way and should arrive Monday, November 16.",
            ),
        ),
    ),
    DemoThread(
        HOUSE_THREAD,
        "Spare key and alarm code",
        emptyList(),
        listOf(
            DemoMessage(
                ELENA,
                listOf(DEMO_ME),
                demoTime(1, "21:40"),
                "Hi Sam,\n\nThanks again for looking after the house while we're away. The spare key is in the " +
                    "lockbox by the back door, code 4821. The alarm code is 1937, then press Off.\n\nThe Wi-Fi is " +
                    "GarciaHome and the password is on the fridge. Pepper gets one scoop in the morning and one at " +
                    "night.\n\nSee you on the 22nd,\nElena",
                encrypted = true,
            ),
        ),
    ),
    DemoThread(
        "t-oak",
        "The wool blankets are back, plus 20% off throws",
        listOf(PROMOTIONS),
        listOf(
            DemoMessage(
                OAK,
                listOf(DEMO_ME),
                demoTime(1, "11:30"),
                "Our best-selling wool blankets are back in stock in six new colors.",
            ),
        ),
    ),
    DemoThread(
        "t-library",
        "Your holds are ready for pickup",
        emptyList(),
        listOf(
            DemoMessage(
                LIBRARY,
                listOf(DEMO_ME),
                demoTime(1, "15:48"),
                "2 items are waiting for you at the Maple Grove branch until November 19: The Lost Orchard and " +
                    "A Field Guide to Clouds.",
            ),
        ),
    ),
    DemoThread(
        "t-kitchen",
        "5 cozy soups for chilly nights",
        listOf(PROMOTIONS),
        listOf(
            DemoMessage(
                KITCHEN,
                listOf(DEMO_ME),
                demoTime(1, "17:00"),
                "Roasted squash, white bean and kale, and three more soups that come together in under 40 minutes.",
            ),
        ),
    ),
    DemoThread(
        "t-apartment",
        "Your stay in Alfama is confirmed",
        listOf(TRAVEL),
        listOf(
            DemoMessage(
                STAYS,
                listOf(DEMO_ME),
                demoTime(11, "10:25"),
                "Booking confirmed: 4 nights in a two-bedroom apartment in Alfama, Lisbon. Check-in from 15:00.",
            ),
        ),
    ),
    DemoThread(
        "t-swim",
        "Winter swim lessons: sign-up opens Monday",
        emptyList(),
        listOf(
            DemoMessage(
                REC_CENTER,
                listOf(DEMO_ME),
                demoTime(0, "07:00"),
                "Registration for winter swim lessons opens Monday, November 16 at 09:00. Classes fill quickly, so " +
                    "we suggest signing up early.",
            ),
        ),
    ),
    DemoThread(
        "t-dentist",
        "Reminder: cleaning on Tue, Nov 17 at 14:30",
        emptyList(),
        listOf(
            DemoMessage(
                DENTIST,
                listOf(DEMO_ME),
                demoTime(3, "10:05"),
                "Hi Sam, this is a reminder of your cleaning with Dr. Morales on Tuesday, November 17 at 14:30. " +
                    "Reply C to confirm or call us to reschedule.",
            ),
        ),
    ),
    DemoThread(
        "t-hike",
        "Photos from Sunday's hike",
        emptyList(),
        listOf(
            DemoMessage(
                ELENA,
                listOf(DEMO_ME, MAYA),
                demoTime(4, "21:03"),
                "What a day! I put all the photos in one album, including the one of the three of us at the top.",
            ),
        ),
    ),
    DemoThread(
        "t-lisbon",
        "Lisbon trip: itinerary and bookings",
        listOf(TRAVEL),
        listOf(
            DemoMessage(
                MAYA,
                listOf(DEMO_ME),
                demoTime(10, "18:40"),
                "Flights are booked! I made a shared itinerary with the apartment, the tram tour and the day trip to " +
                    "Sintra.",
            ),
        ),
    ),
)

/** A demo todo: its text and when it was made. */
data class DemoTodo(
    /** doc id */
    val id: String,
    /** text */
    val text: String,
    /** when it was made, epoch milliseconds */
    val createdAt: Long,
)

/** The demo's todos, among the mail in the inbox and listed in Todos. */
val DEMO_TODOS: List<DemoTodo> = listOf(
    DemoTodo("todo-plumber", "Call the plumber about the kitchen sink", demoTime(0, "07:50")),
    DemoTodo("todo-card", "Buy a birthday card for Mom", demoTime(1, "18:20")),
    DemoTodo("todo-passport", "Renew passport before the Lisbon trip", demoTime(5, "20:15")),
    DemoTodo("todo-plants", "Water the plants", demoTime(1, "12:00")),
    DemoTodo("todo-cleaning", "Pick up the dry cleaning", demoTime(1, "08:30")),
    DemoTodo("todo-bike", "Take the bike in for a tune-up", demoTime(7, "10:00")),
    DemoTodo("todo-recipe", "Send Jordan the crumble recipe", demoTime(8, "19:45")),
)

private val RFC_DATE = DateTimeFormatter.ofPattern("EEE, d MMM yyyy HH:mm:ss Z", Locale.US)

// History ids rise message by message, in the order the list gives them.
private const val FIRST_HISTORY_ID = 1000L

// When the demo's OpenPGP keys were made, well before any of its mail.
private val KEYS_MADE: Long = demoTime(60, "12:00")

private const val CRLF = "\r\n"

private fun address(person: Person) = "${person.name} <${person.email}>"

private fun base64Url(text: String): String = Base64.getUrlEncoder().withoutPadding().encodeToString(text.toByteArray())

/**
 * A Gmail that answers from [DEMO_THREADS] and makes no changes; every other request, contacts and Calendar too, gets
 * an empty answer. Encrypted messages are sealed with keys made here, which [keyOf] gives the test.
 */
class DemoGmail(private val threads: List<DemoThread> = DEMO_THREADS) : HttpTransport {
    private val messageIds: Map<DemoMessage, String>
    private val historyIds: Map<DemoMessage, Long>

    init {
        val all = threads.flatMap { thread -> thread.messages.mapIndexed { index, message -> Triple(thread, index, message) } }
            .sortedBy { (_, _, message) -> message.date }
        messageIds = all.associate { (thread, index, message) -> message to "${thread.id}-m$index" }
        historyIds = all.mapIndexed { order, (_, _, message) -> message to FIRST_HISTORY_ID + order }.toMap()
    }

    private val encrypted: List<Pair<DemoThread, DemoMessage>> =
        threads.flatMap { thread -> thread.messages.filter { it.encrypted }.map { thread to it } }

    private val keys: Map<Person, KeyPair> by lazy {
        encrypted.flatMap { (_, message) -> message.to + message.from }.distinct()
            .associateWith { generateKeyPair(it.email, it.name, Date(KEYS_MADE)) }
    }

    // Each encrypted message's whole RFC 822 text, by message id.
    private val raws: Map<String, String> by lazy {
        encrypted.associate { (thread, message) ->
            val id = messageIds.getValue(message)
            val plain = (
                outerHeaders(thread, message) + listOf("Content-Type: text/plain; charset=UTF-8", "", message.body.replace("\n", CRLF))
                ).joinToString(CRLF)
            val recipients = (message.to + message.from).distinct().map { keys.getValue(it).publicKey }
            id to encryptMime(plain, recipients, keys.getValue(message.from).privateKey, "demo-$id", Date(message.date))
        }
    }

    /** The key pair made for [person], who sent or received encrypted demo mail. */
    fun keyOf(person: Person): KeyPair = keys.getValue(person)

    /** The latest history id, the account's own. */
    val historyId: Long = FIRST_HISTORY_ID + threads.sumOf { it.messages.size }

    /** A thread's history id: its latest message's. */
    fun historyIdOf(threadId: String): Long = threads.first { it.id == threadId }.messages.maxOf { historyIds.getValue(it) }

    private fun labelsOf(thread: DemoThread, message: DemoMessage): List<String> = buildList {
        if (message.from == DEMO_ME) add("SENT") else if (thread.inbox) add("INBOX")
        if (message.unread) add("UNREAD")
        addAll(thread.labels)
    }

    private fun threadLabels(thread: DemoThread): Set<String> = thread.messages.flatMapTo(mutableSetOf()) { labelsOf(thread, it) }

    // Whether the thread matches the list's label ids and the query terms this demo meets.
    private fun matches(thread: DemoThread, labelIds: List<String>, query: String): Boolean {
        val labels = threadLabels(thread)
        if (!labels.containsAll(labelIds)) return false
        val names = labels.map { USER_LABELS[it]?.lowercase() ?: it.lowercase() }
        return query.split(" ").filter { it.isNotBlank() }.all { term ->
            val negated = term.startsWith("-")
            val bare = term.removePrefix("-").lowercase()
            val has = when {
                bare.startsWith("category:") -> "CATEGORY_${bare.removePrefix("category:").uppercase()}" in labels
                bare.startsWith("label:") -> bare.removePrefix("label:") in names
                bare.startsWith("is:") -> bare.removePrefix("is:").uppercase() in labels
                bare.startsWith("in:") -> bare.removePrefix("in:").uppercase() in labels || bare == "in:anywhere"
                else -> true
            }
            has != negated
        }
    }

    // The headers outside any encryption: an encrypted message's subject is hidden there.
    private fun outerHeaders(thread: DemoThread, message: DemoMessage): List<String> {
        val id = messageIds.getValue(message)
        val subject = if (message == thread.messages.first()) thread.subject else "Re: ${thread.subject}"
        return listOf(
            "From: ${address(message.from)}",
            "To: ${message.to.joinToString(", ", transform = ::address)}",
            "Subject: $subject",
            "Date: ${RFC_DATE.format(Instant.ofEpochMilli(message.date).atZone(DEMO_ZONE))}",
            "Message-ID: <$id@example.com>",
            "MIME-Version: 1.0",
        )
    }

    private fun threadJson(thread: DemoThread): JsonObject = buildJsonObject {
        put("id", thread.id)
        put("historyId", historyIdOf(thread.id).toString())
        putJsonArray("messages") {
            for (message in thread.messages) addJsonObject {
                put("id", messageIds.getValue(message))
                put("threadId", thread.id)
                put("historyId", historyIds.getValue(message).toString())
                put("internalDate", message.date.toString())
                put("snippet", if (message.encrypted) "" else message.body.replace("\n", " ").take(SNIPPET_LENGTH))
                put("labelIds", buildJsonArray { labelsOf(thread, message).forEach { add(JsonPrimitive(it)) } })
                putJsonObject("payload") { if (message.encrypted) encryptedPayload(thread, message) else plainPayload(thread, message) }
            }
        }
    }

    private fun JsonObjectBuilder.plainPayload(thread: DemoThread, message: DemoMessage) {
        put("mimeType", "text/plain")
        putJsonArray("headers") {
            for (line in outerHeaders(thread, message)) header(line.substringBefore(": "), line.substringAfter(": "))
            header("Content-Type", "text/plain; charset=UTF-8")
            for ((name, value) in message.headers) header(name, value)
        }
        putJsonObject("body") {
            put("size", message.body.length)
            put("data", base64Url(message.body))
        }
    }

    // PGP/MIME as Gmail's `full` format gives it: the hidden subject outside, the armored message as an attachment.
    private fun JsonObjectBuilder.encryptedPayload(thread: DemoThread, message: DemoMessage) {
        put("mimeType", "multipart/encrypted")
        putJsonArray("headers") {
            for (line in outerHeaders(thread, message)) {
                val name = line.substringBefore(": ")
                header(name, if (name == "Subject") OBSCURED_SUBJECT else line.substringAfter(": "))
            }
            header("Content-Type", "multipart/encrypted; protocol=\"application/pgp-encrypted\"")
        }
        putJsonObject("body") { put("size", 0) }
        putJsonArray("parts") {
            addJsonObject {
                put("partId", "0")
                put("mimeType", "application/pgp-encrypted")
                putJsonObject("body") {
                    put("size", "Version: 1".length)
                    put("data", base64Url("Version: 1"))
                }
            }
            addJsonObject {
                put("partId", "1")
                put("mimeType", "application/octet-stream")
                put("filename", "encrypted.asc")
                putJsonObject("body") {
                    put("size", 0)
                    put("attachmentId", "${messageIds.getValue(message)}-asc")
                }
            }
        }
    }

    private fun JsonArrayBuilder.header(name: String, value: String) = addJsonObject {
        put("name", name)
        put("value", value)
    }

    private fun labelsJson(): JsonObject = buildJsonObject {
        putJsonArray("labels") {
            for (id in SYSTEM_LABELS) addJsonObject {
                put("id", id)
                put("name", id)
                put("type", "system")
            }
            for ((id, name) in USER_LABELS) addJsonObject { userLabel(id, name) }
        }
    }

    private fun JsonObjectBuilder.userLabel(id: String, name: String) {
        put("id", id)
        put("name", name)
        put("type", "user")
        put("labelListVisibility", "labelShow")
        putJsonObject("color") {
            put("textColor", "#ffffff")
            put("backgroundColor", "#4a86e8")
        }
    }

    override suspend fun send(method: String, url: String, headers: Map<String, String>, body: String?): HttpResponse {
        val path = url.substringAfter("/users/me").substringBefore("?")
        val params = url.substringAfter("?", "").split("&").filter { it.contains("=") }.map { pair ->
            URLDecoder.decode(pair.substringBefore("="), "UTF-8") to URLDecoder.decode(pair.substringAfter("="), "UTF-8")
        }
        val json: Any = when {
            method != "GET" -> JsonObject(emptyMap())
            path == "/profile" -> buildJsonObject {
                put("emailAddress", DEMO_ME.email)
                put("historyId", historyId.toString())
            }
            path == "/labels" -> labelsJson()
            path.startsWith("/labels/") -> buildJsonObject {
                val id = path.removePrefix("/labels/")
                val name = USER_LABELS[id]
                if (name != null) {
                    userLabel(id, name)
                } else {
                    put("id", id)
                    put("type", "system")
                }
            }
            path == "/threads" -> {
                val labelIds = params.filter { it.first == "labelIds" }.map { it.second }
                val query = params.firstOrNull { it.first == "q" }?.second.orEmpty()
                val found = threads.filter { matches(it, labelIds, query) }.sortedByDescending { it.messages.last().date }
                buildJsonObject {
                    putJsonArray("threads") {
                        for (thread in found) addJsonObject {
                            put("id", thread.id)
                            put("historyId", historyIdOf(thread.id).toString())
                        }
                    }
                    put("resultSizeEstimate", found.size)
                }
            }
            path.startsWith("/threads/") -> threads.firstOrNull { it.id == path.removePrefix("/threads/") }?.let(::threadJson)
                ?: return HttpResponse(NOT_FOUND, """{"error":{"code":404,"message":"Not Found"}}""")
            path.startsWith("/messages/") && params.any { it == ("format" to "raw") } -> {
                val id = path.removePrefix("/messages/")
                val raw = raws[id] ?: return HttpResponse(NOT_FOUND, """{"error":{"code":404,"message":"Not Found"}}""")
                buildJsonObject {
                    put("id", id)
                    put("threadId", encrypted.first { (_, message) -> messageIds.getValue(message) == id }.first.id)
                    put("raw", base64Url(raw))
                }
            }
            path == "/history" -> buildJsonObject { put("historyId", historyId.toString()) }
            path == "/settings/sendAs" -> buildJsonObject {
                putJsonArray("sendAs") {
                    addJsonObject {
                        put("sendAsEmail", DEMO_ME.email)
                        put("displayName", DEMO_ME.name)
                        put("isPrimary", true)
                        put("isDefault", true)
                    }
                }
            }
            else -> JsonObject(emptyMap())
        }
        return HttpResponse(OK, json.toString())
    }

    private companion object {
        const val OK = 200
        const val NOT_FOUND = 404
        const val SNIPPET_LENGTH = 140
        val SYSTEM_LABELS = listOf("INBOX", "SENT", "UNREAD", "STARRED", "IMPORTANT", "DRAFT", "SPAM", "TRASH", PROMOTIONS)
        val USER_LABELS = mapOf(TRAVEL to "Travel")
    }
}
