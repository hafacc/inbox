package cc.hafa.inbox.ui

import androidx.activity.BackEventCompat
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.AnimationVector1D
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.Send
import androidx.compose.material.icons.outlined.AttachFile
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.Description
import androidx.compose.material.icons.outlined.FormatBold
import androidx.compose.material.icons.outlined.FormatItalic
import androidx.compose.material.icons.outlined.Image
import androidx.compose.material.icons.outlined.KeyboardArrowDown
import androidx.compose.material.icons.outlined.Link
import androidx.compose.material.icons.outlined.Lock
import androidx.compose.material.icons.outlined.Block
import androidx.compose.material.icons.outlined.WarningAmber
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.ripple
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.coerceIn
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import cc.hafa.inbox.core.compose.ComposeKind
import cc.hafa.inbox.core.compose.DraftFile
import cc.hafa.inbox.core.compose.MAX_MESSAGE_BYTES
import cc.hafa.inbox.core.compose.QuotedMessage
import cc.hafa.inbox.core.compose.SIGNATURE_SEPARATOR
import cc.hafa.inbox.core.compose.addressKey
import cc.hafa.inbox.core.compose.addressProblem
import cc.hafa.inbox.core.compose.encodedSize
import cc.hafa.inbox.core.compose.imageAlt
import cc.hafa.inbox.core.compose.isEmailAddress
import cc.hafa.inbox.core.compose.quoteText
import cc.hafa.inbox.core.contacts.Contact
import cc.hafa.inbox.core.contacts.suggestContacts
import cc.hafa.inbox.core.mail.Person
import cc.hafa.inbox.core.mail.formatSize
import cc.hafa.inbox.core.mail.parseAddress
import cc.hafa.inbox.pgp.ChipMark
import cc.hafa.inbox.pgp.EncryptionMark
import cc.hafa.inbox.pgp.chipMark
import cc.hafa.inbox.pgp.SendEncryption
import cc.hafa.inbox.pgp.encryptionMark
import cc.hafa.inbox.pgp.encryptionNote
import cc.hafa.inbox.pgp.isEncryptingAddress
import cc.hafa.inbox.pgp.sendEncryption
import cc.hafa.inbox.pgp.warningText
import cc.hafa.inbox.core.send.OutboxDoc
import cc.hafa.inbox.core.send.OutboxStatus
import cc.hafa.inbox.core.send.SendDone
import cc.hafa.inbox.core.send.SendSuggestions
import cc.hafa.inbox.core.send.inFlight
import cc.hafa.inbox.core.send.retryingDetail
import cc.hafa.inbox.core.send.retryingText
import cc.hafa.inbox.mail.ComposeField
import cc.hafa.inbox.mail.ComposeSession
import cc.hafa.inbox.mail.RecipientField
import cc.hafa.inbox.mail.SendNotice
import cc.hafa.inbox.mail.describeFile
import cc.hafa.inbox.mail.missingFilesText
import cc.hafa.inbox.mail.Sending
import cc.hafa.inbox.pgp.EncryptionStatus
import cc.hafa.inbox.ui.theme.paper
import coil3.compose.AsyncImage
import coil3.request.ImageRequest
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

private const val AUTOSAVE_DELAY_MS = 1_500L
private const val THUMBNAIL_PX = 256
private val ADDRESS_SEPARATORS = charArrayOf(',', ';', ' ', '\n')

// Held by an empty address field after its chips (a zero-width space), for backspace to delete.
internal const val ADDRESS_SENTINEL = "\u200B"

/** What an edit of an address field does. */
internal sealed interface AddressEdit {
    /** backspace in the empty field: take off the last recipient */
    data object RemoveLast : AddressEdit

    /** a separator typed after [text]: make it a recipient */
    data class Finish(
        /** the address typed, separator and all */
        val text: String,
    ) : AddressEdit

    /** ordinary typing, leaving [value] in the field */
    data class Type(
        /** the field's text and cursor, without the sentinel */
        val value: TextFieldValue,
    ) : AddressEdit
}

/** What [next] does to an address field that showed [shown] (the sentinel alone when empty after chips). */
internal fun addressEdit(shown: String, next: TextFieldValue): AddressEdit {
    val raw = next.text.replace(ADDRESS_SENTINEL, "")
    // Taking the sentinel off the front shifts the cursor and what the keyboard is composing.
    val shift = if (next.text.startsWith(ADDRESS_SENTINEL)) ADDRESS_SENTINEL.length else 0
    return when {
        shown == ADDRESS_SENTINEL && next.text.isEmpty() -> AddressEdit.RemoveLast
        raw.isNotEmpty() && raw.last() in ADDRESS_SEPARATORS -> AddressEdit.Finish(raw)
        else -> {
            val cursor = (next.selection.start - shift).coerceIn(0, raw.length)
            val composing = next.composition?.let { TextRange((it.start - shift).coerceIn(0, raw.length), (it.end - shift).coerceIn(0, raw.length)) }
            AddressEdit.Type(TextFieldValue(raw, TextRange(cursor), composing))
        }
    }
}



// How far a back gesture draws the composer down, and how long it takes to go back up: as long as the composer's
// slide out, so a close that the gesture let go of ends where it would have.
private val BACK_REACH = 64.dp
private const val BACK_SETTLE_MS = 220

/** The composer following a back gesture: down by up to [reach] pixels of [drop], and back up once let go or called off. */
private class ComposerBackDrag(
    private val scope: CoroutineScope,
    private val drop: Animatable<Float, AnimationVector1D>,
    private val reach: Float,
) : BackFollower {
    override suspend fun follow(event: BackEventCompat) = drop.snapTo(reach * event.progress)

    override fun released() {
        scope.launch { drop.animateTo(0f, tween(BACK_SETTLE_MS, easing = OpenEasing)) }
    }

    override fun canceled() {
        scope.launch { drop.animateTo(0f, tween(BACK_SETTLE_MS, easing = OpenEasing)) }
    }
}

