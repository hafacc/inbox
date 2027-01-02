import Foundation
import InboxCore

/// todos edited in place, as Android's `TodoStore` and `MailState` have it: one todo's text is
/// open at a time (`editingTodoId`); typing is shown at once and saved once it pauses, a new todo
/// is saved once it has text and goes if left empty, and closing the editor ends the edit
/// (`TodoTyping.todoEditEnded`), which deletes a todo cleared out, with undo.
extension MailModel {
  /// how long typing pauses before it is saved.
  static let todoSaveDelay = Duration.milliseconds(400)
  /// how long a todo opened from its reminder stays highlighted.
  static let todoHighlightTime = Duration.seconds(2)
  /// how long opening a todo from its reminder waits for the todos to load.
  static let todoOpenWait = Duration.seconds(10)

  /// the todos as the lists show them: the stored ones with typing not saved yet laid over, and
  /// a new one being written.
  var shownTodos: [Todo] {
    let typed = TodoTyping.withTyping(account.todos, typing: todoTyping, now: Date().epochMs)
    if let freshTodo { return [freshTodo] + typed } else { return typed }
  }

  /// the todos as the lists place them: ``shownTodos`` with the one being edited held where it
  /// was (`TodoList.heldInPlace`), so typing doesn't move its row; it takes its new place once
  /// the edit ends.
  var placedTodos: [Todo] {
    let todos = shownTodos
    let live = editingTodoId.flatMap { id in todos.first { $0.id == id } }
    let holding: Todo?
    if let live, let held = heldTodo, let before = heldTodoBefore, held.id == live.id {
      holding = live == before ? held : TodoList.heldInPlace(held, previous: before, live: live)
    } else {
      holding = live
    }
    heldTodo = holding
    heldTodoBefore = live
    if let holding {
      return todos.map { $0.id == holding.id ? holding : $0 }
    } else {
      return todos
    }
  }

  /// the email todos as the lists show them, by thread id: with typing not saved yet, and a new
  /// one being written.
  var shownEmailTodos: [String: EmailTodo] {
    var shown = account.emailTodos
    for (threadId, todo) in shown {
      if let text = todoTyping[todo.id] {
        shown[threadId] = LinkedTodos.withEmailTodoText(todo, text: text)
      }
    }
    if let freshEmailTodo { shown[freshEmailTodo.threadId] = freshEmailTodo }
    return shown
  }

  /// the tags in use in every todo's text and when each was last used, for completing one.
  var todoTagUses: TagUses {
    Tags.tagUses(
      account.todos.map { todo in TaggedText(text: todo.text, modifiedAt: todo.modifiedAt) }
        + account.emailTodos.values.map { todo in
          TaggedText(text: todo.text, modifiedAt: todo.modifiedAt)
        })
  }

  /// the tags the user's labels offer as a `#tag` is typed.
  var labelTagNames: [String] { labelTags.keys.sorted() }

  /// the known tags to offer for the tag `prefix` typed into `text`.
  func suggestTags(text: String, prefix: String) -> [String] {
    Tags.suggestTags(
      todoTagUses, ownText: text, prefix: prefix, offered: labelTagNames,
      recent: account.tagUses)
  }

  /// records that the user typed or applied the tags or labels `names` now, for ranking tag
  /// suggestions, as Android's `TagRecordStore.use`.
  func recordTagUse(_ names: [String]) {
    let change = Tags.recordTags(account.tagUses, names: names)
    guard !change.set.isEmpty else { return }
    let now = Date().epochMs
    account.tagUses = Tags.withTagRecord(account.tagUses, change: change, now: now)
    Task { [backend] in try? await backend.saveTagUses(change, at: now) }
  }

  /// the shown text of a todo of either kind, by its id; nil when it is gone.
  func shownTodoText(_ id: String) -> String? {
    if freshTodo?.id == id { return freshTodo?.text }
    if freshEmailTodo?.id == id { return freshEmailTodo?.text }
    let stored =
      account.todos.first { $0.id == id }?.text
      ?? account.emailTodos.values.first { $0.id == id }?.text
    return stored.map { todoTyping[id] ?? $0 }
  }

