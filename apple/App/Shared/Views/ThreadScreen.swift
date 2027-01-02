import InboxCore
import SwiftUI

/// the open thread, as Mail's message view.
///
/// It shows its subject (from its row while it loads) heading the messages and its important marker
/// in the bar, its saved copy or its row standing in until it loads (`ThreadStandIn`), its labels
/// and message count with Wake now while snoozed, its todo joined to the top of its messages, the
/// messages with the last (and any unread) expanded and long runs of older read ones folded into
/// one row (`ThreadOpen.olderRuns`), its drafts and sends not gone yet, and its actions on the
/// bottom bar in Mail's glass groups (Done and Snooze; Pin, Label and More with the rest; then
/// Reply, a menu of Reply, Reply all and Forward), all but Reply also in the subject's context
/// menu.
///
/// It opens at the first unread message, else the last; it follows changes to the thread while
/// open, opening messages that arrive. Opened from its row, it zooms from it and closes by the
/// zoom's swipe down, else by a pull past its top; also by the edge swipe back or a pull past its
/// end. A sideways swipe, started away from the screen's edges, slides in the thread after it in
/// the list (leftward) or before it (rightward), drawn from the device's saved copy
/// (`NeighborPage`) with its subject; `onPage` opens the one it lands on and says whether it did.
struct ThreadScreen: View {
  /// the session's mail.
  var model: MailModel
  /// the thread shown.
  var threadId: String
  /// what rows ask of the screen.
  var actions: ListActions
  /// whether Filter mail like this opens once the thread shows, for the demo.
  var opensFilter = false
  /// the threads either side of it in the list (`ListState.openNeighbors`), which a swipe opens.
  var neighbors: OpenNeighbors?
  /// the saved copy of it a swipe brought, shown until it opens.
  var preview: MailThread?
  /// whether it zoomed open from its row, whose swipe down then closes it from its top.
  var zoomed = false
  /// opens a neighbor a swipe landed on, given its saved copy; says whether it opened.
  var onPage: (String, MailThread?) -> Bool = { _, _ in false }
  @State private var thread: MailThread?
  @State private var failure: String?
  // bumped by Retry, so the load it starts ends with the screen.
  @State private var retries = 0
  @State private var expanded: Set<String> = []
  @State private var folded: [[String]]?
  @State private var filtering: FilterStart?
  @State private var scrollTarget: String?
  // how far a sideways swipe has moved the thread, rightward positive.
  @State private var pageOffset: CGFloat = 0
  @State private var pageWidth: CGFloat = 0
  // its saved copy, read when no swipe brought one, shown until it opens.
  @State private var savedCopy: MailThread?
  // the neighbors' saved copies, for those the device has whole.
  @State private var previews: [String: MailThread] = [:]
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.paper) private var paper
  @Environment(\.dismiss) private var dismiss

  // its row's: a joined row's (`MailModel.rowSummary`) stands for each of its threads.
  private var summary: ThreadSummary? { model.rowSummary(threadId) }

  // the id of the line above the messages, scrolled to when the email's todo opens to edit.
  private static let topId = "thread-top"
  // the narrowest screen whose bottom bar fits its three groups apart; on a narrower one (the
  // 375-point iPhones) the system would fold Reply into an overflow menu.
  private static let groupedBarWidth: CGFloat = 390

  // whether the email's todo, shown at the top of the messages, is being edited.
  private var editingTodoHere: Bool {
    if model.account.settings.showTodos, let todo = model.rowEmailTodo(threadId) {
      return model.editingTodoId == todo.id
    } else {
      return false
    }
  }

  // what stands in for the thread until it opens.
  private var standIn: MailThread? { preview ?? savedCopy }

  private var subject: String {
    Self.subject(of: threadId, model: model, saved: thread ?? standIn)
  }

  /// the subject of thread `id` as its row shows it, else as its saved copy has it.
  static func subject(of id: String, model: MailModel, saved: MailThread?) -> String {
    let shown = model.rowSummary(id)?.shownSubject ?? saved?.subject ?? ""
    return shown.isEmpty ? "(no subject)" : shown
  }

  // what changes to the thread look like from its row: new mail and labels. Read is left out,
  // as loading marks it read. With the unlock, what loads it.
  private var loadKey: [String] {
    let unlocked = model.encryption.unlocked ? "unlocked" : "locked"
    if let summary {
      return [unlocked, summary.historyId ?? "", "\(summary.messageCount)"]
        + summary.labelIds.subtracting([SystemLabel.unread]).sorted()
    } else {
      return [unlocked]
    }
  }

  var body: some View {
    let shift = pageWidth + threadPageGap
    ZStack {
      if pageOffset != 0, let previous = neighbors?.previous {
        neighborPage(previous, at: pageOffset - shift)
      }
      if pageOffset != 0, let next = neighbors?.next {
        neighborPage(next, at: pageOffset + shift)
      }
      messagesPage
        .background(paper.card)
        .offset(x: pageOffset)
        .opacity(pageOpacity(pageOffset))
    }
    .onGeometryChange(for: CGFloat.self) {
      $0.size.width
    } action: {
      pageWidth = $0
    }
    .threadPaging(
      enabled: neighbors?.previous != nil || neighbors?.next != nil,
      onChange: { dx in
        pageOffset = ThreadPager.pageOffset(
          dx, hasPrevious: neighbors?.previous != nil, hasNext: neighbors?.next != nil)
      },
      onEnd: settlePage
    )
    .task(id: neighbors) { await loadPreviews() }
    .background(paper.card)
    // the subject heads the messages, as Mail's, so the bar has no title.
    .navigationTitle("")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      topBar
      bottomBar
    }
    .task(id: loadKey + ["\(retries)"]) { await load() }
    .task {
      if preview == nil, let saved = await model.savedPreview(threadId), thread == nil {
        savedCopy = saved
      }
    }
    .task(id: opensFilter) {
      guard opensFilter else { return }
      try? await Task.sleep(for: .seconds(1))
      if let sender { filter(sender) }
    }
    .sheet(item: $filtering) { start in
      FilterEditorScreen(model: model, start: start.editor, onShow: actions.search)
    }
  }

  private func neighborPage(_ id: String, at offset: CGFloat) -> some View {
    NeighborPage(model: model, threadId: id, saved: previews[id])
      .offset(x: offset)
      .opacity(pageOpacity(offset))
  }

  private func pageOpacity(_ offset: CGFloat) -> Double {
    ThreadPager.pageOpacity(offset, width: pageWidth)
  }

  // slides a whole page over and opens the neighbor a let-go swipe lands on (`ThreadPager.pageStep`),
  // else springs back, as it does when the neighbor didn't open.
  private func settlePage(_ end: (dx: CGFloat, velocity: CGFloat)?) {
    let hasPrevious = neighbors?.previous != nil
    let hasNext = neighbors?.next != nil
    let step = end.flatMap {
      ThreadPager.pageStep(
        $0.dx, width: pageWidth, velocity: $0.velocity, hasPrevious: hasPrevious, hasNext: hasNext)
    }
    guard let step, let target = step == .next ? neighbors?.next : neighbors?.previous else {
      slidePage(to: 0)
      return
    }
    let shift = pageWidth + threadPageGap
    slidePage(to: step == .next ? -shift : shift) {
      if !onPage(target, previews[target]) { slidePage(to: 0) }
    }
  }

  // android's 200 ms LinearOutSlowIn settle; at once with Reduce Motion.
  private func slidePage(to offset: CGFloat, then: @escaping () -> Void = {}) {
    if reduceMotion {
      pageOffset = offset
      then()
    } else {
      withAnimation(.timingCurve(0, 0, 0.2, 1, duration: 0.2)) {
        pageOffset = offset
      } completion: {
        then()
      }
    }
  }

  private func loadPreviews() async {
    let wanted = [neighbors?.previous, neighbors?.next].compactMap { $0 }
    previews = previews.filter { wanted.contains($0.key) }
    for id in wanted where previews[id] == nil {
      if let saved = await model.savedPreview(id), !Task.isCancelled { previews[id] = saved }
    }
  }

  private var messagesPage: some View {
    ScrollViewReader { proxy in
      ScrollView {
        VStack(spacing: 0) {
          ThreadSubject(subject: subject)
            .contentShape(Rectangle())
            .contextMenu {
              if summary != nil { ActionMenuItems(groups: menu.groups) }
            }
          if let thread {
            let places = actionPlaces
            ThreadInfoLine(
              model: model, labelIds: summary?.labelIds ?? thread.labelIds,
              count: thread.messages.filter { !$0.isDraft }.count, line: places.line,
              onLabel: showLabel, onWake: { model.wake(threadId) },
              onFilter: sender.map { from in { filter(from) } }
            )
            .id(Self.topId)
            messages(thread)
          } else if let failure {
            ListError(text: failure) { retries += 1 }
              .padding(.horizontal, 24)
              .padding(.top, 80)
          } else if standIn != nil || summary != nil {
            ThreadStandIn(
              model: model, threadId: threadId, saved: standIn, onLabel: showLabel,
              onWake: { model.wake(threadId) }, onFilter: filter)
          } else {
            ProgressView().padding(.top, 80)
          }
        }
        .padding(.bottom, 16)
      }
      .edgePullToClose(top: !zoomed) { dismiss() }
      // in the same update the messages arrive in, so they never show from the top first.
      .onChange(of: scrollTarget) { _, target in
        if let target { proxy.scrollTo(target, anchor: .top) }
      }
      // the email's todo opened to edit is scrolled to, as Android's.
      .onChange(of: editingTodoHere) { _, editing in
        if editing { withAnimation { proxy.scrollTo(Self.topId, anchor: .top) } }
      }
    }
  }

  // the important marker, as Android's top bar.
  @ToolbarContentBuilder
  private var topBar: some ToolbarContent {
    if let marker = actionPlaces.marker {
      ToolbarItem(placement: .topBarTrailing) {
        let on = marker == .unimportant
        Button {
          model.setImportant(threadId, !on)
        } label: {
          ImportantMark(filled: on)
            .foregroundStyle(on ? paper.accent : paper.text)
            .frame(width: 20, height: 20)
        }
        .accessibilityLabel(on ? "Mark not important" : "Mark important")
      }
    }
  }

  private func showLabel(_ labelId: String) {
    model.show(.label(labelId))
    dismiss()
  }

  private func filter(_ sender: String) {
    filtering = FilterStart(editor: FilterEditorScreen.senderFilter(sender))
  }

  // the newest received message's sender, whom Filter mail like this starts from: the loaded
  // thread's, else its stand-in's or row's.
  private var sender: String? {
    Self.sender(of: thread ?? standIn, summary: thread == nil ? summary : nil)
  }

  /// the newest received message's sender in `thread`, else the newest sender in `summary`.
  static func sender(of thread: MailThread?, summary: ThreadSummary?) -> String? {
    let email =
      if let thread { thread.messages.last { !$0.isDraft }?.from.email } else {
        summary?.senders.last?.email
      }
    return email.flatMap { $0.isEmpty ? nil : $0 }
  }

  // the thread's actions, which leave the thread when they take it away.
  private var menu: ThreadMenu {
    ThreadMenu(
      model: model, threadId: threadId, actions: actions, sender: sender, onFilter: filter,
      close: { dismiss() })
  }

  // where each of the thread's actions shows (`ViewFilterRules.threadActionPlaces`): the marker
  // beside the subject, the line above the messages, and Done and Snooze on the bottom bar.
  private var actionPlaces: ThreadActionPlaces { menu.places }

  // a draft or send not gone yet, as a row of the messages' card.
  fileprivate enum DraftLine: Identifiable {
    case gmail(MailMessage)
    case local(LocalDraft, sending: Bool)
    // its Gmail message id is nil before Gmail has it; `local` is this device's copy, if held.
    case scheduled(messageId: String?, local: LocalDraft?, snippet: String)

    var id: String {
      switch self {
      case .gmail(let message): "g-\(message.id)"
      case .local(let draft, _): "l-\(draft.draft.localId)"
      case .scheduled(let messageId, let local, _):
        local.map { "s-l-\($0.draft.localId)" } ?? "s-\(messageId ?? "")"
      }
    }
  }

  // a message or a draft line of the messages' card.
  fileprivate enum ThreadLine {
    case message(MailMessage)
    case draft(DraftLine)

    var messageId: String? {
      if case .message(let message) = self { message.id } else { nil }
    }
  }

  // the thread's messages and drafts by date, with its sends not gone yet, as
  // `ThreadDrafts.threadEntries` orders them: this device's drafts in place of Gmail's copies, and
  // the drafts the Outbox holds as scheduled sends at the end, as Android's `threadItems`.
  private func entries(_ thread: MailThread) -> [ThreadLine] {
    let dated = thread.messages.enumerated()
      .sorted { ($0.element.date, $0.offset) < ($1.element.date, $1.offset) }
      .map(\.element)
    let byId = Dictionary(dated.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    let rowThreads = Set(model.threadsOf(threadId))
    let local = model.sending.localDrafts.filter {
      ($0.threadId ?? $0.draftThreadId).map(rowThreads.contains) == true
    }
    let byLocal = Dictionary(
      local.map { ($0.draft.localId, $0) }, uniquingKeysWith: { first, _ in first })
    return ThreadDrafts.threadEntries(
      dated.map { GmailThreadMessage(id: $0.id, draft: $0.isDraft) },
      local: local.map(\.draft), outbox: model.sending.outboxDraftSet.messageIds
    ).compactMap { entry in
      switch entry {
      case .message(let id): byId[id].map { .message($0) }
      case .draft(let id): byId[id].map { .draft(.gmail($0)) }
      case .local(let localId, let sending):
        byLocal[localId].map { .draft(.local($0, sending: sending)) }
      case .scheduled(let id, let localId):
        scheduledLine(id, held: localId.flatMap { byLocal[$0] }, byId: byId)
      }
    }
  }

  private func scheduledLine(_ id: String?, held: LocalDraft?, byId: [String: MailMessage])
    -> ThreadLine
  {
    let snippet = held?.snippet ?? id.flatMap { byId[$0]?.snippet } ?? ""
    return .draft(.scheduled(messageId: id, local: held, snippet: snippet))
  }

  @ViewBuilder
  private func draftLine(_ line: DraftLine) -> some View {
    let sending = model.sending
    switch line {
    case .gmail(let message):
      DraftRow(snippet: message.snippet, sending: false) {
        Task { await sending.openDraftMessage(message.id) }
      }
    case .local(let draft, let isSending):
      DraftRow(snippet: draft.snippet, sending: isSending) {
        sending.openLocalDraft(draft.draft.localId)
      }
    case .scheduled(let messageId, let held, let snippet):
      let doc =
        messageId.flatMap { sending.scheduledDoc(sending.outboxDraftSet.draftIds[$0]) }
        ?? sending.scheduledDoc(outboxId: held?.outboxId)
      let word = OutboxDrafts.scheduledWord(doc?.status.rawValue ?? "waiting")
      let sendAt: Int64? =
        if let doc { doc.status == .waiting ? doc.sendAt : nil } else { held?.sendAt }
      let when = sendAt.map { TimeFormat.formatWakeTime($0, now: model.now.epochMs) }
      // a send held on this device has no doc yet; the Outbox is where it is canceled.
      let onOpen: (() -> Void)? =
        if let doc {
          { sending.editScheduled(doc) }
        } else if let messageId, held?.sendAt == nil {
          { Task { await sending.openDraftMessage(messageId) } }
        } else {
          nil
        }
      ScheduledLine(word: word, when: when, snippet: snippet, onOpen: onOpen)
    }
  }

  private func messages(_ thread: MailThread) -> some View {
    let rows = ThreadOpen.foldOlder(entries(thread), messageId: \.messageId, runs: folded ?? [])
    // the email's todo, while todos show, is the top of the messages' card, as Android's.
    let todo = model.account.settings.showTodos ? model.rowEmailTodo(threadId) : nil
    return VStack(spacing: 0) {
      if let todo {
        ThreadTodoLine(model: model, todo: todo)
          .padding(.horizontal, 16)
          .padding(.vertical, 12)
      }
      // keyed by message, so unfolding older ones keeps the later rows' state.
      ForEach(Array(rows.enumerated()), id: \.element.key) { index, row in
        if index > 0 || todo != nil { MessageDivider() }
        switch row {
        case .item(.draft(let line)):
          draftLine(line)
        case .item(.message(let message)):
          MessageView(
            model: model, message: message, open: expanded.contains(message.id)
          ) {
            withAnimation(.easeInOut(duration: 0.22)) {
              if expanded.contains(message.id) {
                expanded.remove(message.id)
              } else {
                expanded.insert(message.id)
              }
            }
          }
          .id(message.id)
        case .older(let ids):
          OlderMessagesRow(count: ids.count) {
            withAnimation(.snappy) { folded?.removeAll { $0.first == ids.first } }
          }
        }
      }
    }
  }

  // the bottom bar in Mail's glass groups: Done and Snooze (or what takes their places); Pin,
  // Label and More with the rest of the thread's actions; then Reply alone at the right, a menu of
  // Reply, Reply all (when it would reach more than one other person) and Forward. On a screen
  // too narrow for that, the first two groups share one.
  @ToolbarContentBuilder
  private var bottomBar: some ToolbarContent {
    if summary != nil {
      let groups = menu.bar
      let moves = Set([ThreadAction.done, .inbox, .snooze].map(\.rawValue))
      ToolbarItemGroup(placement: .bottomBar) {
        ForEach(groups.bar.filter { moves.contains($0.id) }) { action in action.button }
      }
      if pageWidth >= Self.groupedBarWidth {
        ToolbarSpacer(.fixed, placement: .bottomBar)
      }
      ToolbarItemGroup(placement: .bottomBar) {
        ForEach(groups.bar.filter { !moves.contains($0.id) }) { action in action.button }
        if !groups.more.isEmpty {
          Menu {
            // titled with the subject, as Android's sheet.
            Section(subject) {
              ForEach(groups.more) { action in action.button }
            }
          } label: {
            MoreLabel()
          }
        }
      }
      ToolbarSpacer(.flexible, placement: .bottomBar)
      ToolbarItem(placement: .bottomBar) {
        Menu {
          if let last = lastReceived {
            replyItem("Reply", "arrowshape.turn.up.left", .reply, to: last)
            if ComposeStart.offersReplyAll(last, ownAddresses: model.ownAddresses) {
              replyItem("Reply all", "arrowshape.turn.up.left.2", .replyAll, to: last)
            }
            replyItem("Forward", "arrowshape.turn.up.right", .forward, to: last)
          }
        } label: {
          // colored as More's: a menu's own label is drawn faded in the bar.
          Image(systemName: "arrowshape.turn.up.left")
            .foregroundStyle(paper.text.opacity(lastReceived == nil ? 0.4 : 1))
            .accessibilityLabel("Reply")
        }
        .disabled(lastReceived == nil)
      }
    }
  }

  private var lastReceived: MailMessage? { thread?.messages.last { !$0.isDraft } }

  private func replyItem(
    _ label: String, _ symbol: String, _ kind: ComposeKind, to message: MailMessage
  ) -> some View {
    Button(label, systemImage: symbol) {
      model.sending.answer(
        kind, to: message, threadId: message.threadId.isEmpty ? threadId : message.threadId)
    }
  }

  // opens as `ThreadOpen` says: unread messages and the last expanded, scrolled to the first
  // unread else the last, and the runs of older read ones folded as the thread opened, kept while
  // it stays open. Loaded again after a change, messages new since then open too.
  private func load() async {
    failure = nil
    do {
      let loaded = try await model.openThread(threadId)
      // a newer load took its place, or the screen closed.
      if Task.isCancelled { return }
      let before = thread?.messages.filter { !$0.isDraft }.map(\.id)
      thread = loaded
      // drafts show as rows of their own, so only sent and received messages fold or open.
      let received = loaded.messages.filter { !$0.isDraft }
      let opening = received.map { OpeningMessage(id: $0.id, unread: $0.unread) }
      let state = ThreadOpen.threadOpenState(opening)
      if folded == nil {
        folded = ThreadOpen.olderRuns(opening)
        expanded = Set(state.expanded)
        // one at the top keeps the labels in view.
        if let target = state.scrollTo, target != received.first?.id { scrollTarget = target }
      } else if before != received.map(\.id) {
        expanded.formUnion(state.expanded)
      }
      model.markRead(threadId)
    } catch {
      // a newer load took its place.
      if Task.isCancelled { return }
      let failed = await model.threadFailure(error)
      if Task.isCancelled { return }
      if thread == nil { failure = failed.text }
      // after a usage limit it opens again once Gmail's pause ends, while still on screen.
      if let wait = failed.retryIn, (try? await Task.sleep(for: wait)) != nil, thread == nil {
        await load()
      }
    }
  }
}