/** An address typed into a recipient field, if it is one. */
private fun typedPerson(text: String): Person? {
    val trimmed = text.trim().trim(*ADDRESS_SEPARATORS)
    return if (trimmed.isEmpty()) {
        null
    } else {
        parseAddress(trimmed).takeIf { isEmailAddress(it.email) }
    }
}

/**
 * The full-screen composer: a plain top bar (close, minimize, attach, Send with schedule), From,
 * To/Cc/Bcc with contact suggestions, subject, the markdown body with its files, and a light
 * formatting row above the keyboard. What's typed autosaves as a Gmail draft. A failed send's View
 * closes it and calls [onViewOutbox]. Minimize, or dragging the top bar down (moving the composer
 * by [drop]), closes the keyboard and calls [onPark]. "Set up encryption", shown when the account has
 * no key though every recipient has one, calls [onEncryptionSettings].
 */
@Composable
fun ComposeScreen(
    session: ComposeSession,
    sending: Sending,
    onViewOutbox: () -> Unit,
    drop: Animatable<Float, AnimationVector1D>,
    onPark: () -> Unit,
    onEncryptionSettings: () -> Unit,
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val senders by sending.senders.collectAsStateWithLifecycle()
    val contacts by sending.contacts.contacts.collectAsStateWithLifecycle()
    val sendStats by sending.sendStats.stats.collectAsStateWithLifecycle()
    val settings by sending.account.settings.collectAsStateWithLifecycle()
    val outboxDocs by sending.outbox.docs.collectAsStateWithLifecycle()
    val knownKeys by sending.encryption.directory.known.collectAsStateWithLifecycle()
    val encryptionStatus by sending.encryption.status.collectAsStateWithLifecycle()
    val hasKey = settings.pgp != null
    val recipients by remember(session) { derivedStateOf { session.to + session.cc + session.bcc } }
    val recipientEmails = remember(recipients) { recipients.map { addressKey(it.email) } }
    val fromHafa = isEncryptingAddress(session.from.email)
    // Looked up without a key of the account's own too, to say when encrypting would have been possible.
    LaunchedEffect(fromHafa, recipientEmails) {
        if (fromHafa) sending.encryption.directory.request(recipientEmails)
    }
    val keys = if (fromHafa) knownKeys else emptyMap()
    // Until the account doc is read it isn't known whether the account has a key, so nothing shows.
    val encryption = remember(session.from.email, recipients, keys, hasKey, encryptionStatus) {
        if (encryptionStatus == EncryptionStatus.LOADING) {
            SendEncryption.Plain
        } else {
            sendEncryption(session.from.email, recipients, keys, hasKey, encryptionStatus == EncryptionStatus.UNLOCKED)
        }
    }
    val mark = encryptionMark(encryption, session.sendUnencrypted)
    val warning = warningText(encryption, session.sendUnencrypted)
    // What waits for an unlock: a send, a schedule or saving an edited scheduled send; null for the composer's own Unlock.
    var unlockThen by remember { mutableStateOf<(() -> Unit)?>(null) }
    var unlockLabel by remember { mutableStateOf("Unlock") }
    var unlocking by remember { mutableStateOf(false) }
    var checking by remember { mutableStateOf(false) }
    var notSent by remember(session) { mutableStateOf(false) }

    // Encrypted mail never goes unsigned or quietly in the clear: once every lookup is in, a locked phone asks first.
    fun whenReady(label: String, action: () -> Unit) {
        if (checking) return
        checking = true
        scope.launch {
            try {
                if (sending.needsUnlock(session)) {
                    unlockThen = action
                    unlockLabel = label
                    unlocking = true
                } else {
                    action()
                }
            } finally {
                checking = false
            }
        }
    }
    // While its send is going out or being retried, the draft is shown read-only (docs/compose-contract.md).
    val lockedBy = outboxDocs.firstOrNull { it.id == session.outboxId }?.takeIf { it.inFlight }
    // a file of its reopened draft that didn't load keeps it read-only too, so no save drops the file.
    val missing = session.missingFiles.map { it.file.filename }
    val locked = lockedBy != null || missing.isNotEmpty()
    val typed = session.typedAddresses
    var scheduling by rememberSaveable { mutableStateOf(false) }
    // send's own action and the sheet's other one: Send & done on a reply, by the setting.
    val choices = SendDone.choices(session.kind != ComposeKind.NEW && session.threadId != null, settings.sendMarksDone)
    // the sheet's "Mark the thread done" for a scheduled send, once changed here; else the setting's,
    // but off for a message opened from the Outbox, whose thread wasn't being answered just now.
    var scheduleDoneChoice by rememberSaveable(session) { mutableStateOf<Boolean?>(null) }
    val scheduleDone = choices.scheduleDone?.let { scheduleDoneChoice ?: (it && session.outboxId == null) }

    // Closes the composer, then runs [then]; an edited scheduled send asks to unlock first, and nothing happens if that's called off.
    fun requestClose(then: () -> Unit = {}) {
        val close = {
            sending.close(session)
            then()
        }
        if (!locked && sending.editsSchedule(session)) whenReady("Unlock and save", close) else close()
    }

    // send now with undo; [done] marks a reply's thread done too.
    fun sendNow(done: Boolean) {
        sending.send(session, System.currentTimeMillis() + SendSuggestions.UNDO_SEND_DELAY_MS, null, undoable = true, done = done)
    }

    LaunchedEffect(session) {
        snapshotFlow { session.changes() }.drop(1).collectLatest {
            delay(AUTOSAVE_DELAY_MS)
            sending.autosave(session, session.renderedContent())
        }
    }
    LaunchedEffect(session) {
        val start = session.typed()
        snapshotFlow { session.typed() }.first { it != start }
        session.edited = true
    }

    fun commitTyped(): Boolean {
        var ok = true
        for (field in RecipientField.entries) {
            val text = typed[field].orEmpty()
            if (text.isBlank()) continue
            val person = typedPerson(text)
            if (person == null) {
                ok = false
            } else {
                session.recipients(field) += person
                typed[field] = ""
            }
        }
        return ok
    }

    fun ready(): Boolean {
        val message = when {
            missing.isNotEmpty() -> missingFilesText(missing)
            locked -> "This message is on its way. Cancel the send to change it."
            !commitTyped() -> "Check the addresses: one isn't valid."
            session.to.isEmpty() && session.cc.isEmpty() && session.bcc.isEmpty() -> "Add someone to send it to."
            session.fetching > 0 -> "Wait for the attachments to finish loading."
            session.files.sumOf { encodedSize(it.size) } > MAX_MESSAGE_BYTES -> "Attachments are over Gmail's 35 MB limit."
            else -> addressProblem(listOf(session.from) + session.to + session.cc + session.bcc)
        }
        if (message != null) sending.showNotice(message)
        return message == null
    }

    val attach = rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments()) { uris ->
        for (uri in uris) {
            scope.launch {
                val (name, type) = withContext(Dispatchers.IO) { describeFile(context, uri) }
                sending.addFile(session, name, type, null) { context.contentResolver.openInputStream(uri) }
            }
        }
    }
    // whether the photos being picked go in the message (else they're attached).
    var photosInline by rememberSaveable { mutableStateOf(true) }
    val pickPhotos = rememberLauncherForActivityResult(ActivityResultContracts.PickMultipleVisualMedia()) { uris ->
        if (uris.isEmpty()) return@rememberLauncherForActivityResult
        val inline = photosInline
        scope.launch {
            // one at a time, so they go into the message in the order picked.
            val added = mutableListOf<Pair<String, String>>()
            for (uri in uris) {
                val (name, type) = withContext(Dispatchers.IO) { describeFile(context, uri) }
                val contentId = if (inline) sending.newContentId() else null
                val file = sending.addFile(session, name, type, contentId) { context.contentResolver.openInputStream(uri) }
                if (file != null && contentId != null) added += imageAlt(name) to contentId
            }
            session.body.insertImages(added)
        }
    }

    val focusers = remember { ComposeField.entries.associateWith { FocusRequester() } }
    val keyboard = LocalSoftwareKeyboardController.current
    // A new message starts in To; a reply, a forward or a draft with recipients starts in the body.
    // Drawn again (a turn of the phone), the cursor goes back to the field that had it.
    LaunchedEffect(session) {
        if (!locked) {
            val first = if (session.kind == ComposeKind.NEW && session.to.isEmpty()) ComposeField.TO else ComposeField.BODY
            val field = session.cursorField?.takeIf { session.showCopies || (it != ComposeField.CC && it != ComposeField.BCC) } ?: first
            focusers.getValue(field).requestFocus()
            keyboard?.show()
        }
    }
    val notice by sending.notice.collectAsStateWithLifecycle()
    val focusManager = LocalFocusManager.current

    fun park() {
        keyboard?.hide()
        focusManager.clearFocus()
        onPark()
    }
    val parkDrag = rememberParkDrag(drop, ::park)

    // A back gesture draws the composer down a little; let go, it goes the rest of the way as it closes.
    val backReach = with(LocalDensity.current) { BACK_REACH.toPx() }
    val backDrag = remember(drop, backReach) { ComposerBackDrag(scope, drop, backReach) }
    CompositionLocalProvider(LocalBackFollower provides backDrag) { ScreenBackHandler { requestClose() } }

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(paper.card)
            .statusBarsPadding()
            .navigationBarsPadding()
            .imePadding(),
    ) {
        Column(modifier = Modifier.fillMaxSize()) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(4.dp),
                modifier = Modifier
                    .fillMaxWidth()
                    .height(64.dp)
                    .parkDrag(parkDrag)
                    .padding(start = 4.dp, end = 12.dp),
            ) {
                IconButton(onClick = { requestClose() }) {
                    Icon(Icons.Outlined.Close, contentDescription = "Close", tint = paper.text)
                }
                IconButton(onClick = ::park) {
                    Icon(Icons.Outlined.KeyboardArrowDown, contentDescription = "Minimize", tint = paper.text)
                }
                Spacer(Modifier.weight(1f))
                SendButton(
                    label = choices.primary.label,
                    onSend = { if (ready()) whenReady("Unlock and send") { sendNow(choices.primary.done) } },
                    onMore = { if (ready()) whenReady("Unlock and schedule") { scheduling = true } },
                    moreLabel = if (choices.other != null && session.scheduledAt == null) "More ways to send" else "Schedule send",
                    enabled = !locked && !checking,
                    mark = mark,
                    warning = warning,
                )
            }
            Column(modifier = Modifier.weight(1f).verticalScroll(rememberScrollState())) {
                if (lockedBy != null) {
                    LockedNote(lockedBy) { sending.cancelScheduled(lockedBy) }
                } else if (missing.isNotEmpty()) {
                    MissingNote(missing, loading = session.fetching > 0, onDiscard = { sending.discard(session) }) {
                        sending.retryFiles(session)
                    }
                } else if (session.scheduledAt != null) {
                    Text(
                        "Scheduled. Send again to change the time; closing keeps it as scheduled.",
                        style = MaterialTheme.typography.bodySmall,
                        color = paper.textSecondary,
                        modifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp),
                    )
                }
                FromRow(session, senders, enabled = !locked, onSetUp = onEncryptionSettings.takeIf { encryption == SendEncryption.NoOwnKey })
                RecipientRow(session, RecipientField.TO, "To", typed, contacts, keys, mark, focusers.getValue(ComposeField.TO), enabled = !locked) {
                    if (!session.showCopies && !locked) {
                        TextButton(onClick = { session.showCopies = true }) {
                            Text("Cc Bcc", color = paper.textSecondary, style = MaterialTheme.typography.labelLarge)
                        }
                    }
                }
                if (session.showCopies) {
                    RecipientRow(session, RecipientField.CC, "Cc", typed, contacts, keys, mark, focusers.getValue(ComposeField.CC), enabled = !locked)
                    RecipientRow(session, RecipientField.BCC, "Bcc", typed, contacts, keys, mark, focusers.getValue(ComposeField.BCC), enabled = !locked)
                }
                if (!locked) {
                    EncryptionLine(
                        state = encryption,
                        sendPlain = session.sendUnencrypted,
                        onUnlock = {
                            unlockThen = null
                            unlockLabel = "Unlock"
                            unlocking = true
                        },
                        onSendUnencrypted = {
                            if (ready()) {
                                session.sendUnencrypted = true
                                notSent = false
                                sendNow(choices.primary.done)
                            }
                        },
                        onEncrypt = { session.sendUnencrypted = false },
                    )
                }
                if (notSent && encryption == SendEncryption.Locked && !session.sendUnencrypted) {
                    Text(
                        "Not sent. Unlock encrypted mail, or choose Send without encryption.",
                        style = MaterialTheme.typography.bodySmall,
                        color = paper.snooze,
                        modifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp),
                    )
                }
                val subjectFocus = focusers.getValue(ComposeField.SUBJECT)
                FieldRow("Subject", onTap = { subjectFocus.requestFocus() }) {
                    val subjectValue = TextFieldValue(session.subject, session.subjectSelection.coerceIn(0, session.subject.length))
                    BasicTextField(
                        value = subjectValue,
                        onValueChange = {
                            session.subject = it.text.replace('\n', ' ')
                            session.subjectSelection = it.selection
                        },
                        readOnly = locked,
                        singleLine = true,
                        textStyle = MaterialTheme.typography.bodyMedium.copy(color = paper.text, fontWeight = FontWeight.Medium),
                        cursorBrush = SolidColor(paper.accent),
                        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Next),
                        modifier = Modifier
                            .fillMaxWidth()
                            .focusRequester(subjectFocus)
                            .onFocusChanged { if (it.isFocused) session.cursorField = ComposeField.SUBJECT }
                            .semantics { contentDescription = "Subject" },
                    )
                }
                BodyField(session, sending, locked, focusers.getValue(ComposeField.BODY))
                session.signature?.let { signature ->
                    Text(
                        "$SIGNATURE_SEPARATOR\n$signature",
                        style = MaterialTheme.typography.bodyMedium,
                        color = paper.textSecondary,
                        modifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp),
                    )
                }
                session.quote?.let { quote ->
                    QuoteFold(quote, removable = !locked) { session.quote = null }
                }
                FileList(session, sending, locked)
            }
            if (!locked) {
                FormatRow(
                    session,
                    sending,
                    onPhotos = { inline ->
                        photosInline = inline
                        pickPhotos.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly))
                    },
                    onAttach = { attach.launch(arrayOf("*/*")) },
                )
            }
        }
        // The app's pill sits under the composer, so what it says while the composer is open shows here.
        (notice as? SendNotice.Info ?: notice as? SendNotice.Failed)?.let { shown ->
            SendBar(
                notice = shown,
                onUndo = null,
                onView = { requestClose(onViewOutbox) },
                onOpen = {},
                modifier = Modifier.align(Alignment.BottomCenter).padding(start = 16.dp, end = 16.dp, bottom = 64.dp),
            )
        }
    }

    if (scheduling) {
        ScheduleSheet(
            stats = sendStats,
            vary = settings.vary,
            onDismiss = { scheduling = false },
            onPick = { pick ->
                sending.sendStats.commit(System.currentTimeMillis(), pick.learnAt, pick.source, pick.keyId)
                sending.send(session, pick.sendAt, pick.chosenAt, undoable = false, done = scheduleDone == true)
            },
            other = choices.other?.takeIf { session.scheduledAt == null },
            onOther = { choices.other?.let { sendNow(it.done) } },
            markDone = scheduleDone,
            onMarkDone = { scheduleDoneChoice = it },
        )
    }
    if (unlocking) {
        val action = unlockThen
        UnlockToSendDialog(
            encryption = sending.encryption,
            hasPasskeys = !settings.pgp?.sealed.isNullOrEmpty(),
            confirmLabel = unlockLabel,
            onUnlocked = {
                unlocking = false
                unlockThen = null
                notSent = false
                action?.invoke()
            },
            onDismiss = {
                unlocking = false
                unlockThen = null
                // Nothing was sent or rescheduled; the composer stays open and says so.
                if (action != null) notSent = true
            },
        )
    }
}

