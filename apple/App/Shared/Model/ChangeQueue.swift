import Foundation
import InboxCore
import Observation

/// changes waiting for Gmail and their sending, as Android's queue in `MailState`: thread label
/// changes (InboxCore's `OfflineQueue`) and label or filter edits (`AccountQueue`), kept in a
/// `QueueStore` and sent in the order made by ``flush()``.
///
/// A flush sends the label and filter edits first, then the thread changes compacted to one
/// request per thread, holding back a thread whose changes name a label Gmail hasn't made yet. A
/// change Gmail can take later (`GmailErrors.retryLater`) stops the flush and stays queued; one
/// Gmail refuses for good is dropped and reported. A flush asked for while one runs runs once
/// more after it.
@MainActor
@Observable
final class ChangeQueue {
  /// thread label changes not yet in Gmail.
  private(set) var changes: [LabelChange] = []
  /// label and filter edits not yet in Gmail.
  private(set) var accountChanges: [AccountChange] = [] {
    didSet { onAccountChanged?() }
  }

  /// runs once the kept queue is read.
  @ObservationIgnored var onLoaded: (() -> Void)?
  /// runs when Gmail refused a thread's change for good, with whether one of the dropped changes
  /// came from a notification.
  @ObservationIgnored var onRefused:
    ((_ threadId: String, _ fromNotification: Bool, _ error: Error) -> Void)?
  /// runs with what to say when Gmail refused a label or filter edit for good.
  @ObservationIgnored var onNotice: ((String) -> Void)?
  /// runs with the threads a search found for a queued labeling, to queue their changes.
  @ObservationIgnored var onMatched:
    ((_ ids: [String], _ add: [String], _ remove: [String]) -> Void)?
  /// runs when a change has to wait, so sending is tried again later, in the background too.
  @ObservationIgnored var onPending: (() -> Void)?
  /// runs when the label and filter edits waiting change, so labels and filters show them.
  @ObservationIgnored var onAccountChanged: (() -> Void)?
  /// runs when Gmail made a label made on the device, with its local id and Gmail's.
  @ObservationIgnored var onLabelMade: ((_ localId: String, _ gmailId: String) -> Void)?
  /// runs when Gmail made a filter made on the device, with its local id and Gmail's.
  @ObservationIgnored var onFilterMade: ((_ localId: String, _ gmailId: String) -> Void)?
  /// runs when Gmail refused for good to make a label or filter made on the device, by its local
  /// id.
  @ObservationIgnored var onMakeRefused: ((_ localId: String) -> Void)?
  /// runs once label edits reached Gmail, so its labels are read again.
  @ObservationIgnored var onLabelsSent: (() -> Void)?
  /// runs once filter edits reached Gmail, so its filters are read again.
  @ObservationIgnored var onFiltersSent: (() -> Void)?

  @ObservationIgnored private let backend: any MailBackend
  @ObservationIgnored private let store: QueueStore
  @ObservationIgnored private var loading: Task<Void, Never>?
  @ObservationIgnored private var saving: Task<Void, Never>?
  @ObservationIgnored private var flushRun: Task<Bool, Never>?
  @ObservationIgnored private var flushAgain = false
  @ObservationIgnored private var closed = false
  // most threads a queued labeling of matching mail changes, as Android's.
  private static let maxMatched = 500

  /// a queue sending through `backend`, kept in `store`.
  init(backend: any MailBackend, store: QueueStore) {
    self.backend = backend
    self.store = store
    loading = Task { [weak self] in
      let kept = await store.load()
      guard let self else { return }
      // changes made before the kept queue was read go after it.
      let early = changes.map { change in
        NewLabelChange(
          threadId: change.threadId, add: change.add, remove: change.remove,
          fromNotification: change.fromNotification)
      }
      changes = OfflineQueue.enqueueAll(kept.changes, early)
      accountChanges = AccountQueue.joinAccountQueues(
        stored: kept.accountChanges, early: accountChanges)
      onLoaded?()
    }
  }

  /// wait until the kept queue is read.
  func ready() async {
    await loading?.value
  }