  /// open a todo's text to edit, its own or an email's (by the email todo's id).
  func startEditingTodo(_ id: String) { setEditingTodo(id) }

  /// the todo's editor closed: its edit ends.
  func finishTodoEdit(_ id: String) {
    if editingTodoId == id { setEditingTodo(nil) }
  }

  /// edit the text of todo `id`, or stop editing with nil.
  ///
  /// the one open before ends its edit here, the one place every way of leaving it comes to: its
  /// text is saved and, when changed, its time stamped once, so the row moves only now; cleared
  /// out, it is deleted with undo, and a new one left empty goes.
  func setEditingTodo(_ id: String?) {
    let previous = editingTodoId
    guard previous != id else { return }
    let start = todoEditStart
    let isNew = id != nil && (id == freshTodo?.id || id == freshEmailTodo?.id)
    todoEditStart = id.map { (id: $0, text: isNew ? nil : shownTodoText($0)) }
    editingTodoId = id
    if let previous {
      endTodoEdit(previous, startText: start?.id == previous ? start?.text : nil)
    }
  }

  /// new text for the todo being edited: saved once typing pauses, a new todo as soon as it has
  /// text.
  func editTodoText(_ id: String, _ text: String) {
    let blank = Self.isBlank(text)
    if var fresh = freshTodo, fresh.id == id {
      fresh.text = text
      if blank {
        freshTodo = fresh
      } else {
        freshTodo = nil
        saveTodo(fresh)
      }
      return
    }
    if var fresh = freshEmailTodo, fresh.id == id {
      fresh.text = text
      if blank {
        freshEmailTodo = fresh
      } else {
        freshEmailTodo = nil
        saveEmailTodo(fresh)
      }
      return
    }
    guard let existing = shownTodoText(id), existing != text else { return }
    todoTyping[id] = text
    todoSaveTimers[id]?.cancel()
    todoSaveTimers[id] = Task { [weak self] in
      try? await Task.sleep(for: Self.todoSaveDelay)
      guard !Task.isCancelled else { return }
      self?.todoSaveTimers[id] = nil
      self?.flushTodoTyping(id)
    }
  }

  /// save typing not saved yet: one todo's, or everyone's.
  ///
  /// blank text is never saved.
  func flushTodoTyping(_ id: String? = nil) {
    let ids = id.map { [$0] } ?? Array(todoTyping.keys)
    for id in ids {
      guard let text = todoTyping[id], !Self.isBlank(text) else { continue }
      let own = account.todos.first { $0.id == id }
      let email = account.emailTodos.values.first { $0.id == id }
      cancelTodoSave(id)
      if let own {
        saveTodo(TodoRules.withText(own, text: text, now: Date().epochMs))
      } else if let email {
        saveEmailTodo(LinkedTodos.withEmailTodoText(email, text: text))
      }
    }
  }

  /// open a new, empty todo to edit where it will live.
  ///
  /// that is the top of the inbox's list (or the Todos view's), the view switching to the inbox
  /// from any other. It is saved once it has text, and gone if left empty.
  func newTodo() {
    guard account.settings.showTodos else { return }
    if view != .inbox && view != .todos { show(.inbox) }
    undo = nil
    let id = startNewTodo()
    revealTodoId = id
  }

  /// whether the todo `id` is open to edit as one made new for this edit, not one opened to change.
  func writingNewTodo(_ id: String) -> Bool {
    editingTodoId == id && todoEditStart?.id == id && todoEditStart?.text == nil
  }

  /// whether Return in the todo `id`, once it has text, starts the next one above it: only while
  /// writing new ones (from New todo, or from Return in the one before), not on one opened to
  /// change, done, snoozed or on an email, and only where the next one shows, the inbox and the
  /// Todos view, not search over them.
  func startsTodoAbove(_ id: String) -> Bool {
    if let todo = shownTodos.first(where: { $0.id == id }) {
      writingNewTodo(id)
        && TodoRules.matchesFilter(todo, .active, now: Date().epochMs)
        && !searchOpen && (view == .inbox || view == .todos)
    } else {
      false
    }
  }