// the toolbar under the message: formatting, photos (into the message or attached), files, and Discard.
@Composable
private fun FormatRow(session: ComposeSession, sending: Sending, onPhotos: (inline: Boolean) -> Unit, onAttach: () -> Unit) {
    Column {
        HorizontalDivider(color = paper.separator)
        Row(
            verticalAlignment = Alignment.CenterVertically,
            modifier = Modifier.fillMaxWidth().height(48.dp).background(paper.card).padding(horizontal = 8.dp),
        ) {
            FormatButton(Icons.Outlined.FormatBold, "Bold") { session.body.toggleBold() }
            FormatButton(Icons.Outlined.FormatItalic, "Italic") { session.body.toggleItalic() }
            FormatButton(Icons.Outlined.Link, "Link") { session.body.requestLink() }
            PhotoButton(onPhotos)
            FormatButton(Icons.Outlined.AttachFile, "Attach file", onAttach)
            Spacer(Modifier.weight(1f))
            FormatButton(Icons.Outlined.Delete, "Discard draft") { sending.discard(session) }
        }
    }
}

// the photo button: a small menu asks whether the photos go in the message or are attached.
@Composable
private fun PhotoButton(onPhotos: (inline: Boolean) -> Unit) {
    var open by remember { mutableStateOf(false) }
    Box {
        FormatButton(Icons.Outlined.Image, "Add photos") { open = true }
        DropdownMenu(
            expanded = open,
            onDismissRequest = { open = false },
            containerColor = paper.raised,
            shape = RoundedCornerShape(22.dp),
        ) {
            for ((label, icon, inline) in listOf(
                Triple("Insert in message", Icons.Outlined.Image, true),
                Triple("Attach", Icons.Outlined.AttachFile, false),
            )) {
                DropdownMenuItem(
                    leadingIcon = { Icon(icon, contentDescription = null, tint = paper.textSecondary, modifier = Modifier.size(20.dp)) },
                    text = { Text(label, color = paper.text) },
                    onClick = {
                        open = false
                        onPhotos(inline)
                    },
                )
            }
        }
    }
}

