import InboxCore
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// which recipient field is being typed in.
enum RecipientKind: Hashable {
  case to
  case cc
  case bcc
}

/// the composer for a new message, a reply or a forward, shown in a sheet as Android's.
///
/// Its navigation bar holds Close, Minimize, Schedule send and Send (on a reply, Send & done by the
/// setting, with a menu on hold: the other way to send, the schedule times, and whether scheduling
/// marks the thread done); then From, To (Cc and Bcc on a tap) with contact suggestions, subject,
/// body, the quoted message folded to "…", the files, and the format row (Bold, Italic, Link, Add
/// photos, Attach file, Discard draft) above the keyboard.
///
/// What's typed is kept on the device 1.5 s after typing stops, and closing always keeps it as a
/// draft. Minimize, or swiping the sheet down, parks it in a strip that opens it again (the sheet's
/// owner parks it, `Sending.parkOpen`, and this keeps its typing and choices as it goes). While its
/// send is going out or being retried it is read-only, with Cancel send.
struct ComposeScreen: View {
  /// the session's mail.
  var model: MailModel
  /// what it opened with.
  var request: ComposeRequest
  /// shows the Outbox, from a failure's View.
  var onViewOutbox: () -> Void = {}
  /// opens Settings › Encryption, from Set up encryption; the draft is parked first.
  var onOpenEncryption: () -> Void = {}
  @State private var draft: Draft
  @State private var showCopies: Bool
  @State private var scheduling = false
  @State private var scheduleStep = TimeSheetStep.menu
  // send's menu's "Mark the thread done", once changed here; nil for the setting's.
  @State private var scheduleDoneChoice: Bool?
  // varies the schedule times Send's menu offers, fixed for the composer so they hold still.
  @State private var menuSeed = Int64.random(in: 0...Int64(UInt32.max))
  @State private var typing: [RecipientKind: String] = [:]
  @State private var attaching = false
  @State private var pickingPhotos = false
  @State private var pickedPhotos: [PhotosPickerItem] = []
  // whether the photos being picked go in the message (else they're attached).
  @State private var photosInline = true
  @State private var quoteOpen = false
  @State private var bodyEditor = RichBodyController()
  // encryption: the user's choice to send this one in the clear, the send waiting for an unlock,
  // and whether an unlock prompt closed without unlocking.
  @State private var unencrypted = false
  @State private var unlocking = false
  @State private var unlockedNow = false
  @State private var waitingSend: (() -> Void)?
  @State private var unlockLabel = "Unlock"
  @State private var notSent = false
  @State private var checking = false
  // set once anything changed, and kept: typing it back as it was is still an edit.
  @State private var editedOnce: Bool
  @FocusState private var focus: Field?
  // the body is a UIKit field, which SwiftUI focus state can't hold, so it keeps its own.
  @State private var bodyFocused = false
  @Environment(\.paper) private var paper

  /// a composer for `request` in the session of `model`; `onViewOutbox` shows the Outbox and
  /// `onOpenEncryption` Settings › Encryption.
  init(
    model: MailModel, request: ComposeRequest, onViewOutbox: @escaping () -> Void = {},
    onOpenEncryption: @escaping () -> Void = {}
  ) {
    self.model = model
    self.request = request
    self.onViewOutbox = onViewOutbox
    self.onOpenEncryption = onOpenEncryption
    _draft = State(initialValue: request.draft)
    _showCopies = State(
      initialValue: request.showCopies ?? (!request.draft.cc.isEmpty || !request.draft.bcc.isEmpty))
    _typing = State(initialValue: request.typed)
    _unencrypted = State(initialValue: request.unencrypted)
    _quoteOpen = State(initialValue: request.quoteOpen)
    _editedOnce = State(initialValue: request.edited)
    _scheduleDoneChoice = State(initialValue: request.scheduleDone)
  }

  private static let autosaveDelay: Duration = .milliseconds(1_500)
  private static let separators: Set<Character> = [",", ";", " ", "\n"]
  // held by an empty address field after its chips (a zero-width space), for backspace to delete.
  private static let sentinel = "\u{200B}"

  private var sending: Sending { model.sending }

  // whether anything was changed since it first opened, as Android's `ComposeSession.edited`.
  private var edited: Bool { editedOnce || differs(draft) }

  // whether `now` differs from the message as this composer opened; files fetched into it
  // aren't edits.
  private func differs(_ now: Draft) -> Bool {
    let fetched = sending.fetchedIds(draft.localId)
    var now = now
    var start = request.draft
    now.attachments.removeAll { fetched.contains($0.id) }
    start.attachments.removeAll { fetched.contains($0.id) }
    return now.typedDiffers(from: start)
  }

  // the composer as it now stands, to park or bring back after a discard.
  private var current: ComposeRequest {
    var now = request
    now.draft = draft
    now.edited = edited
    now.typed = typing
    now.unencrypted = unencrypted
    now.showCopies = showCopies
    now.quoteOpen = quoteOpen
    now.scheduleDone = scheduleDoneChoice
    return now
  }

  // what Send and its menu do: on a reply or a forward in a thread, Send & done by the setting.
  private var choices: SendChoices {
    SendDone.choices(
      inThread: draft.threadId != nil, sendMarksDone: model.account.settings.sendMarksDone)
  }

  // the menu's other way to send; none for a scheduled send opened again, whose Send reschedules.
  private var otherChoice: SendChoice? {
    request.scheduledAt == nil ? choices.other : nil
  }

  // whether a scheduled send marks the thread done; nil when it can't (a new message). Once
  // changed here it is that; else the setting's, but off for a message opened from the Outbox,
  // whose thread wasn't being answered just now.
  private var scheduleDone: Bool? {
    choices.scheduleDone.map { setting in scheduleDoneChoice ?? (setting && draft.outboxId == nil) }
  }