extension ThreadRow<ThreadScreen.ThreadLine> {
  /// the row's identity: its message's or draft's id, or a folded run's by its first message.
  fileprivate var key: String {
    switch self {
    case .item(.message(let message)): "message:\(message.id)"
    case .item(.draft(let line)): "draft:\(line.id)"
    case .older(let ids): "older:\(ids.first ?? "")"
    }
  }
}

/// the filter editor to open, from Filter mail like this.
struct FilterStart: Identifiable {
  let id = UUID()
  /// what it starts from.
  var editor: FilterEditor
}

/// a run of read messages folded into one row of the messages' card, as Android's: a muted circle
/// with an unfold mark, then "N older messages"; a tap shows them in its place.
struct OlderMessagesRow: View {
  /// how many messages it holds.
  var count: Int
  /// shows them.
  var onShow: () -> Void
  @Environment(\.paper) private var paper

  var body: some View {
    Button(action: onShow) {
      HStack(spacing: 12) {
        Image(systemName: "chevron.up.chevron.down")
          .font(.system(size: 14, weight: .medium))
          .foregroundStyle(paper.textSecondary)
          .frame(width: 36, height: 36)
          .background(paper.muted, in: Circle())
        Text("\(count) older messages")
          .font(.subheadline.weight(.medium))
          .foregroundStyle(paper.accentStrong)
        Spacer(minLength: 0)
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 12)
      .frame(minHeight: 60)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Show \(count) older messages")
    .accessibilityAddTraits(.isButton)
  }
}

/// an open encrypted message's badge: a check when its signature matches the sender's key, a
/// warning when it doesn't, else the lock; and the warning when its inner sender was set aside.
struct SignatureNote: View {
  /// its lock and signature.
  var lock: MessageLock
  /// who sent it, as named.
  var sender: String
  @Environment(\.paper) private var paper