/** Why the draft can't be edited now: its send is under way or being retried, with a way to stop it. */
@Composable
private fun LockedNote(doc: OutboxDoc, onCancel: () -> Unit) {
    Row(
        verticalAlignment = Alignment.CenterVertically,
        modifier = Modifier
            .padding(horizontal = 12.dp, vertical = 4.dp)
            .fillMaxWidth()
            .background(paper.muted, RoundedCornerShape(10.dp))
            .padding(start = 12.dp, end = 4.dp, top = 6.dp, bottom = 6.dp),
    ) {
        Column(modifier = Modifier.weight(1f)) {
            val retrying = doc.status == OutboxStatus.RETRYING
            Text(
                if (retrying) retryingText(doc.nextAttemptAt) else "Sending…",
                style = MaterialTheme.typography.bodyMedium.copy(fontFeatureSettings = "tnum"),
                color = paper.text,
            )
            val detail = if (retrying) retryingDetail(doc.lastErrorCode, doc.lastErrorMessage) else null
            Text(
                listOfNotNull(detail, "To change it, cancel the send first.").joinToString(" "),
                style = MaterialTheme.typography.bodySmall,
                color = paper.textSecondary,
            )
        }
        TextButton(onClick = onCancel) { Text("Cancel send", color = paper.accent) }
    }
}