  /// how many changes haven't reached Gmail, for the sign-out question.
  var unsynced: Int { AccountQueue.unsyncedChanges(changes, accountQueue: accountChanges) }

  /// queue thread changes, then send them once kept; returns the keeping, which a change made
  /// from a notification waits for.
  @discardableResult
  func add(_ new: [NewLabelChange]) -> Task<Void, Never> {
    changes = OfflineQueue.enqueueAll(changes, new)
    let kept = persist()
    Task {
      await kept.value
      _ = await flush()
    }
    return kept
  }

  /// queue a label or filter edit, then send it once kept.
  func addAccount(_ change: AccountChangeBody) {
    accountChanges = AccountQueue.enqueueAccount(accountChanges, change)
    let kept = persist()
    Task {
      await kept.value
      _ = await flush()
    }
  }

  /// stop keeping the queue, as the session ends: saves queued before still finish
  /// (``saved()``), and what is kept then stays.
  func close() {
    closed = true
  }

  /// wait until every save queued so far is written.
  func saved() async {
    await saving?.value
  }

  // keeps the queue as it then stands, after the kept one was read and every earlier write;
  // nothing once closed.
  private func persist() -> Task<Void, Never> {
    guard !closed else { return Task {} }
    let previous = saving
    let task = Task {
      await previous?.value
      await loading?.value
      await store.save(QueuedWork(changes: changes, accountChanges: accountChanges))
    }
    saving = task
    return task
  }

  /// send everything queued; returns whether nothing is left.
  func flush() async -> Bool {
    guard !closed else { return false }
    if let flushRun {
      flushAgain = true
      return await flushRun.value
    }
    let run = Task { await flushAll() }
    flushRun = run
    return await run.value
  }

  private func flushAll() async -> Bool {
    await ready()
    var sent: Bool
    repeat {
      flushAgain = false
      var labelsSent: Bool
      var accountSent: Bool
      repeat {
        accountSent = await flushAccount()
        labelsSent = await flushLabels()
      } while accountSent && !accountChanges.isEmpty && !closed
      sent = labelsSent && accountChanges.isEmpty
    } while sent && flushAgain && !closed
    flushRun = nil
    return sent
  }

  private func sendable() -> [LabelChange] {
    AccountQueue.sendableChanges(changes)
  }

  // sends queued thread changes, those queued meanwhile too, until none is left or one has to
  // wait; returns whether the queue emptied.
  private func flushLabels() async -> Bool {
    let drained = await OfflineQueue.replay(
      queue: { await self.sendable() }, send: { change in await self.send(change) })
    return drained && changes.isEmpty
  }

  private func send(_ change: LabelChange) async -> ReplayAnswer {
    // signed out meanwhile: the rest waits for the account's next session.
    if closed { return .later }
    var refusal: Error?
    if !change.add.isEmpty || !change.remove.isEmpty {
      do {
        try await backend.modify(threadId: change.threadId, add: change.add, remove: change.remove)
      } catch {
        if GmailErrors.retryLater(error) {
          onPending?()
          return .later
        }
        refusal = error
      }
    }
    let sent = changes.filter { entry in
      entry.threadId == change.threadId && entry.seq <= change.seq
    }
    let sentIds = Set(sent.map(\.id))
    changes.removeAll { sentIds.contains($0.id) }
    _ = persist()
    if let refusal {
      onRefused?(change.threadId, sent.contains(where: \.fromNotification), refusal)
    }
    return .settled
  }

  // sends label and filter edits in order, those queued meanwhile too; returns whether none is
  // left rather than one having to wait.
  private func flushAccount() async -> Bool {
    var labelsSent = false
    var filtersSent = false
    defer {
      if labelsSent { onLabelsSent?() }
      if filtersSent { onFiltersSent?() }
    }
    while let change = AccountQueue.nextAccountChange(accountChanges) {
      if closed { return false }
      do {
        try await send(change)
      } catch {
        if closed { return false }
        if GmailErrors.retryLater(error) {
          onPending?()
          return false
        }
        refused(change)
        onNotice?("Couldn't \(Self.what(change.body)). Gmail said: \(Self.said(error))")
      }
      switch change.body {
      case .createLabel, .patchLabel: labelsSent = true
      case .createFilter, .deleteFilter: filtersSent = true
      case .labelMatching: break
      }
    }
    return true
  }