  var body: some View {
    let (symbol, text, tone): (String, String, Color) =
      switch lock.signature {
      case .valid: ("checkmark.shield", "Encrypted · Signed by \(sender)", paper.lock)
      case .invalid:
        (
          "exclamationmark.triangle", "The signature doesn't match the key we have for \(sender)",
          paper.snooze
        )
      default: ("lock", "Encrypted", paper.lock)
      }
    VStack(alignment: .leading, spacing: 6) {
      Label(text, systemImage: symbol).foregroundStyle(tone)
      if let warning = Pgp.mismatchWarning(lock) {
        Label(warning, systemImage: "exclamationmark.triangle").foregroundStyle(paper.snooze)
      }
    }
    .font(.footnote)
  }
}

/// an encrypted message this device can't show: why, and a link to the Encryption page when it
/// is locked.
struct LockedNote: View {
  /// why it can't be shown.
  var state: LockState
  @Environment(\.paper) private var paper

  private var reason: String {
    switch state {
    case .wrongKey: "Can't open: encrypted to another key"
    case .malformed: "Can't open this encrypted message"
    default: "This message is encrypted. Unlock encrypted mail to read it."
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Label {
        Text(reason).fixedSize(horizontal: false, vertical: true)
      } icon: {
        Image(systemName: "lock.fill").foregroundStyle(paper.lock)
      }
      .font(.subheadline)
      if state == .locked {
        NavigationLink("Unlock encrypted mail", value: Route.encryption)
          .font(.subheadline.weight(.medium))
          .foregroundStyle(paper.accent)
          .frame(minHeight: 44)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.horizontal, 16)
    .padding(.bottom, 16)
  }
}

/// the quiet bar over a message whose remote images are blocked, as Android's: Show images for
/// this message, or always for its sender.
struct ImagesBar: View {
  /// shows this message's images.
  var onShow: () -> Void
  /// shows its sender's images from now on.
  var onAlways: () -> Void
  @Environment(\.paper) private var paper