// says which files of a reopened draft didn't load, with a way to try again or throw the draft away.
@Composable
private fun MissingNote(names: List<String>, loading: Boolean, onDiscard: () -> Unit, onRetry: () -> Unit) {
    Row(
        verticalAlignment = Alignment.CenterVertically,
        modifier = Modifier
            .padding(horizontal = 12.dp, vertical = 4.dp)
            .fillMaxWidth()
            .background(paper.muted, RoundedCornerShape(10.dp))
            .padding(start = 12.dp, end = 4.dp, top = 6.dp, bottom = 6.dp),
    ) {
        Text(
            missingFilesText(names),
            style = MaterialTheme.typography.bodySmall,
            color = paper.danger,
            modifier = Modifier.weight(1f),
        )
        TextButton(onClick = onRetry, enabled = !loading) { Text("Try again", color = paper.accent) }
        TextButton(onClick = onDiscard) { Text("Discard", color = paper.accent) }
    }
}

/** A reply's quote, folded to a quiet "…" that opens it read-only, with a way to leave it out. */
@Composable
private fun QuoteFold(quote: QuotedMessage, removable: Boolean, onRemove: () -> Unit) {
    var open by remember(quote) { mutableStateOf(false) }
    Column(modifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp)) {
        QuoteToggle(open) { open = !open }
        if (open) {
            val text = remember(quote) { quoteText(quote) }
            Text(
                text,
                style = MaterialTheme.typography.bodyMedium,
                color = paper.textSecondary,
                modifier = Modifier.padding(top = 8.dp),
            )
            if (removable) {
                TextButton(onClick = onRemove) { Text("Remove quoted text", color = paper.textSecondary) }
            }
        }
    }
}

/** The composer body's text style. */
@Composable
internal fun bodyStyle() = MaterialTheme.typography.bodyLarge.copy(fontSize = 16.sp, lineHeight = 24.sp)

/**
 * The line under the recipients when everyone has a key but this phone is locked, as on web
 * ([encryptionNote]): [sendPlain] once the user chose to send without encryption.
 */
