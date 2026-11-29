import Foundation
import InboxCore

/// labels and filters, as Android's `MailState`: each edit shows at once and waits in the queue
/// for Gmail (`AccountQueue`), sent before the thread changes that may name it.
extension MailModel {
  /// the user's labels as InboxCore's label-name rules read them.
  var namedLabels: [NamedLabel] {
    labels.map { label in
      NamedLabel(id: label.id, name: label.name, type: label.isSystem ? "system" : "user")
    }
  }

  /// user labels and Gmail's categories, in list order: Settings › Labels.
  var listLabels: [MailLabel] { LabelNames.sortLabels(labels, name: \.name) }

  /// the tags of the todos a label could bundle that name no label yet.
  ///
  /// only the user's own todos not done count; this is Settings › Labels' Make label list. None
  /// while todos are hidden, or before Gmail's labels have loaded, when every tag would look
  /// unlabeled.
  var unlabeledTags: [UnlabeledTag] {
    if account.settings.showTodos, labelsLoaded {
      LabelTagRules.unlabeledTags(
        account.todos.filter { !$0.done }.map(\.text),
        labels: labels.map { label in
          TagLabel(id: label.id, name: label.name, type: label.isSystem ? "system" : "user")
        })
    } else {
      []
    }
  }

  /// make a label by its full name (`LabelNames.nestedName`) and return its id.
  ///
  /// it takes `color` when given. It shows at once under a local id, which threads and filters can
  /// use right away, and is made in Gmail when online.
  @discardableResult
  func createLabel(_ fullName: String, color: LabelColorInput? = nil) -> String {
    let labelId = AccountQueue.newLocalId()
    queue.addAccount(
      .createLabel(
        labelId: labelId, name: fullName.trimmingCharacters(in: .whitespaces), color: color))
    return labelId
  }

  /// rename (or move, by changing the path) a label.
  ///
  /// labels nested under it move with it, and todos' tags naming them follow. Shown at once, sent
  /// when online.
  func renameLabel(_ id: String, to newName: String) {
    guard let label = label(id) else { return }
    let name = newName.trimmingCharacters(in: .whitespaces)
    let moves = LabelNames.renames(namedLabels, id: id, newName: name)
    if moves.isEmpty { return }
    for move in moves {
      for gmailId in gmailIds([move.id]) {
        queue.addAccount(.patchLabel(labelId: gmailId, name: move.name, color: nil))
      }
    }
    // the todos' tags naming it, and labels nested under it, follow.
    if !label.isSystem {
      setPendingRetags(pendingRetags() + [TagRename(from: label.name, to: name)])
      runRetags()
    }
  }

  /// where the label renames the todos' tags haven't followed yet are kept, so they survive the
  /// app closing while offline.
  static let pendingRetagsKey = "pendingRetags"

  /// drop the renames kept for an account other than `email`, as Android drops another
  /// account's unsent work at sign-in.
  static func dropPendingRetags(keeping email: String) {
    guard let data = UserDefaults.standard.data(forKey: pendingRetagsKey),
      let kept = try? JSONDecoder().decode(PendingRetags.self, from: data), kept.account != email
    else { return }
    UserDefaults.standard.removeObject(forKey: pendingRetagsKey)
  }

  // the renames not yet carried through, for this account.
  private func pendingRetags() -> [TagRename] {
    guard let data = UserDefaults.standard.data(forKey: Self.pendingRetagsKey),
      let kept = try? JSONDecoder().decode(PendingRetags.self, from: data),
      kept.account == email
    else { return [] }
    return kept.renames
  }

  private func setPendingRetags(_ renames: [TagRename]) {
    if renames.isEmpty {
      UserDefaults.standard.removeObject(forKey: Self.pendingRetagsKey)
    } else if let data = try? JSONEncoder().encode(
      PendingRetags(account: email, renames: renames))
    {
      UserDefaults.standard.set(data, forKey: Self.pendingRetagsKey)
    }
  }

  /// carry the todos' tags through the label renames still pending, in order, as Android's
  /// `runRetags`; one that fails (offline, say) stops the run, which the next start or reload
  /// takes up again.
  func runRetags() {
    guard retagRun == nil, !ended else { return }
    retagRun = Task { [weak self] in
      while !Task.isCancelled, let self, let next = self.pendingRetags().first {
        do {
          try await self.retag(from: next.from, to: next.to)
        } catch {
          break
        }
        // stopped by sign-out: the rename stays for the account's next sign-in.
        guard !Task.isCancelled else { return }
        // renames added meanwhile go after it, so it is still the head; a later identical
        // rename stays.
        var rest = self.pendingRetags()
        if rest.first == next { rest.removeFirst() }
        self.setPendingRetags(rest)
      }
      guard !Task.isCancelled else { return }
      self?.retagRun = nil
    }
  }