  var body: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 8) { content }
      VStack(alignment: .leading, spacing: 4) {
        HStack(spacing: 8) { label }
        HStack(spacing: 4) { links }
      }
    }
    .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
    .padding(.horizontal, 12)
    .padding(.vertical, 4)
    .background(paper.muted, in: RoundedRectangle(cornerRadius: 8))
  }

  @ViewBuilder private var content: some View {
    label
    links
  }

  @ViewBuilder private var label: some View {
    Image(systemName: "photo.badge.exclamationmark").font(.system(size: 13))
      .foregroundStyle(paper.textSecondary)
    Text("Images hidden to block tracking").font(.footnote).foregroundStyle(paper.textSecondary)
  }

  @ViewBuilder private var links: some View {
    QuietLink(text: "Show images", action: onShow)
    Text("·").font(.footnote).foregroundStyle(paper.faint)
    QuietLink(text: "Always from this sender", action: onAlways)
  }
}

/// a small accent text button, as the bars over a message use.
struct QuietLink: View {
  /// what it says.
  var text: String
  /// what it does.
  var action: () -> Void
  @Environment(\.paper) private var paper

  var body: some View {
    Button(text, action: action)
      .font(.footnote.weight(.medium))
      .foregroundStyle(paper.accent)
      .buttonStyle(.borderless)
      .padding(.vertical, 6)
  }
}