@Composable
internal fun EncryptionLine(
    state: SendEncryption,
    sendPlain: Boolean,
    onUnlock: () -> Unit,
    onSendUnencrypted: () -> Unit,
    onEncrypt: () -> Unit,
) {
    val text = encryptionNote(state, sendPlain) ?: return
    val asks = state == SendEncryption.Locked && !sendPlain
    FlowRow(
        verticalArrangement = Arrangement.Center,
        itemVerticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
        modifier = Modifier.fillMaxWidth().padding(start = 16.dp, end = 8.dp, top = 6.dp),
    ) {
        Icon(
            if (asks) Icons.Outlined.Lock else Icons.Outlined.WarningAmber,
            contentDescription = null,
            tint = if (asks) paper.lock else paper.snooze,
            modifier = Modifier.size(14.dp),
        )
        Text(text, style = MaterialTheme.typography.bodySmall, color = paper.textSecondary)
        if (asks) {
            LineButton("Unlock", onUnlock)
            LineButton("Send without encryption", onSendUnencrypted)
        } else {
            LineButton("Encrypt instead", onEncrypt)
        }
    }
}

@Composable
private fun LineButton(label: String, onClick: () -> Unit) {
    TextButton(onClick = onClick) {
        Text(label, style = MaterialTheme.typography.labelMedium, fontWeight = FontWeight.SemiBold, color = paper.accent)
    }
}

/** the body, its inline images drawn from the draft's files; on its own so typing redraws only this field. */
@Composable
private fun BodyField(session: ComposeSession, sending: Sending, locked: Boolean, focusRequester: FocusRequester) {
    val images = remember(session, sending) { DraftImageLoader({ session.files }) { sending.drafts.read(session.localId, it) } }
    RichBodyField(
        session.body,
        readOnly = locked,
        focusRequester = focusRequester,
        images = images,
        modifier = Modifier
            .padding(horizontal = 16.dp, vertical = 12.dp)
            .onFocusChanged { if (it.hasFocus) session.cursorField = ComposeField.BODY },
    )
}

/** the attachments, and a note while they are still being fetched; inline images show in the message itself. */
@Composable
private fun FileList(session: ComposeSession, sending: Sending, locked: Boolean) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.padding(16.dp)) {
        for (file in session.files.filter { it.contentId == null }) {
            FileCard(file, { sending.drafts.read(session.localId, file) }, removable = !locked) {
                session.files.remove(file)
            }
        }
        if (session.fetching > 0) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                CircularProgressIndicator(color = paper.accent, strokeWidth = 2.dp, modifier = Modifier.size(16.dp))
                Text("Getting attachments…", style = MaterialTheme.typography.bodySmall, color = paper.textSecondary)
            }
        }
    }
}

/**
 * The composer's Send (with [mark] after its [label]) and its menu of other ways to send; [warning]
 * says why a message with a warning mark goes as is.
 */
@Composable
internal fun SendButton(
    label: String,
    onSend: () -> Unit,
    onMore: () -> Unit,
    moreLabel: String,
    enabled: Boolean,
    mark: EncryptionMark?,
    warning: String? = null,
) {
    // Said with the mark, so the button still reads as Send.
    val spoken = when (mark) {
        EncryptionMark.LOCK -> "$label, encrypted"
        EncryptionMark.WARNING -> "$label, ${(warning ?: "Not encrypted").replaceFirstChar { it.lowercase() }}"
        null -> label
    }
    Row(
        modifier = Modifier
            .padding(start = 4.dp)
            .clip(CircleShape)
            .height(48.dp)
            .alpha(if (enabled) 1f else 0.4f),
    ) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            modifier = Modifier
                .fillMaxHeight()
                .background(paper.accent)
                .clickable(enabled = enabled, onClickLabel = label, role = Role.Button, onClick = onSend)
                .semantics { contentDescription = spoken }
                .padding(start = 18.dp, end = 14.dp),
        ) {
            Icon(Icons.AutoMirrored.Outlined.Send, contentDescription = null, tint = paper.onAccent, modifier = Modifier.size(16.dp))
            Text(label, color = paper.onAccent, fontWeight = FontWeight.SemiBold, style = MaterialTheme.typography.labelLarge)
            when (mark) {
                EncryptionMark.LOCK -> Icon(Icons.Outlined.Lock, contentDescription = null, tint = paper.onAccent, modifier = Modifier.size(16.dp))
                EncryptionMark.WARNING -> Icon(Icons.Outlined.WarningAmber, contentDescription = null, tint = paper.onAccent, modifier = Modifier.size(16.dp))
                null -> Unit
            }
        }
        Box(Modifier.width(1.dp).fillMaxHeight().background(paper.onAccent.copy(alpha = 0.3f)))
        Box(
            contentAlignment = Alignment.Center,
            modifier = Modifier
                .width(48.dp)
                .fillMaxHeight()
                .background(paper.accent)
                .clickable(enabled = enabled, onClickLabel = moreLabel, role = Role.Button, onClick = onMore)
                .semantics { contentDescription = moreLabel },
        ) {
            Icon(Icons.Outlined.KeyboardArrowDown, contentDescription = null, tint = paper.onAccent, modifier = Modifier.size(18.dp))
        }
    }
}

/** A labeled line of the composer; with [onTap], a tap anywhere on it outside its controls (its label too) puts the cursor in its field. */
@Composable
private fun FieldRow(label: String, trailing: @Composable () -> Unit = {}, onTap: (() -> Unit)? = null, content: @Composable () -> Unit) {
    val tap by rememberUpdatedState(onTap)
    // Focusing a field that already has focus doesn't bring back a keyboard the user put away.
    val keyboard = LocalSoftwareKeyboardController.current
    Column {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            modifier = Modifier
                .fillMaxWidth()
                .heightIn(min = 56.dp)
                .then(if (onTap == null) Modifier else Modifier.pointerInput(Unit) { detectTapGestures { tap?.invoke(); keyboard?.show() } })
                .padding(start = 16.dp, end = 12.dp, top = 6.dp, bottom = 6.dp),
        ) {
            Text(label, style = MaterialTheme.typography.bodyMedium, color = paper.textSecondary, modifier = Modifier.width(56.dp))
            Box(modifier = Modifier.weight(1f)) { content() }
            trailing()
        }
        HorizontalDivider(color = paper.separator)
    }
}