  /// return in a todo with text: a new todo just above it, open to edit.
  ///
  /// false when it can't have one there (an existing todo opened to change, among others), so
  /// Return only ends the editing.
  func newTodoAbove(_ id: String) -> Bool {
    guard startsTodoAbove(id) else { return false }
    // its edit ends first, so the new one goes above where the edit leaves it.
    finishTodoEdit(id)
    guard let todo = todo(id) else { return false }
    let newId = Self.newTodoId()
    let position = TodoPosition.positionAbove(TodoRules.activeKey(todo), id: newId)
    revealTodoId = startNewTodo(position: position, pinned: todo.pinned, id: newId)
    return true
  }

  /// open an email's todo to edit; an email without one gets a new one, saved once it has text.
  func startEmailTodo(_ threadId: String) {
    guard account.settings.showTodos else { return }
    flushTodoTyping()
    setEditingTodo(nil)
    let edit = LinkedTodos.emailTodoToEdit(
      account.emailTodos, threadIds: threadsOf(threadId), now: Date().epochMs)
    if edit.fresh { freshEmailTodo = edit.todo }
    setEditingTodo(edit.todo.id)
  }

  /// show a todo from its reminder: the Todos view, scrolled to it and highlighted for a moment,
  /// once the todos have loaded; nothing more when it is done or gone.
  func openTodo(_ id: String) async {
    show(.todos)
    let clock = ContinuousClock()
    let deadline = clock.now + Self.todoOpenWait
    while !account.todosLoaded && clock.now < deadline {
      try? await Task.sleep(for: .milliseconds(200))
    }
    guard let todo = todo(id), !todo.done else { return }
    revealTodoId = id
    highlightTodoId = id
    try? await Task.sleep(for: Self.todoHighlightTime)
    if highlightTodoId == id { highlightTodoId = nil }
  }

  // shows a new empty todo and opens it to edit: at `position` (else the top of Active), pinned
  // when asked. Returns its id.
  private func startNewTodo(
    position: String? = nil, pinned: Bool = false, id: String = MailModel.newTodoId()
  ) -> String {
    flushTodoTyping()
    setEditingTodo(nil)
    var todo = TodoRules.newTodo(id: id, text: "", now: Date().epochMs)
    todo.position = position
    todo.pinned = pinned
    freshTodo = todo
    setEditingTodo(id)
    return id
  }

  private func endTodoEdit(_ id: String, startText: String?) {
    if freshTodo?.id == id {
      freshTodo = nil
      return
    }
    if freshEmailTodo?.id == id {
      freshEmailTodo = nil
      return
    }
    guard let text = shownTodoText(id) else {
      // deleted elsewhere since: the typing is dropped, not saved over its tombstone.
      return cancelTodoSave(id)
    }
    let own = account.todos.first { $0.id == id }
    let email = account.emailTodos.values.first { $0.id == id }
    let savedText = own?.text ?? email?.text ?? ""
    if Self.isBlank(text) {
      cancelTodoSave(id)
      if Self.isBlank(savedText) {
        if let own { saveTodo(TodoRules.withDeleted(own, now: Date().epochMs)) }
        if let email { saveEmailTodo(LinkedTodos.withEmailTodoDeleted(email, now: Date().epochMs)) }
      } else if own != nil {
        deleteTodo(id)
      } else if let email {
        deleteEmailTodo(email.threadId)
      }
      return
    }
    let typed = todoTyping[id] != nil
    let nowMs = Date().epochMs
    cancelTodoSave(id)
    let gained = Tags.gainedTags(startText ?? "", text)
    if !gained.isEmpty { recordTagUse(gained) }
    if let own {
      let shown = TodoRules.withText(own, text: text, now: nowMs)
      let ended = TodoTyping.todoEditEnded(shown, startText: startText, now: nowMs)
      if ended != own || typed { saveTodo(ended) }
    } else if let email {
      let shown = LinkedTodos.withEmailTodoText(email, text: text)
      let ended = LinkedTodos.emailTodoEditEnded(shown, startText: startText, now: nowMs)
      if ended != email || typed { saveEmailTodo(ended) }
    }
  }

  private func cancelTodoSave(_ id: String) {
    todoSaveTimers[id]?.cancel()
    todoSaveTimers[id] = nil
    todoTyping[id] = nil
  }

  private static func isBlank(_ text: String) -> Bool {
    text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }
}