/// unsubscribe for a message with a List-Unsubscribe header, in a bar like the hidden-images one:
/// it shows the request working, then how it went, with Open page (when one-click has a page) and
/// Retry after a failure.
struct UnsubscribeControl: View {
  /// the session's mail.
  var model: MailModel
  /// the message.
  var message: MailMessage
  @State private var page: URL?
  @Environment(\.paper) private var paper

  var body: some View {
    let step = model.unsubscribeStep(message.id)
    HStack(spacing: 6) {
      switch step {
      case .idle:
        Image(systemName: "envelope.badge.person.crop").font(.system(size: 13))
          .foregroundStyle(paper.textSecondary)
        QuietLink(text: step.label, action: start)
      case .working:
        ProgressView().controlSize(.mini).tint(paper.accent)
        Text(step.label).font(.footnote.weight(.medium)).foregroundStyle(paper.textSecondary)
          .padding(.vertical, 6)
      case .unsubscribed, .requested:
        Image(systemName: "checkmark").font(.system(size: 13, weight: .semibold))
          .foregroundStyle(paper.done)
        Text(step.label).font(.footnote.weight(.medium)).foregroundStyle(paper.done)
          .padding(.vertical, 6)
      case .failed, .signIn, .offline:
        Image(systemName: "exclamationmark.triangle").font(.system(size: 13))
          .foregroundStyle(paper.danger)
        Text(step.label).font(.footnote.weight(.medium)).foregroundStyle(paper.danger)
          .padding(.vertical, 6)
        if let page = fallbackPage {
          Text("·").font(.footnote).foregroundStyle(paper.faint)
          QuietLink(text: "Open page") { self.page = page }
        }
        Text("·").font(.footnote).foregroundStyle(paper.faint)
        QuietLink(text: "Retry", action: start)
      }
      Spacer(minLength: 0)
    }
    .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
    .padding(.horizontal, 12)
    .padding(.vertical, 4)
    .background(paper.muted, in: RoundedRectangle(cornerRadius: 8))
    .accessibilityElement(children: .contain)
    // said as it changes, as Android's bar is a polite live region.
    .onChange(of: step) { _, now in
      if now != .idle { AccessibilityNotification.Announcement(now.label).post() }
    }
    #if os(iOS)
      .sheet(item: Binding(get: { page.map(WebPage.init) }, set: { page = $0?.url })) { shown in
        SafariView(url: shown.url).ignoresSafeArea()
      }
    #endif
  }