/** The From line and its picker; with [onSetUp], a "Set up encryption" button at its end. */
@Composable
internal fun FromRow(session: ComposeSession, senders: List<Person>, enabled: Boolean, onSetUp: (() -> Unit)? = null) {
    var open by remember { mutableStateOf(false) }
    val trailing: @Composable () -> Unit = {
        if (onSetUp != null) {
            TextButton(onClick = onSetUp) {
                Text("Set up encryption", style = MaterialTheme.typography.labelLarge, fontWeight = FontWeight.SemiBold, color = paper.accent)
            }
        }
    }
    FieldRow("From", trailing) {
        Box {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(4.dp),
                modifier = Modifier
                    .clip(CircleShape)
                    .clickable(enabled = enabled && senders.size > 1, onClickLabel = "Change sender") { open = true }
                    .padding(horizontal = 10.dp, vertical = 10.dp)
                    .semantics { contentDescription = "From: ${session.from.email}" },
            ) {
                Text(session.from.email, style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.Medium, color = paper.text)
                if (enabled && senders.size > 1) {
                    Icon(Icons.Outlined.KeyboardArrowDown, contentDescription = null, tint = paper.textSecondary, modifier = Modifier.size(16.dp))
                }
            }
            DropdownMenu(
                expanded = open,
                onDismissRequest = { open = false },
                containerColor = paper.raised,
                shape = RoundedCornerShape(22.dp),
            ) {
                for (sender in senders) {
                    val chosen = sender.email.equals(session.from.email, ignoreCase = true)
                    DropdownMenuItem(
                        leadingIcon = { Avatar(sender, size = 32.dp, single = true) },
                        trailingIcon = {
                            if (chosen) Icon(Icons.Outlined.Check, contentDescription = "Selected", tint = paper.accent, modifier = Modifier.size(18.dp))
                        },
                        text = {
                            Column(modifier = Modifier.padding(vertical = 6.dp)) {
                                Text(sender.email, color = paper.text, fontWeight = if (chosen) FontWeight.SemiBold else FontWeight.Normal)
                                if (sender.name.isNotEmpty()) Text(sender.name, style = MaterialTheme.typography.bodySmall, color = paper.textSecondary)
                            }
                        },
                        onClick = {
                            session.from = sender
                            open = false
                        },
                    )
                }
            }
        }
    }
}

/** A To, Cc or Bcc line: its chips, each with its encryption mark, and a field with contact suggestions. */
@Composable
internal fun RecipientRow(
    session: ComposeSession,
    field: RecipientField,
    label: String,
    typed: MutableMap<RecipientField, String>,
    contacts: List<Contact>,
    keys: Map<String, String?>,
    mark: EncryptionMark?,
    focusRequester: FocusRequester,
    enabled: Boolean = true,
    trailing: @Composable () -> Unit = {},
) {
    val people = session.recipients(field)
    var focused by remember { mutableStateOf(false) }
    val text = typed[field].orEmpty()
    // An empty field after chips holds ADDRESS_SENTINEL, so a soft keyboard's backspace there has
    // something to delete, which takes off the last recipient (as on the web).
    val shown = if (text.isEmpty() && people.isNotEmpty() && enabled) ADDRESS_SENTINEL else text
    var fieldValue by remember { mutableStateOf(TextFieldValue(shown, TextRange(shown.length))) }
    val value = if (fieldValue.text == shown) fieldValue else TextFieldValue(shown, TextRange(shown.length))
    val chosen by remember(session) { derivedStateOf { (session.to + session.cc + session.bcc).map { addressKey(it.email) }.toSet() } }
    val suggestions = remember(text, contacts, chosen) { if (text.isBlank()) emptyList() else suggestContacts(contacts, text, chosen) }

    fun add(person: Person) {
        if (people.none { addressKey(it.email) == addressKey(person.email) }) people += person
        typed[field] = ""
    }

    FieldRow(label, trailing, onTap = { focusRequester.requestFocus() }) {
        FlowRow(
            horizontalArrangement = Arrangement.spacedBy(6.dp),
            verticalArrangement = Arrangement.spacedBy(6.dp),
            itemVerticalAlignment = Alignment.CenterVertically,
        ) {
            for (person in people) {
                RecipientChip(person, mark = chipMark(mark, keys[addressKey(person.email)], addressKey(person.email) in keys), onRemove = if (enabled) ({ people.remove(person) }) else null)
            }
            BasicTextField(
                value = value,
                onValueChange = { next ->
                    when (val edit = addressEdit(shown, next)) {
                        AddressEdit.RemoveLast -> {
                            people.removeAt(people.lastIndex)
                            fieldValue = TextFieldValue()
                        }
                        is AddressEdit.Finish -> {
                            val person = typedPerson(edit.text)
                            if (person != null) add(person) else typed[field] = edit.text.trimStart()
                            fieldValue = TextFieldValue()
                        }
                        is AddressEdit.Type -> {
                            typed[field] = edit.value.text
                            fieldValue = edit.value
                        }
                    }
                },
                readOnly = !enabled,
                singleLine = true,
                textStyle = MaterialTheme.typography.bodyMedium.copy(color = paper.text),
                cursorBrush = SolidColor(paper.accent),
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Email, imeAction = ImeAction.Next),
                keyboardActions = KeyboardActions(onNext = {
                    val best = suggestions.firstOrNull() ?: typedPerson(text)
                    if (best != null) add(best)
                }),
                // Fills what the line has left beside the chips, onto a new line only below this.
                modifier = Modifier
                    .weight(1f)
                    .widthIn(min = 48.dp)
                    .padding(vertical = 8.dp)
                    .focusRequester(focusRequester)
                    .onFocusChanged { state ->
                        if (focused && !state.isFocused) typedPerson(text)?.let(::add)
                        focused = state.isFocused
                        if (state.isFocused) session.cursorField = ComposeField.valueOf(field.name)
                    }
                    .semantics { contentDescription = label },
            )
        }
    }
    if (focused && suggestions.isNotEmpty()) {
        Column(modifier = Modifier.fillMaxWidth().background(paper.page)) {
            for (person in suggestions) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                    modifier = Modifier
                        .fillMaxWidth()
                        .clickable { add(person) }
                        .padding(horizontal = 16.dp, vertical = 10.dp),
                ) {
                    Avatar(person, size = 32.dp)
                    Column(modifier = Modifier.weight(1f)) {
                        if (person.name.isNotEmpty()) {
                            Text(person.name, color = paper.text, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        }
                        Text(person.email, style = MaterialTheme.typography.bodySmall, color = paper.textSecondary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                }
            }
            HorizontalDivider(color = paper.separator)
        }
    }
}