  // drops a change Gmail refused for good, with what depended on it; a label it was to make
  // leaves the thread changes naming it.
  private func refused(_ change: AccountChange) {
    accountChanges = AccountQueue.changeRefused(accountChanges, seq: change.seq)
    switch change.body {
    case .createLabel(let labelId, _, _):
      changes = AccountQueue.relabelChanges(changes, from: labelId, to: nil)
      onMakeRefused?(labelId)
    case .createFilter(let filterId, _, _, _):
      onMakeRefused?(filterId)
    default:
      break
    }
    _ = persist()
  }

  // sends one edit and takes it off the queue; throws what Gmail or the network answered.
  private func send(_ change: AccountChange) async throws {
    if closed { throw CancellationError() }
    switch change.body {
    case .createFilter(let filterId, let criteria, let action, let replacing):
      let made: String
      do {
        made =
          try await backend.createFilter(GmailFilter(criteria: criteria, action: action))
          ?? filterId
      } catch let error as GoogleAPIError
        where replacing != nil && error.status == 400
        && error.message.localizedCaseInsensitiveContains("exists")
      {
        // saving an edit that changed nothing: Gmail refuses the duplicate, and the old one stands.
        made = replacing ?? filterId
      }
      accountChanges = AccountQueue.filterMade(accountChanges, seq: change.seq, gmailId: made)
      onFilterMade?(filterId, made)
    case .labelMatching(let query, let add, let remove):
      let found = try await backend.threadIds(matching: query, limit: Self.maxMatched)
      accountChanges = AccountQueue.changeSent(accountChanges, seq: change.seq)
      onMatched?(found.ids, add, remove)
    case .createLabel(let labelId, let name, let color):
      let made = try await backend.createLabel(name: name, color: color)
      // told first, so the label shows under Gmail's id before the queue stops showing it.
      onLabelMade?(labelId, made)
      accountChanges = AccountQueue.labelMade(accountChanges, seq: change.seq, gmailId: made)
      changes = AccountQueue.relabelChanges(changes, from: labelId, to: made)
    case .patchLabel(let labelId, let name, let color):
      try await backend.updateLabel(id: labelId, name: name, color: color)
      accountChanges = AccountQueue.changeSent(accountChanges, seq: change.seq)
    case .deleteFilter(let filterId):
      try await backend.deleteFilter(id: filterId)
      accountChanges = AccountQueue.changeSent(accountChanges, seq: change.seq)
    }
    _ = persist()
  }

  private static func what(_ change: AccountChangeBody) -> String {
    switch change {
    case .createLabel(_, let name, _): "make the label “\(name)”"
    case .patchLabel: "change a label"
    case .createFilter: "save a filter"
    case .deleteFilter: "delete a filter"
    case .labelMatching: "label the mail a filter matches"
    }
  }

  /// gmail's words for a refusal.
  static func said(_ error: Error) -> String {
    (error as? GoogleAPIError)?.message ?? "error"
  }
}

// a row as InboxCore's `QueuedRows` reads it.
private struct QueuedSummary: QueuedRow {
  var summary: ThreadSummary

  var id: String { summary.id }

  var labelIds: [String] {
    get { summary.labelIds.sorted() }
    set { summary.labelIds = Set(newValue) }
  }

  var unread: Bool {
    get { summary.unread }
    set {
      if newValue {
        summary.labelIds.insert(SystemLabel.unread)
      } else {
        summary.labelIds.remove(SystemLabel.unread)
      }
    }
  }
}

extension ChangeQueue {
  /// `summary` with the changes still queued for its thread laid over it
  /// (`QueuedRows.withQueued`), so a fresh copy from Gmail or the device doesn't undo them on
  /// screen.
  func withQueued(_ summary: ThreadSummary) -> ThreadSummary {
    QueuedRows.withQueued(QueuedSummary(summary: summary), queue: changes).summary
  }
}