  // the sender's page, where a failed one-click unsubscribe can still be done.
  private var fallbackPage: URL? {
    if let options = message.unsubscribe, options.preferred == .oneClick {
      return options.url.flatMap(URL.init(string:))
    } else {
      return nil
    }
  }

  private func start() {
    model.unsubscribe(message) { page in self.page = page }
  }
}

/// the invite card, as Android's: a month and day badge, the title, when and where, the
/// organizer, and Yes, Maybe and No (or Canceled, or what the user answered).
struct InviteCardView: View {
  /// the invite.
  var card: InviteCard
  /// answers it.
  var onAnswer: (ReplyPartstat) async throws -> Void
  /// says an answer failed.
  var onError: (String) -> Void
  @State private var busy: ReplyPartstat?
  @Environment(\.paper) private var paper

  var body: some View {
    let event = card.event
    let day = EventWhen.startDay(event.start)
    HStack(alignment: .top, spacing: 12) {
      VStack(spacing: 0) {
        Text(EventWhen.month(day)).font(.caption2.weight(.medium)).foregroundStyle(paper.accent)
        Text(EventWhen.dayOfMonth(day)).font(.title3.weight(.semibold))
          .foregroundStyle(paper.accent)
      }
      .frame(width: 44)
      .padding(.vertical, 4)
      .background(paper.accentSoft, in: RoundedRectangle(cornerRadius: 8))
      .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 2) {
        Text(event.summary.isEmpty ? "(no title)" : event.summary)
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(card.canceled ? paper.textSecondary : paper.text)
          .lineLimit(2)
        Text(
          [EventWhen.text(event), event.location.trimmingCharacters(in: .whitespaces)]
            .filter { !$0.isEmpty }.joined(separator: " · ")
        )
        .font(.footnote).monospacedDigit().foregroundStyle(paper.textSecondary)
        if let recurrence = event.recurrence {
          Text(recurrence).font(.footnote).foregroundStyle(paper.textSecondary)
        }
        if let organizer = event.organizer {
          Text("Organizer: \(organizer.name.isEmpty ? organizer.email : organizer.name)")
            .font(.footnote).foregroundStyle(paper.textSecondary).lineLimit(1)
        }
        if !card.conflicts.isEmpty && !card.canceled {
          Text("Overlaps " + card.conflicts.map { "‘\($0)’" }.joined(separator: ", "))
            .font(.footnote).foregroundStyle(paper.snooze)
        }
        status
      }
      Spacer(minLength: 0)
    }
    .padding(12)
    .overlay(RoundedRectangle(cornerRadius: 12).stroke(paper.border))
    .padding(.bottom, 4)
  }

  private static let answerWords = [
    "ACCEPTED": "accepted", "TENTATIVE": "said maybe", "DECLINED": "declined",
  ]

  @ViewBuilder private var status: some View {
    if card.canceled {
      Text("Canceled").font(.footnote.weight(.medium)).foregroundStyle(paper.textSecondary)
    } else if card.invite.method == "REPLY" {
      let who = card.event.attendees.first
      Text(
        who.map {
          "\($0.name.isEmpty ? $0.email : $0.name) \(Self.answerWords[$0.partstat] ?? "replied")"
        }
          ?? "Replied"
      )
      .font(.footnote.weight(.medium)).foregroundStyle(paper.text)
    } else if card.canAnswer {
      HStack(spacing: 8) {
        answerButton(.accepted, "Yes")
        answerButton(.tentative, "Maybe")
        answerButton(.declined, "No")
      }
      .padding(.top, 6)
    } else if let answer = card.answer, let words = Self.answerWords[answer] {
      Text("You \(words)").font(.footnote.weight(.medium)).foregroundStyle(paper.textSecondary)
    }
  }

  @ViewBuilder
  private func answerButton(_ partstat: ReplyPartstat, _ label: String) -> some View {
    let chosen = card.answer == partstat.rawValue
    let button = Button {
      busy = partstat
      Task {
        do {
          try await onAnswer(partstat)
        } catch {
          onError("Couldn't answer: \(Compose.buildProblem(error) ?? error.localizedDescription)")
        }
        busy = nil
      }
    } label: {
      ZStack {
        // holds the width while the spinner shows.
        Text(label).opacity(busy == partstat ? 0 : 1)
        if busy == partstat { ProgressView().controlSize(.mini) }
      }
      .font(.footnote.weight(.medium))
      .frame(minWidth: 48)
    }
    .buttonBorderShape(.capsule)
    .controlSize(.small)
    .tint(paper.accent)
    .disabled(busy != nil)
    .accessibilityAddTraits(chosen ? .isSelected : [])
    if chosen {
      button.buttonStyle(.borderedProminent).foregroundStyle(paper.onAccent)
    } else {
      button.buttonStyle(.bordered)
    }
  }
}