  private var scheduleDoneBinding: Binding<Bool>? {
    if let scheduleDone {
      return Binding(get: { scheduleDone }, set: { scheduleDoneChoice = $0 })
    } else {
      return nil
    }
  }

  // the send under way that holds the draft read-only, when there is one.
  private var lockedBy: OutboxDoc? { sending.inFlightDoc(draft.outboxId) }

  private var locked: Bool { lockedBy != nil }

  private var from: Person { draft.from ?? model.defaultSender }

  // the draft as its changes are told apart: each file by its id, not its bytes, so a keystroke
  // doesn't compare every file; a file's bytes never change under its id.
  private var draftKey: Draft {
    var key = draft
    for index in key.attachments.indices { key.attachments[index].data = Data() }
    return key
  }

  private var fetchingFiles: Bool { (sending.fetching[draft.localId] ?? 0) > 0 }

  private enum Field: Hashable {
    case recipients(RecipientKind)
    case subject
  }

  private func focusBody() {
    focus = nil
    bodyFocused = true
  }

  // the bar's title: what kind of message it is.
  private var title: String {
    switch DraftReading.mode(subject: draft.subject, inReplyTo: draft.inReplyTo) {
    case .new: "New message"
    case .reply: "Reply"
    case .forward: "Forward"
    }
  }

  var body: some View {
    NavigationStack {
      form
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
    }
    .presentationDetents([.large])
    .presentationDragIndicator(.visible)
    // a swipe down parks it, which the sheet's owner does; this keeps what isn't in the draft.
    .onDisappear {
      if sending.parked, sending.composer?.draft.localId == draft.localId { sending.park(current) }
    }
  }

  private var form: some View {
    VStack(spacing: 0) {
      ScrollView {
        VStack(alignment: .leading, spacing: 0) {
          if let lockedBy {
            SendLockedNote(doc: lockedBy) { sending.cancelScheduled(lockedBy) }
          } else if request.scheduledAt != nil {
            Text("Scheduled. Send again to change the time; closing keeps it as scheduled.")
              .font(.footnote).foregroundStyle(paper.textSecondary)
              .padding(.horizontal, 16).padding(.vertical, 4)
          }
          fromRow
          recipientRow("To", .to)
          if showCopies {
            recipientRow("Cc", .cc)
            recipientRow("Bcc", .bcc)
          }
          if !locked { encryptionLine }
          fieldRow("Subject", focusing: .subject) {
            TextField("", text: $draft.subject)
              .font(.subheadline.weight(.medium))
              .disabled(locked)
              .focused($focus, equals: .subject)
              .submitLabel(.next)
              .onSubmit { focusBody() }
              .accessibilityLabel("Subject")
          }
          RichBodyEditor(
            markdown: $draft.body,
            focused: Binding(
              get: { bodyFocused },
              set: { has in
                bodyFocused = has
                if has { focus = nil }
              }),
            editable: !locked, formatBar: false, controller: bodyEditor,
            inlineImages: inlineImages, onNotice: { sending.showNotice($0) }
          )
          .padding(.horizontal, 16)
          .padding(.vertical, 12)
          if let signature = draft.signature, !signature.isEmpty {
            Text("\(ComposeMarkdown.signatureSeparator)\n\(signature)")
              .font(.subheadline).foregroundStyle(paper.textSecondary)
              .frame(maxWidth: .infinity, alignment: .leading)
              .padding(.horizontal, 16)
              .padding(.vertical, 4)
          }
          if let quote = draft.quote { quoteFold(quote) }
          fileList
        }
      }
      .scrollDismissesKeyboard(.interactively)
      if !locked { formatRow }
    }
    .overlay(alignment: .bottom) { noticeBar }
    .background { sendKeys }
    .background(paper.card)
    .fileImporter(
      isPresented: $attaching, allowedContentTypes: [.item], allowsMultipleSelection: true
    ) { result in
      if case .success(let urls) = result { attach(urls) }
    }
    // in pick order; photos for the message come as JPEG where they can, which every mail app
    // shows, and attached ones as they are.
    .photosPicker(
      isPresented: $pickingPhotos, selection: $pickedPhotos, selectionBehavior: .ordered,
      matching: .images, preferredItemEncoding: photosInline ? .compatible : .current
    )
    .onChange(of: pickedPhotos) { _, items in
      guard !items.isEmpty else { return }
      pickedPhotos = []
      let inline = photosInline
      Task { await addPhotos(items, inline: inline) }
    }
    .sheet(isPresented: $scheduling, onDismiss: { scheduleStep = .menu }) {
      ScheduleSheet(model: model, openStep: scheduleStep, markDone: scheduleDoneBinding) { choice in
        schedule(choice)
        return true
      }
    }
    .sheet(
      isPresented: $unlocking,
      onDismiss: {
        if unlockedNow {
          notSent = false
          waitingSend?()
        } else if waitingSend != nil {
          notSent = true
        }
        waitingSend = nil
        unlockedNow = false
      }
    ) {
      UnlockSheet(
        model: model,
        intro:
          "Everyone on this message has a key. Unlock encrypted mail on this iPhone to send it "
          + "encrypted.",
        phraseLabel: unlockLabel
      ) {
        unlockedNow = true
      }
    }
    // looked up for mail from @hafa.cc, with or without the account's key, so the composer can
    // say when encrypting would have been possible.
    .onChange(
      of: KeysWanted(
        from: from.email, recipients: recipientKeys,
        available: model.encryption.available == true),
      initial: true
    ) { _, lookup in
      if lookup.available, (try? Pgp.splitAddress(lookup.from).domain) == Pgp.encryptingDomain {
        model.encryption.directory.request(lookup.recipients)
      }
    }
    .onChange(of: model.signature, initial: true) { _, signature in
      if draft.draftId == nil && draft.signature == nil && draft.inReplyTo == nil {
        draft.signature = signature
      }
    }
    .onChange(of: draftKey) {
      let changed = draft
      if !editedOnce && differs(changed) { editedOnce = true }
      sending.liveDraft = changed
      sending.liveEdited = edited
    }
    // a reply's quoted images and a forward's files, as they come in.
    .onChange(of: sending.fetchedFiles[draft.localId] ?? [], initial: true) { _, files in
      if !files.isEmpty { draft.attachments += sending.takeFetched(draft.localId) }
    }
    // leaving an address field makes what's typed there a recipient when it is an address.
    .onChange(of: focus) { old, new in
      if new != nil { bodyFocused = false }
      if case .recipients(let kind) = old, let person = typedPerson(typing[kind] ?? "") {
        add(person, to: kind)
      }
    }
    // kept on the device a moment after typing stops; Gmail gets it at the next flush.
    .task(id: draftKey) {
      guard edited, (try? await Task.sleep(for: Self.autosaveDelay)) != nil else { return }
      sending.autosave(draft, edited: edited)
    }
    .onAppear {
      if request.schedule {
        scheduling = true
      } else if !locked {
        // a new message starts in To; a reply, a forward or a draft with recipients in the body.
        let mode = DraftReading.mode(subject: draft.subject, inReplyTo: draft.inReplyTo)
        if mode == .new && draft.to.isEmpty {
          focus = .recipients(.to)
        } else {
          focusBody()
        }
      }
    }
    .tint(paper.accent)
  }