  // rewrites every todo's tags naming label `oldName` (and those nested under it) to name
  // `newName`, typing not yet saved included, as Android's `TodoStore.retag`. With todos off or
  // not loaded yet, they are read from the server first, as the device's copy may miss some.
  private func retag(from oldName: String, to newName: String) async throws {
    func renamed(_ text: String) -> String? {
      let changed = LabelTagRules.renameTags(text, oldName: oldName, newName: newName)
      return changed == text ? nil : changed
    }
    let (todos, emailTodos) =
      account.settings.showTodos && account.todosLoaded
      ? (account.todos, Array(account.emailTodos.values))
      : try await backend.serverTodos()
    try Task.checkCancellation()
    for (id, typed) in todoTyping {
      if let text = renamed(typed) { todoTyping[id] = text }
    }
    for todo in todos {
      if let text = renamed(todo.text) {
        var retagged = todo
        retagged.text = text
        saveTodo(retagged)
      }
    }
    for todo in emailTodos {
      if let text = renamed(todo.text) {
        var retagged = todo
        retagged.text = text
        saveEmailTodo(retagged)
      }
    }
  }

  /// set a label's colors (one of Gmail's palette), shown at once and sent when online.
  func colorLabel(_ id: String, color: LabelColorInput) {
    for gmailId in gmailIds([id]) {
      queue.addAccount(.patchLabel(labelId: gmailId, name: nil, color: color))
    }
  }

  /// change a label's stored settings (`sidebar`, `bundle`, or `icon`: an icon id or
  /// `LabelPrefsRules.noIcon`), shown at once and kept in `labelPrefs`.
  func setLabelPrefs(_ labelId: String, _ patch: [String: JSONValue]) {
    var fields: [String: JSONValue] = [:]
    if case .object(let stored) = account.labelPrefs[labelId] { fields = stored }
    fields.merge(patch) { _, new in new }
    account.labelPrefs[labelId] = .object(fields)
    relabel()
    Task { [backend] in try? await backend.saveLabelPrefs(labelId: labelId, patch: patch) }
  }

  /// gmail's filters as the device shows them, edits waiting included; nil until read.
  var filters: [GmailFilter]? {
    gmailFilters.map { AccountQueue.filtersWithPending($0, queue: queue.accountChanges) }
  }

  /// save the filter `editor` describes, shown at once and sent when online.
  ///
  /// it takes the place of the filter `replacing` when given (Gmail has no edit, so the old one is
  /// deleted once the new one is made). With `applyToExisting` the mail it matches now gets what it
  /// does (`Filters.labelChanges`): every match, when the queue reaches it.
  func saveFilter(_ editor: FilterEditor, applyToExisting: Bool, replacing: String? = nil) {
    let filter = Filters.editorToFilter(editor)
    let asked = filter.action ?? GmailFilterAction()
    let action = GmailFilterAction(
      addLabelIds: asked.addLabelIds.map(gmailIds),
      removeLabelIds: asked.removeLabelIds.map(gmailIds),
      forward: asked.forward)
    queue.addAccount(
      .createFilter(
        filterId: AccountQueue.newLocalId(), criteria: filter.criteria ?? GmailFilterCriteria(),
        action: action, replacing: replacing.flatMap { gmailIds([$0]).first }))
    let changes = Filters.labelChanges(editor.actions)
    if applyToExisting, !changes.add.isEmpty || !changes.remove.isEmpty {
      queue.addAccount(
        .labelMatching(
          query: Filters.conditionsToSearch(editor.conditions), add: gmailIds(changes.add),
          remove: gmailIds(changes.remove)))
    }
  }

  /// delete a filter: gone at once, deleted in Gmail when online.
  func deleteFilter(_ id: String) {
    guard let gmailId = gmailIds([id]).first else { return }
    queue.addAccount(.deleteFilter(filterId: gmailId))
  }
}

/// a label rename the todos' tags are to follow.
struct TagRename: Codable, Equatable {
  /// the label's old name.
  var from: String
  /// its new name.
  var to: String
}

// the renames pending, with the account they are for.
private struct PendingRetags: Codable {
  var account: String
  var renames: [TagRename]
}