/// an invite's date tile and time line, on this device's clock.
enum EventWhen {
  private static func formatter(_ format: String, zone: TimeZone = .current) -> DateFormatter {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = zone
    formatter.dateFormat = format
    return formatter
  }

  private static func instant(_ utc: String) -> Date? {
    ISO8601DateFormatter().date(from: utc)
  }

  private static func date(_ ymd: String) -> Date? {
    formatter("yyyy-MM-dd").date(from: ymd)
  }

  /// the day an event starts, on this device's clock.
  static func startDay(_ time: EventTime) -> Date {
    switch time {
    case .date(let ymd): date(ymd) ?? Date()
    case .dateTime(let utc, _): instant(utc) ?? Date()
    }
  }

  /// a day's short month: `Nov`.
  static func month(_ day: Date) -> String { formatter("MMM").string(from: day) }

  /// a day's day of the month.
  static func dayOfMonth(_ day: Date) -> String { formatter("d").string(from: day) }

  /// when `event` happens.
  static func text(_ event: CalendarEvent) -> String {
    ICalendar.eventWhenText(start: event.start, end: event.end)
  }
}

/// a send the Outbox holds at the foot of its thread, with when it goes; a tap opens it.
struct ScheduledLine: View {
  /// where the send stands.
  var word: ScheduledWord
  /// when it goes, while it waits.
  var when: String?
  /// the body's first words.
  var snippet: String
  /// opens it in the composer; nil when it can't be opened.
  var onOpen: (() -> Void)?
  @Environment(\.paper) private var paper