/** A recipient in a To, Cc or Bcc field, with its encryption [mark]. */
@Composable
internal fun RecipientChip(person: Person, mark: ChipMark?, onRemove: (() -> Unit)?) {
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
        modifier = Modifier
            .height(32.dp)
            .border(1.dp, paper.border, RoundedCornerShape(16.dp))
            .padding(start = 4.dp, end = 2.dp),
    ) {
        Avatar(person, size = 24.dp, single = true)
        Text(
            person.name.ifEmpty { person.email },
            style = MaterialTheme.typography.bodyMedium,
            fontWeight = FontWeight.Medium,
            color = paper.text,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.widthIn(max = 200.dp),
        )
        when (mark) {
            ChipMark.LOCK -> Icon(Icons.Outlined.Lock, contentDescription = "Gets it encrypted", tint = paper.lock, modifier = Modifier.size(14.dp))
            ChipMark.WARNING ->
                Icon(Icons.Outlined.WarningAmber, contentDescription = "Has a key, but gets it unencrypted", tint = paper.snooze, modifier = Modifier.size(14.dp))
            ChipMark.NO_KEY ->
                Icon(Icons.Outlined.Block, contentDescription = "No key, so this message isn't encrypted", tint = paper.textSecondary, modifier = Modifier.size(14.dp))
            null -> Unit
        }
        if (onRemove != null) {
            Box(
                contentAlignment = Alignment.Center,
                modifier = Modifier
                    .tapArea(28.dp)
                    .clickable(
                        interactionSource = null,
                        indication = ripple(bounded = false, radius = 14.dp),
                        onClickLabel = "Remove ${person.email}",
                        onClick = onRemove,
                    ),
            ) {
                Icon(Icons.Outlined.Close, contentDescription = "Remove ${person.email}", tint = paper.textSecondary, modifier = Modifier.size(14.dp))
            }
        } else {
            Spacer(Modifier.width(8.dp))
        }
    }
}

@Composable
internal fun FormatButton(icon: ImageVector, label: String, onClick: () -> Unit) {
    IconButton(onClick = onClick) {
        Icon(icon, contentDescription = label, tint = paper.textSecondary, modifier = Modifier.size(20.dp))
    }
}

@Composable
private fun FileCard(file: DraftFile, read: () -> ByteArray, removable: Boolean, onRemove: () -> Unit) {
    val context = LocalContext.current
    // Draft files are sealed on disk, so the image loader gets the opened bytes.
    val thumbnail by produceState<ImageRequest?>(null, file.id, file.mimeType) {
        if (file.mimeType.startsWith("image/")) {
            val bytes = withContext(Dispatchers.IO) { runCatching(read).getOrNull() }
            if (bytes != null) {
                value = ImageRequest.Builder(context).data(bytes).size(THUMBNAIL_PX).memoryCacheKey("draft-file:${file.id}").build()
            }
        }
    }
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        modifier = Modifier
            .fillMaxWidth()
            .height(56.dp)
            .border(1.dp, paper.border, RoundedCornerShape(10.dp))
            .padding(start = 12.dp, end = 4.dp),
    ) {
        val image = thumbnail
        if (image != null) {
            AsyncImage(
                model = image,
                contentDescription = null,
                contentScale = ContentScale.Crop,
                modifier = Modifier.size(32.dp).clip(RoundedCornerShape(8.dp)),
            )
        } else {
            Box(contentAlignment = Alignment.Center, modifier = Modifier.size(32.dp).background(paper.muted, RoundedCornerShape(8.dp))) {
                Icon(Icons.Outlined.Description, contentDescription = null, tint = paper.textSecondary, modifier = Modifier.size(18.dp))
            }
        }
        Column(modifier = Modifier.weight(1f)) {
            Text(file.filename, style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.Medium, color = paper.text, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text("${formatSize(file.size)} · ${file.mimeType.substringAfter('/').uppercase()}", style = MaterialTheme.typography.bodySmall, color = paper.textSecondary, maxLines = 1)
        }
        IconButton(onClick = onRemove, enabled = removable) {
            Icon(
                Icons.Outlined.Close,
                contentDescription = "Remove ${file.filename}",
                tint = if (removable) paper.textSecondary else paper.faint,
                modifier = Modifier.size(18.dp),
            )
        }
    }
}