  // close and Minimize on the left; Schedule send and Send on the right.
  @ToolbarContentBuilder
  private var toolbar: some ToolbarContent {
    let enabled = !locked && !checking
    ToolbarItemGroup(placement: .cancellationAction) {
      Button(role: .close) { requestClose() }
      Button("Minimize", systemImage: "chevron.down", action: park)
    }
    ToolbarItem(placement: .primaryAction) {
      Button("Schedule send", systemImage: "clock") { openSchedule(at: .menu) }
        .disabled(!enabled)
    }
    ToolbarSpacer(.fixed, placement: .primaryAction)
    ToolbarItem(placement: .confirmationAction) {
      sendButton
        .buttonStyle(.borderedProminent)
        .tint(paper.accent)
        .disabled(!enabled)
    }
  }

  // send; on a reply or a forward in a thread, a menu on hold too: the other way to send, the
  // schedule times, and whether scheduling marks the thread done.
  @ViewBuilder private var sendButton: some View {
    let primary = choices.primary
    let mark = self.mark
    let why = plainText
    let spoken =
      switch mark {
      case .lock: "\(primary.label), encrypted"
      case .warning:
        why.map { "\(primary.label), \($0.prefix(1).lowercased())\($0.dropFirst())" }
          ?? "\(primary.label), not encrypted"
      case nil: primary.label
      }
    if let scheduleDoneBinding {
      Menu {
        if let other = otherChoice {
          Button(other.label, systemImage: other.done ? "checkmark" : "paperplane") {
            send(other)
          }
        }
        Section("Send at") {
          ForEach(model.sendChoices(seed: menuSeed, now: Date())) { choice in
            Button {
              if choice.date > Date() {
                if ready() { whenReady("Unlock and schedule") { schedule(choice) } }
              }
            } label: {
              // a menu takes its subtitle from a Text beside the Label; one inside is dropped.
              Label(choice.label, systemImage: choice.symbol)
              Text(TimeFormat.formatWakeTime(choice.date.epochMs, now: Date().epochMs))
            }
          }
          Button(SendSuggest.pickDateTimeLabel, systemImage: TimeChoices.pickSymbol) {
            openSchedule(at: .date)
          }
        }
        Toggle(SendDone.scheduleDoneLabel, systemImage: "checkmark", isOn: scheduleDoneBinding)
          .menuActionDismissBehavior(.disabled)
      } label: {
        sendLabel(primary, mark: mark)
      } primaryAction: {
        send(primary)
      }
      .menuStyle(.button)
      .accessibilityLabel(spoken)
      .help(why ?? "")
    } else {
      Button {
        send(primary)
      } label: {
        sendLabel(primary, mark: mark)
      }
      .accessibilityLabel(spoken)
      .help(why ?? "")
    }
  }

  // the bar draws a Label by its icon alone, so Send is its icon and Send & done has its words
  // too; then the lock or warning when there is one.
  @ViewBuilder private func sendLabel(_ primary: SendChoice, mark: EncryptionMark?) -> some View {
    if primary.done || mark != nil {
      HStack(spacing: 6) {
        Image(systemName: "paperplane")
        if primary.done { Text(primary.label) }
        if let mark { Image(systemName: mark.symbol) }
      }
    } else {
      Label(primary.label, systemImage: "paperplane")
    }
  }

  // ⌘↵ sends Send's way and ⇧⌘↵ the menu's other way, from a hardware keyboard.
  @ViewBuilder private var sendKeys: some View {
    let enabled = !locked && !checking
    Group {
      Button(choices.primary.label) { send(choices.primary) }
        .keyboardShortcut(.return, modifiers: .command)
      if let other = otherChoice {
        Button(other.label) { send(other) }
          .keyboardShortcut(.return, modifiers: [.command, .shift])
      }
    }
    .disabled(!enabled)
    .opacity(0)
    .frame(width: 0, height: 0)
    .accessibilityHidden(true)
  }