  var body: some View {
    Button {
      onOpen?()
    } label: {
      HStack(spacing: 12) {
        // lines the word up with the senders' names past their avatars, as a draft's does.
        Color.clear.frame(width: 36, height: 1)
        Text(word.rawValue)
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(
            word == .scheduled
              ? paper.accentStrong : word == .notSent ? paper.danger : paper.textSecondary)
        let lead = Text(when.map { "\($0) · " } ?? "").fontWeight(.semibold)
          .foregroundStyle(paper.text)
        Text("\(lead)\(snippet.isEmpty ? "(empty)" : snippet)")
          .font(.footnote).foregroundStyle(paper.textSecondary).monospacedDigit()
          .lineLimit(1)
          .frame(maxWidth: .infinity, alignment: .leading)
        Image(systemName: "clock").font(.system(size: 15)).foregroundStyle(paper.textSecondary)
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 12)
      .frame(minHeight: 48)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .allowsHitTesting(onOpen != nil)
    .accessibilityHint(onOpen == nil ? "" : "Open")
  }
}

/// a draft in the thread, or a message being sent from this device, as a row of the messages'
/// card: Draft (or Sending…) and its first words; a tap edits the draft.
struct DraftRow: View {
  /// the draft's first words.
  var snippet: String
  /// whether it is being sent.
  var sending: Bool
  /// opens it in the composer.
  var onEdit: () -> Void
  @Environment(\.paper) private var paper

  var body: some View {
    Button(action: onEdit) {
      HStack(spacing: 12) {
        Color.clear.frame(width: 36, height: 1)
        Text(sending ? "Sending…" : "Draft")
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(sending ? paper.textSecondary : paper.danger)
        Text(sending || !snippet.isEmpty ? snippet : "(empty)")
          .font(.footnote).foregroundStyle(paper.textSecondary).lineLimit(1)
          .frame(maxWidth: .infinity, alignment: .leading)
        if !sending {
          Image(systemName: "pencil").font(.system(size: 15)).foregroundStyle(paper.textSecondary)
        }
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 12)
      .frame(minHeight: 48)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(sending)
    .accessibilityHint(sending ? "" : "Edit draft")
  }
}