  // bold, Italic, Link, Add photos (into the message or attached), Attach file, and Discard draft
  // at the far end.
  private var formatRow: some View {
    HStack(spacing: 0) {
      formatButton("bold", "Bold") { bodyEditor.toggleBold() }
      formatButton("italic", "Italic") { bodyEditor.toggleItalic() }
      formatButton("link", "Link") { bodyEditor.requestLink() }
      Menu {
        Button("Insert in message", systemImage: "photo") { pickPhotos(inline: true) }
        Button("Attach", systemImage: "paperclip") { pickPhotos(inline: false) }
      } label: {
        formatIcon("photo")
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Add photos")
      formatButton("paperclip", "Attach file") { attaching = true }
      Spacer(minLength: 0)
      formatButton("trash", "Discard draft") { sending.discard(current) }
    }
    .padding(.horizontal, 8)
    .frame(height: 48)
    .background(paper.card)
    .overlay(alignment: .top) { Divider().overlay(paper.separator) }
  }

  private func formatButton(_ symbol: String, _ label: String, _ action: @escaping () -> Void)
    -> some View
  {
    Button(action: action) { formatIcon(symbol) }
      .buttonStyle(.plain)
      .accessibilityLabel(label)
  }

  private func formatIcon(_ symbol: String) -> some View {
    Image(systemName: symbol).font(.system(size: 17)).foregroundStyle(paper.textSecondary)
      .frame(width: 44, height: 44).contentShape(Rectangle())
  }

  private func pickPhotos(inline: Bool) {
    photosInline = inline
    pickingPhotos = true
  }

  // the inline images' data by Content-ID, for the body to show them.
  private var inlineImages: [String: Data] {
    var images: [String: Data] = [:]
    for file in draft.attachments {
      if let contentId = file.contentId, images[contentId] == nil { images[contentId] = file.data }
    }
    return images
  }

  // a labeled line of the composer; with `focusing`, a tap anywhere on it outside its controls
  // (its label too) puts the cursor in that field, as Android's.
  private func fieldRow(
    _ label: String, focusing field: Field? = nil, @ViewBuilder content: () -> some View
  ) -> some View {
    HStack(alignment: .center, spacing: 8) {
      Text(label).font(.subheadline).foregroundStyle(paper.textSecondary)
        .frame(width: 56, alignment: .leading)
        .allowsHitTesting(field == nil)
      content().frame(maxWidth: .infinity, alignment: .leading)
    }
    .padding(.leading, 16)
    .padding(.trailing, 12)
    .padding(.vertical, 6)
    .frame(minHeight: 56)
    .background {
      if let field {
        Color.clear.contentShape(Rectangle())
          .onTapGesture { if !locked { focus = field } }
          .accessibilityHidden(true)
      }
    }
    .overlay(alignment: .bottom) { Divider().overlay(paper.separator) }
  }

  // the address it goes from; with more than one, a menu of them: the @hafa.cc address once
  // active, then Gmail's verified send-as addresses, with their names.
  private var fromRow: some View {
    let senders = sending.senders
    let choosable = !locked && senders.count > 1
    let shown = HStack(spacing: 4) {
      Text(from.email).font(.subheadline.weight(.medium)).foregroundStyle(paper.text)
        .lineLimit(1)
      if choosable {
        Image(systemName: "chevron.down").font(.system(size: 12, weight: .semibold))
          .foregroundStyle(paper.textSecondary)
      }
    }
    .padding(.vertical, 10)
    .contentShape(Rectangle())
    return fieldRow("From") {
      HStack(spacing: 8) {
        if choosable {
          Menu {
            ForEach(senders) { sender in
              Button {
                draft.from = sender
              } label: {
                if PlainAddress.addressKey(sender.email) == PlainAddress.addressKey(from.email) {
                  Label(sender.email, systemImage: "checkmark")
                } else {
                  Text(sender.email)
                }
                if !sender.name.isEmpty { Text(sender.name) }
              }
            }
          } label: {
            shown
          }
          .accessibilityLabel("From: \(from.email)")
          .accessibilityHint("Change sender")
        } else {
          shown.accessibilityLabel("From: \(from.email)")
        }
        if !locked && sendEncryption == .noOwnKey {
          Spacer(minLength: 8)
          Button("Set up encryption") {
            park()
            onOpenEncryption()
          }
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(paper.accent)
          .buttonStyle(.borderless)
          .frame(minHeight: 44)
        }
      }
    }
  }

  // a reply's quote, folded to a quiet "…" that opens it read-only, with a way to leave it out.
  private func quoteFold(_ quote: QuotedMessage) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      QuoteToggle(open: quoteOpen) { quoteOpen.toggle() }
      if quoteOpen {
        Text(ComposeQuote.quoteText(quote)).font(.subheadline).foregroundStyle(paper.textSecondary)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.top, 8)
        if !locked {
          Button("Remove quoted text") { draft.quote = nil }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(paper.textSecondary)
            .buttonStyle(.borderless)
            .frame(minHeight: 44)
        }
      }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 4)
  }

  // the attachments, and a note while they are still being fetched; inline images show in the
  // body itself.
  @ViewBuilder private var fileList: some View {
    let shown = draft.attachments.filter { $0.contentId == nil }
    if !shown.isEmpty || fetchingFiles {
      VStack(alignment: .leading, spacing: 8) {
        ForEach(shown) { file in
          AttachmentCard(file: file, removable: !locked) {
            draft.attachments.removeAll { $0.id == file.id }
          }
        }
        if fetchingFiles {
          HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text("Getting attachments…").font(.footnote).foregroundStyle(paper.textSecondary)
          }
        }
      }
      .padding(16)
    }
  }

  private func park() {
    focus = nil
    bodyFocused = false
    sending.park(current)
  }

  // sends with undo; `done` marks a reply's thread done too.
  private func sendNow(done: Bool) {
    sending.send(
      request, draft: draft, edited: edited, unencrypted: unencrypted,
      sendAt: Date().epochMs + SendSuggest.undoSendDelayMs, chosenAt: nil, undoable: true,
      done: done)
  }

  private func schedule(_ choice: TimeChoice) {
    model.schedule(
      request, draft: draft, edited: edited, unencrypted: unencrypted, at: choice,
      done: scheduleDone == true)
  }

  private func send(_ choice: SendChoice) {
    if ready() { whenReady("Unlock and send") { sendNow(done: choice.done) } }
  }

  private func openSchedule(at step: TimeSheetStep) {
    if ready() {
      whenReady("Unlock and schedule") {
        scheduleStep = step
        scheduling = true
      }
    }
  }

  // closes the composer, then runs `then`; an edited scheduled send asks to unlock first, and
  // nothing happens if that's called off.
  private func requestClose(then: @escaping () -> Void = {}) {
    let close = {
      sending.close(draft, edited: edited)
      then()
    }
    if !locked && sending.editsSchedule(draft, edited: edited) {
      whenReady("Unlock and save", close)
    } else {
      close()
    }
  }

  // whether the message can go as it is; else says why, as Android's composer.
  private func ready() -> Bool {
    let problem: String? =
      if locked {
        "This message is on its way. Cancel the send to change it."
      } else if !commitTyped() {
        "Check the addresses: one isn't valid."
      } else if (draft.to + draft.cc + draft.bcc).isEmpty {
        "Add someone to send it to."
      } else if fetchingFiles {
        "Wait for the attachments to finish loading."
      } else if tooBig {
        "Attachments are over Gmail's 35 MB limit."
      } else {
        ComposeAddress.addressProblem(
          ([from] + draft.to + draft.cc + draft.bcc).map(\.mailbox))
      }
    if let problem { sending.showNotice(problem) }
    return problem == nil
  }

  // what the bar says while the composer is open, which covers the app's own bar.
  @ViewBuilder private var noticeBar: some View {
    if let notice = sending.notice {
      switch notice {
      case .info, .failed:
        SendBar(notice: notice, sending: sending) {
          requestClose(then: onViewOutbox)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 64)
      default:
        EmptyView()
      }
    }
  }

  private var tooBig: Bool { draft.attachmentBytes > ComposeMime.maxMessageBytes }

  private var recipientKeys: [String] {
    (draft.to + draft.cc + draft.bcc).map { PlainAddress.addressKey($0.email) }
  }

  private var sendEncryption: SendEncryption {
    model.encryption.sendEncryption(from: from.email, recipients: recipientKeys)
  }

  // the lock when Send sends it encrypted (a locked device asks first, unless the user chose
  // otherwise), the warning when it goes as is though someone has a key.
  private var mark: EncryptionMark? { sendEncryption.mark(unencrypted: unencrypted) }

  // a recipient with a key carries the message's mark: encrypted, or could have been; under a
  // warning, one found to have none shows why it isn't.
  private func mark(of person: Person) -> RecipientMark? {
    let address = PlainAddress.addressKey(person.email)
    let key = model.encryption.directory.known[address] ?? nil
    switch (mark, sendEncryption) {
    case (let mark?, _) where !(key ?? "").isEmpty: return mark == .lock ? .lock : .warning
    case (.warning, .missing(let missing, _)) where missing.contains(address): return .noKey
    default: return nil
    }
  }

  // why it goes as is though someone has a key, for Send's label.
  private var plainText: String? {
    switch sendEncryption.plainReason(unencrypted: unencrypted) {
    case .missingKeys:
      if case .missing(let missing, _) = sendEncryption {
        missingText(people(of: missing))
      } else {
        PlainReason.missingKeys.composerText
      }
    case let reason?: reason.composerText
    case nil: nil
    }
  }

  // encrypted mail never goes quietly in the clear: once every lookup is in, a locked device asks
  // to unlock first.
  private func whenReady(_ label: String, _ action: @escaping () -> Void) {
    guard !checking else { return }
    checking = true
    let sender = from.email
    let recipients = recipientKeys
    Task {
      defer { checking = false }
      if !unencrypted, await model.encryption.needsUnlock(from: sender, recipients: recipients) {
        waitingSend = action
        unlockLabel = label
        unlocking = true
      } else {
        action()
      }
    }
  }

  // who has no key, by first name for one or two.
  private func missingText(_ missing: [Person]) -> String {
    switch missing.count {
    case 1: "Not encrypted — \(firstName(missing[0])) has no key"
    case 2: "Not encrypted — \(firstName(missing[0])) and \(firstName(missing[1])) have no key"
    default: "Not encrypted — \(missing.count) people have no key"
    }
  }

  // the recipients (as typed) of lower-cased addresses, in order.
  private func people(of addresses: [String]) -> [Person] {
    let everyone = draft.to + draft.cc + draft.bcc
    return addresses.compactMap { address in
      everyone.first { PlainAddress.addressKey($0.email) == address }
    }
  }

  private func firstName(_ person: Person) -> String {
    person.name.split(separator: " ").first.map(String.init) ?? person.email
  }

  // under the recipients on a locked device: what sending does about encryption, with Unlock and
  // Send without encryption, or Encrypt instead once chosen.
  @ViewBuilder private var encryptionLine: some View {
    let state = sendEncryption
    let lockedChoice: Bool? = state == .locked ? unencrypted : nil
    let text: String? =
      switch state {
      case .locked:
        unencrypted
          ? PlainReason.chosen.composerText : "Encrypted once you unlock this iPhone; Send asks"
      default: nil
      }
    if let text {
      VStack(alignment: .leading, spacing: 4) {
        Label {
          Text(text).fixedSize(horizontal: false, vertical: true)
        } icon: {
          if lockedChoice == false {
            Image(systemName: "lock").foregroundStyle(paper.lock)
          } else {
            Image(systemName: "exclamationmark.triangle").foregroundStyle(paper.snooze)
          }
        }
        .font(.footnote)
        .foregroundStyle(paper.textSecondary)
        HStack(spacing: 16) {
          switch lockedChoice {
          case .some(false):
            Button("Unlock") {
              waitingSend = nil
              unlockLabel = "Unlock"
              unlocking = true
            }
            Button("Send without encryption") {
              if ready() {
                unencrypted = true
                notSent = false
                sendNow(done: choices.primary.done)
              }
            }
          case .some(true):
            Button("Encrypt instead") { unencrypted = false }
          default:
            EmptyView()
          }
        }
        .font(.footnote.weight(.semibold))
        .foregroundStyle(paper.accent)
        .buttonStyle(.borderless)
        if notSent && lockedChoice == false {
          Text("Not sent. Unlock encrypted mail, or choose Send without encryption.")
            .font(.footnote).foregroundStyle(paper.snooze)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 16)
      .padding(.vertical, 8)
      .overlay(alignment: .bottom) { Divider().overlay(paper.separator) }
    }
  }

  // adds picked files; one that can't be read or would take the message over Gmail's limit is
  // left out with a notice, as Android's `addFile`.
  // The files are read off the main thread, then added in the order picked.
  private func attach(_ urls: [URL]) {
    Task {
      let read = await Task.detached { urls.map(Self.readFile) }.value
      for (url, file) in zip(urls, read) {
        if let file {
          add(file)
        } else {
          sending.showNotice("Couldn't add \(url.lastPathComponent)")
        }
      }
    }
  }

  // a picked file as a draft's file, or nil when it can't be read.
  private nonisolated static func readFile(_ url: URL) -> DraftAttachment? {
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    guard let data = try? Data(contentsOf: url) else { return nil }
    let mimeType =
      UTType(filenameExtension: url.pathExtension)?.preferredMIMEType
      ?? "application/octet-stream"
    return DraftAttachment(filename: url.lastPathComponent, mimeType: mimeType, data: data)
  }

  @discardableResult
  private func add(_ file: DraftAttachment) -> Bool {
    let added = draft.attachmentBytes + ComposeMime.encodedSize(Int64(file.data.count))
    guard added <= ComposeMime.maxMessageBytes else {
      sending.showNotice("\(file.filename) is over Gmail's 35 MB limit.")
      return false
    }
    draft.attachments.append(file)
    return true
  }

  // adds picked photos one at a time, so they go in the order picked: with `inline`, each under
  // a fresh Content-ID and into the body at the caret, else as attachments. A photo that isn't
  // JPEG, PNG or GIF goes as JPEG, which every mail app shows.
  private func addPhotos(_ items: [PhotosPickerItem], inline: Bool) async {
    var added: [(alt: String, contentId: String)] = []
    for (index, item) in items.enumerated() {
      guard let file = await photoFile(item, number: items.count > 1 ? index + 1 : nil) else {
        sending.showNotice("Couldn't add the image")
        continue
      }
      let contentId =
        inline
        ? "f\(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(16).lowercased())@inbox"
        : nil
      let withId = DraftAttachment(
        filename: file.filename, mimeType: file.mimeType, data: file.data, contentId: contentId)
      if add(withId), let contentId {
        added.append((ComposeEdits.imageAlt(file.filename), contentId))
      }
    }
    bodyEditor.insertImages(added)
  }

  // a picked photo as a draft's file named `image` (numbered among several), or nil when it
  // can't be read.
  private func photoFile(_ item: PhotosPickerItem, number: Int?) async -> DraftAttachment? {
    guard var data = try? await item.loadTransferable(type: Data.self) else { return nil }
    var type = item.supportedContentTypes.first { $0.conforms(to: .image) } ?? .jpeg
    if !(type.conforms(to: .jpeg) || type.conforms(to: .png) || type.conforms(to: .gif)) {
      #if canImport(UIKit)
        guard let jpeg = UIImage(data: data)?.jpegData(compressionQuality: 0.9) else { return nil }
        data = jpeg
        type = .jpeg
      #endif
    }
    let name = number.map { "image-\($0)" } ?? "image"
    return DraftAttachment(
      filename: "\(name).\(type.preferredFilenameExtension ?? "jpg")",
      mimeType: type.preferredMIMEType ?? "image/jpeg", data: data)
  }

  private func people(_ kind: RecipientKind) -> [Person] {
    switch kind {
    case .to: draft.to
    case .cc: draft.cc
    case .bcc: draft.bcc
    }
  }

  private func setPeople(_ kind: RecipientKind, _ people: [Person]) {
    switch kind {
    case .to: draft.to = people
    case .cc: draft.cc = people
    case .bcc: draft.bcc = people
    }
  }

  private func add(_ person: Person, to kind: RecipientKind) {
    let key = PlainAddress.addressKey(person.email)
    if !people(kind).contains(where: { PlainAddress.addressKey($0.email) == key }) {
      setPeople(kind, people(kind) + [person])
    }
    typing[kind] = ""
  }

  // an address typed into a recipient field, if it is one.
  private func typedPerson(_ text: String) -> Person? {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
      .trimmingCharacters(in: CharacterSet(charactersIn: ",; \n"))
    if trimmed.isEmpty {
      return nil
    } else {
      let mailbox = Mime.parseAddress(trimmed)
      return ComposeAddress.isEmailAddress(mailbox.email) ? Person(mailbox) : nil
    }
  }

  // turns typed text into recipients; false when some of it isn't an address.
  @discardableResult
  private func commitTyped() -> Bool {
    var ok = true
    for (kind, text) in typing where !text.trimmingCharacters(in: .whitespaces).isEmpty {
      if let person = typedPerson(text) {
        add(person, to: kind)
      } else {
        ok = false
      }
    }
    return ok
  }

  private var chosenAddresses: [String] {
    (draft.to + draft.cc + draft.bcc).map(\.email)
  }

  private func recipientRow(_ label: String, _ kind: RecipientKind) -> some View {
    let typed = typing[kind] ?? ""
    let enabled = !locked
    // an empty field after chips holds the sentinel, so backspace there has something to
    // delete, which takes off the last recipient.
    let shown = typed.isEmpty && !people(kind).isEmpty && enabled ? Self.sentinel : typed
    let suggestions =
      focus == .recipients(kind) && !typed.trimmingCharacters(in: .whitespaces).isEmpty
      ? model.suggestedContacts(typed, excluding: chosenAddresses) : []
    let text = Binding(
      get: { shown },
      set: { value in
        let raw = value.replacingOccurrences(of: Self.sentinel, with: "")
        if shown == Self.sentinel && value.isEmpty {
          setPeople(kind, Array(people(kind).dropLast()))
          typing[kind] = ""
        } else if let last = raw.last, Self.separators.contains(last) {
          if let person = typedPerson(raw) {
            add(person, to: kind)
          } else {
            typing[kind] = String(raw.drop { $0.isWhitespace })
          }
        } else {
          typing[kind] = raw
        }
      })
    return VStack(spacing: 0) {
      fieldRow(label, focusing: .recipients(kind)) {
        HStack(spacing: 8) {
          FlowingChips {
            ForEach(people(kind)) { person in
              RecipientChip(person: person, mark: mark(of: person)) {
                setPeople(kind, people(kind).filter { $0.id != person.id })
              }
              .disabled(!enabled)
            }
            TextField("", text: text)
              .font(.subheadline)
              .keyboardType(.emailAddress)
              .textInputAutocapitalization(.never)
              .autocorrectionDisabled()
              .submitLabel(.next)
              .disabled(!enabled)
              .focused($focus, equals: .recipients(kind))
              .frame(minWidth: 48, minHeight: 36)
              .onSubmit {
                if let best = suggestions.first ?? typedPerson(typed) { add(best, to: kind) }
                focus = .recipients(kind)
              }
              .accessibilityLabel(label)
          }
          if kind == .to && !showCopies && enabled {
            Button("Cc Bcc") { showCopies = true }
              .font(.subheadline.weight(.medium))
              .foregroundStyle(paper.textSecondary)
              .buttonStyle(.borderless)
          }
        }
      }
      if !suggestions.isEmpty {
        VStack(spacing: 0) {
          ForEach(suggestions) { person in
            Button {
              add(person, to: kind)
            } label: {
              HStack(spacing: 12) {
                Avatar(person: person, size: 32)
                VStack(alignment: .leading, spacing: 0) {
                  if !person.name.isEmpty {
                    Text(person.name).font(.subheadline).foregroundStyle(paper.text)
                      .lineLimit(1)
                  }
                  Text(person.email).font(.footnote).foregroundStyle(paper.textSecondary)
                    .lineLimit(1)
                }
                Spacer(minLength: 0)
              }
              .padding(.horizontal, 16)
              .padding(.vertical, 10)
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
          }
        }
        .background(paper.page)
        .overlay(alignment: .bottom) { Divider().overlay(paper.separator) }
      }
    }
  }
}

/// the mark on a recipient's chip.
enum RecipientMark: Hashable {
  /// they have a key and get it encrypted.
  case lock
  /// they have a key but get it as is.
  case warning
  /// they have no key, which is why a message others could get encrypted goes as is.
  case noKey
}

/// a recipient in an address field: their avatar, name (else address), the message's lock or
/// warning when they have a key (the no sign when they lack the key that keeps it from being
/// encrypted), and ✕ to take them off.
struct RecipientChip: View {
  /// the recipient.
  var person: Person
  /// its encryption mark, if any.
  var mark: RecipientMark?
  /// takes them off.
  var onRemove: () -> Void
  @Environment(\.isEnabled) private var enabled
  @Environment(\.paper) private var paper

  var body: some View {
    HStack(spacing: 6) {
      Avatar(person: person, size: 24, single: true)
      Text(person.shownName).font(.subheadline.weight(.medium)).foregroundStyle(paper.text)
        .lineLimit(1)
        .frame(maxWidth: 200, alignment: .leading)
        .fixedSize(horizontal: true, vertical: false)
      switch mark {
      case .lock:
        Image(systemName: "lock").font(.system(size: 12)).foregroundStyle(paper.lock)
          .accessibilityLabel("Gets it encrypted")
      case .warning:
        Image(systemName: "exclamationmark.triangle").font(.system(size: 12))
          .foregroundStyle(paper.snooze)
          .accessibilityLabel("Has a key, but gets it unencrypted")
      case .noKey:
        Image(systemName: "nosign").font(.system(size: 12)).foregroundStyle(paper.textSecondary)
          .accessibilityLabel("No key, so this message isn't encrypted")
      case nil:
        EmptyView()
      }
      if enabled {
        Button(action: onRemove) {
          Image(systemName: "xmark").font(.system(size: 11, weight: .semibold))
            .foregroundStyle(paper.textSecondary)
            .frame(width: 28, height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Remove \(person.email)")
      } else {
        Spacer().frame(width: 8)
      }
    }
    .padding(.leading, 4)
    .padding(.trailing, 2)
    .frame(height: 32)
    .overlay(RoundedRectangle(cornerRadius: 16).stroke(paper.border))
  }
}

/// the schedule sheet, as Android's: "Send at", learned send times varied by a seed fresh at each
/// opening (so they hold still while it is open), then a date and time, and on a reply "Mark the
/// thread done"; its date step confirms with the check.
struct ScheduleSheet: View {
  /// the session's mail.
  var model: MailModel
  /// the step it opens on.
  var openStep = TimeSheetStep.menu
  /// whether scheduling marks the thread done; nil offers no toggle.
  var markDone: Binding<Bool>?
  /// takes the time picked; false when it has passed.
  var onPick: (TimeChoice) -> Bool
  @State private var seed = Int64.random(in: 0...Int64(UInt32.max))

  var body: some View {
    SnoozeSheet(
      kind: .schedule, heading: "Send at", title: "",
      rows: { model.sendChoices(seed: seed, now: $0) },
      quickTimes: { TimeChoices.quickTimes(stats: model.account.sendStats, now: $0) },
      openStep: openStep, markDone: markDone, onPick: onPick)
  }
}

/// chips laid out left to right, wrapping onto more lines, the last subview taking what is left
/// (unless `fillsLast` is off).
struct FlowingChips: Layout {
  /// the gap between chips and lines.
  var spacing: CGFloat = 6
  /// whether the last subview takes the rest of its line.
  var fillsLast = true

  /// the width offered and the height the lines take.
  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let width = proposal.width ?? 320
    let frames = place(subviews, width: width)
    return CGSize(width: width, height: frames.map(\.maxY).max() ?? 0)
  }

  /// places each chip on its line.
  func placeSubviews(
    in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
  ) {
    for (subview, frame) in zip(subviews, place(subviews, width: bounds.width)) {
      subview.place(
        at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
        proposal: ProposedViewSize(frame.size))
    }
  }

  private func place(_ subviews: Subviews, width: CGFloat) -> [CGRect] {
    var frames: [CGRect] = []
    var left: CGFloat = 0
    var top: CGFloat = 0
    var rowHeight: CGFloat = 0
    for (index, subview) in subviews.enumerated() {
      let last = index == subviews.count - 1
      var size = subview.sizeThatFits(.unspecified)
      size.width = min(size.width, width)
      if left > 0 && left + size.width > width {
        left = 0
        top += rowHeight + spacing
        rowHeight = 0
      }
      if last && fillsLast { size.width = max(size.width, width - left) }
      frames.append(CGRect(x: left, y: top, width: size.width, height: size.height))
      left += size.width + spacing
      rowHeight = max(rowHeight, size.height)
    }
    return frames
  }
}

/// a file the message carries: a thumbnail or file icon, its name, size and kind, and Remove.
struct AttachmentCard: View {
  /// the file.
  var file: DraftAttachment
  /// whether it can be taken off; not while the message's send is under way.
  var removable = true
  /// takes it off the message.
  var onRemove: () -> Void
  #if canImport(UIKit)
    @State private var preview: UIImage?
    @Environment(\.displayScale) private var displayScale
  #endif
  @Environment(\.paper) private var paper

  var body: some View {
    HStack(spacing: 12) {
      thumbnail
        .frame(width: 32, height: 32)
        .clipShape(RoundedRectangle(cornerRadius: 8))
      VStack(alignment: .leading, spacing: 2) {
        Text(file.filename).font(.subheadline.weight(.medium)).lineLimit(1)
          .truncationMode(.middle)
        Text(
          "\(TimeFormat.formatSize(Int64(file.data.count))) · \(kind)"
        )
        .font(.footnote).foregroundStyle(paper.textSecondary).lineLimit(1)
      }
      Spacer(minLength: 0)
      Button(action: onRemove) {
        Image(systemName: "xmark").foregroundStyle(removable ? paper.textSecondary : paper.faint)
          .frame(width: 44, height: 44)
      }
      .buttonStyle(.borderless)
      .disabled(!removable)
      .accessibilityLabel("Remove \(file.filename)")
    }
    .padding(.leading, 12)
    .padding(.trailing, 4)
    .frame(height: 56)
    .overlay(RoundedRectangle(cornerRadius: 10).stroke(paper.border))
  }

  private var kind: String {
    String(file.mimeType.split(separator: "/").last ?? "").uppercased()
  }

  @ViewBuilder private var thumbnail: some View {
    #if canImport(UIKit)
      Group {
        if let preview {
          Image(uiImage: preview).resizable().scaledToFill()
        } else {
          fileIcon
        }
      }
      // made once per file, off the main thread, at the size it shows.
      .task(id: file.id) {
        guard file.mimeType.hasPrefix("image/") else { return }
        guard let image = UIImage(data: file.data), image.size.width > 0, image.size.height > 0
        else { return }
        // its shorter side fills the square.
        let scale = 32 * displayScale / min(image.size.width, image.size.height)
        preview = await image.byPreparingThumbnail(
          ofSize: CGSize(width: image.size.width * scale, height: image.size.height * scale))
      }
    #else
      fileIcon
    #endif
  }

  private var fileIcon: some View {
    Image(systemName: "doc").font(.system(size: 16)).foregroundStyle(paper.textSecondary)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(paper.muted)
  }
}

/// why the draft can't be edited now, as Android's: its send is under way or being retried, with
/// Cancel send.
struct SendLockedNote: View {
  /// the send under way.
  var doc: OutboxDoc
  /// cancels the send.
  var onCancel: () -> Void
  @Environment(\.paper) private var paper

  var body: some View {
    let retrying = doc.status == .retrying
    let detail = retrying ? Outbox.retryingDetail(doc.lastErrorCode, doc.lastErrorMessage) : nil
    HStack(spacing: 8) {
      VStack(alignment: .leading, spacing: 2) {
        Text(retrying ? Outbox.retryingText(doc.nextAttemptAt) : "Sending…")
          .font(.subheadline).monospacedDigit().foregroundStyle(paper.text)
        Text(
          [detail, "To change it, cancel the send first."].compactMap { $0 }.joined(separator: " ")
        )
        .font(.footnote).foregroundStyle(paper.textSecondary)
      }
      Spacer(minLength: 0)
      Button("Cancel send", action: onCancel)
        .font(.subheadline.weight(.medium))
        .foregroundStyle(paper.accent)
        .buttonStyle(.borderless)
    }
    .padding(.leading, 12)
    .padding(.trailing, 8)
    .padding(.vertical, 6)
    .background(paper.muted, in: RoundedRectangle(cornerRadius: 10))
    .padding(.horizontal, 12)
    .padding(.vertical, 4)
  }
}

/// what the composer looks up keys for: the address it goes from and its recipients.
private struct KeysWanted: Equatable {
  /// the From address.
  var from: String
  /// the recipients, lower-cased.
  var recipients: [String]
  /// whether encryption is shown to the account (``Encryption/available``).
  var available: Bool
}
