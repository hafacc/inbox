import InboxCore
import SwiftUI

/// the editor for a new or edited Gmail filter, as Android's `FilterEditorScreen`.
///
/// It shows groups of conditions (or Gmail search text when they don't fit rows), the search they
/// make, what the filter does, a count of the conversations it matches now with Show to search for
/// them, and whether it also applies to them. Leaving (Back on a page, Close on a sheet) keeps a
/// changed filter, as Save does, while it matches something and does something
/// (`Filters.filterIsWhole`); Show leaves without saving.
struct FilterEditorScreen: View {
  /// the session's mail.
  var model: MailModel
  /// the filter it starts from.
  var start: FilterEditor
  /// the Gmail filter it edits, which saving replaces; nil for a new one.
  var filter: GmailFilter?
  /// runs a search for the mail the filter matches, as Show does.
  var onShow: (String) -> Void
  /// whether it is pushed as a page with Back, as from Settings › Filters, rather than a sheet.
  var asPage: Bool
  @State private var conditions: FilterConditions
  @State private var actions: FilterActions
  @State private var preview: String?
  @State private var applyExisting = true
  @State private var forwarding: [String] = []
  @State private var finished = false
  @Environment(\.paper) private var paper
  @Environment(\.dismiss) private var dismiss

  /// an editor starting from `start`, replacing `filter` when given.
  ///
  /// Show hands its search to `onShow`. `asPage` pushes it with Back instead of a sheet with Close.
  init(
    model: MailModel, start: FilterEditor, filter: GmailFilter? = nil, asPage: Bool = false,
    onShow: @escaping (String) -> Void
  ) {
    self.model = model
    self.start = start
    self.filter = filter
    self.asPage = asPage
    self.onShow = onShow
    _conditions = State(initialValue: start.conditions)
    _actions = State(initialValue: start.actions)
  }

  /// the editor a thread's Filter mail like this opens: mail from `email`, skipping the inbox.
  static func senderFilter(_ email: String) -> FilterEditor {
    FilterEditor(
      conditions: .rows([
        ConditionGroup(
          match: .matchAll, rows: [FilterRow(field: .from, operator: .contains, value: email)])
      ]),
      actions: FilterActions(archive: true))
  }

  /// the editor a new filter opens with: one empty From row, doing nothing yet.
  static let blank = FilterEditor(
    conditions: .rows([ConditionGroup(match: .matchAll, rows: [newRow()])]),
    actions: Filters.noActions)

  private static let fieldNames: [(FilterField, String)] = [
    (.from, "From"), (.to, "To"), (.subject, "Subject"), (.hasWords, "Has the words"),
    (.doesNotHave, "Doesn't have"), (.size, "Size"), (.hasAttachment, "Has attachment"),
  ]

  private static let matchNames: [(ConditionMatch, String)] = [
    (.matchAll, "All of these"), (.matchAny, "Any of these"), (.matchNone, "None of these"),
  ]

  private static func newRow(_ field: FilterField = .from) -> FilterRow {
    switch field {
    case .size: FilterRow(field: field, operator: .larger, value: "")
    case .hasAttachment: FilterRow(field: field, operator: .isTrue, value: "")
    default: FilterRow(field: field, operator: .contains, value: "")
    }
  }

  private var query: String { Filters.conditionsToSearch(conditions) }

  private var whole: Bool {
    Filters.filterIsWhole(FilterEditor(conditions: conditions, actions: actions))
  }

  var body: some View {
    if asPage {
      // back is the system's, so a swipe back works too; leaving saves as Close does.
      form.onDisappear { if !finished { keepIfChanged() } }
    } else {
      NavigationStack {
        form.toolbar {
          ToolbarItem(placement: .cancellationAction) {
            Button(role: .close, action: leave)
          }
        }
      }
      .interactiveDismissDisabled()
    }
  }

  private var form: some View {
    Form {
      matchSection
      Section {
        Text(query.isEmpty ? "Add a condition" : query)
          .font(.system(.body, design: .monospaced))
          .foregroundStyle(query.isEmpty ? paper.faint : paper.text)
      } header: {
        Text("Gmail search")
      }
      .listRowBackground(paper.muted)
      actionsSection
      Section {
        HStack {
          Text(matchesText).foregroundStyle(paper.textSecondary)
          Spacer(minLength: 8)
          if !query.trimmingCharacters(in: .whitespaces).isEmpty {
            Button("Show") {
              finished = true
              dismiss()
              onShow(query)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(paper.accent)
          }
        }
        Toggle(applyExistingText, isOn: $applyExisting)
      }
      .listRowBackground(paper.card)
    }
    .scrollContentBackground(.hidden)
    .background(paper.page)
    .navigationTitle(filter == nil ? "New filter" : "Edit filter")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .confirmationAction) {
        Button("Save", action: save).disabled(!whole)
      }
    }
    .task(id: query) {
      preview = nil
      try? await Task.sleep(for: .milliseconds(600))
      guard !Task.isCancelled else { return }
      preview = await model.filterMatchCount(query)
    }
    .task { forwarding = await model.backend.forwardingAddresses() }
  }

  @ViewBuilder
  private var matchSection: some View {
    switch conditions {
    case .raw(let text):
      Section {
        // above the box, as Android's.
        Text("This filter doesn't fit into rows, so it is edited as Gmail search text.")
          .font(.footnote)
          .foregroundStyle(paper.textSecondary)
        TextField(
          "Gmail search",
          text: Binding(get: { text }, set: { conditions = .raw($0) }), axis: .vertical
        )
        .font(.system(.body, design: .monospaced))
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
      } header: {
        Text("Match")
      }
      .listRowBackground(paper.card)
    case .rows(let groups):
      ForEach(Array(groups.enumerated()), id: \.offset) { index, group in
        Section {
          groupRows(group, index: index, groups: groups)
        } header: {
          if index == 0 { Text("Match") }
        }
        .listRowBackground(paper.card)
      }
      Section {
        Button("Add group") {
          conditions = .rows(
            groups + [ConditionGroup(match: .matchAny, rows: [Self.newRow(.subject)])])
        }
        Button("Edit as text") { conditions = .raw(query) }
          .foregroundStyle(paper.textSecondary)
      }
      .listRowBackground(paper.card)
    }
  }

  @ViewBuilder
  private func groupRows(_ group: ConditionGroup, index: Int, groups: [ConditionGroup])
    -> some View
  {
    let setGroup = { (changed: ConditionGroup) in
      var next = groups
      next[index] = changed
      conditions = .rows(next)
    }
    HStack {
      Picker(
        "Match",
        selection: Binding(
          get: { group.match }, set: { setGroup(ConditionGroup(match: $0, rows: group.rows)) })
      ) {
        ForEach(Self.matchNames, id: \.0) { match, name in Text(name).tag(match) }
      }
      .labelsHidden()
      Spacer()
      if groups.count > 1 {
        Button {
          conditions = .rows(groups.enumerated().filter { $0.offset != index }.map(\.element))
        } label: {
          Image(systemName: "xmark").foregroundStyle(paper.textSecondary)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("Remove group")
      }
    }
    ForEach(Array(group.rows.enumerated()), id: \.offset) { rowIndex, row in
      conditionRow(row) { changed in
        var rows = group.rows
        rows[rowIndex] = changed
        setGroup(ConditionGroup(match: group.match, rows: rows))
      } remove: {
        group.rows.count > 1
          ? {
            setGroup(
              ConditionGroup(
                match: group.match,
                rows: group.rows.enumerated().filter { $0.offset != rowIndex }.map(\.element)))
          } : nil
      }
    }
    Button("Add condition") {
      setGroup(
        ConditionGroup(
          match: group.match, rows: group.rows + [Self.newRow(group.rows.last?.field ?? .from)]))
    }
  }

  @ViewBuilder
  private func conditionRow(
    _ row: FilterRow, change: @escaping (FilterRow) -> Void, remove: () -> (() -> Void)?
  ) -> some View {
    let removeRow = remove()
    VStack(alignment: .leading, spacing: 4) {
      HStack(spacing: 8) {
        Picker(
          "Field",
          selection: Binding(
            get: { row.field },
            set: { field in
              let fresh = Self.newRow(field)
              change(
                FilterRow(
                  field: field, operator: fresh.operator,
                  value: field == .hasAttachment ? "" : row.value))
            })
        ) {
          ForEach(Self.fieldNames, id: \.0) { field, name in Text(name).tag(field) }
        }
        .labelsHidden()
        .fixedSize()
        switch row.field {
        case .hasAttachment:
          Text("yes").foregroundStyle(paper.textSecondary)
          Spacer()
        case .size:
          Picker(
            "Size",
            selection: Binding(
              get: { row.operator },
              set: { change(FilterRow(field: row.field, operator: $0, value: row.value)) })
          ) {
            Text("larger than").tag(FilterRowOperator.larger)
            Text("smaller than").tag(FilterRowOperator.smaller)
          }
          .labelsHidden()
          .fixedSize()
          valueField(row, placeholder: "5MB", change: change)
        default:
          valueField(row, placeholder: "contains", change: change)
        }
        if let removeRow {
          Button(action: removeRow) {
            Image(systemName: "xmark").font(.system(size: 13)).foregroundStyle(paper.faint)
          }
          .buttonStyle(.borderless)
          .accessibilityLabel("Remove condition")
        }
      }
      if let error = Filters.rowError(row), !row.value.isEmpty {
        Text(error).font(.footnote).foregroundStyle(paper.snooze)
      }
    }
  }

  private func valueField(
    _ row: FilterRow, placeholder: String, change: @escaping (FilterRow) -> Void
  ) -> some View {
    TextField(
      placeholder,
      text: Binding(
        get: { row.value },
        set: { change(FilterRow(field: row.field, operator: row.operator, value: $0)) })
    )
    .textInputAutocapitalization(.never)
    .autocorrectionDisabled()
  }

  private var actionsSection: some View {
    Section {
      Picker("Label", selection: actionBinding(\.labelId)) {
        Text("No label").tag(String?.none)
        ForEach(model.userLabels) { label in
          Text(label.name).tag(Optional(label.id))
        }
      }
      Toggle("Skip inbox", isOn: actionBinding(\.archive))
      Toggle("Mark as read", isOn: actionBinding(\.markRead))
      Toggle("Pin", isOn: actionBinding(\.star))
      Toggle("Never send to spam", isOn: actionBinding(\.neverSpam))
      Picker("Importance", selection: actionBinding(\.important)) {
        Text("Leave to Gmail").tag(ImportantChoice?.none)
        Text("Always important").tag(Optional(ImportantChoice.always))
        Text("Never important").tag(Optional(ImportantChoice.never))
      }
      Toggle("Delete", isOn: actionBinding(\.trash))
      if !forwarding.isEmpty || actions.forward != nil {
        Picker("Forward to", selection: actionBinding(\.forward)) {
          Text("Don't forward").tag(String?.none)
          ForEach(forwardChoices, id: \.self) { address in
            Text(address).tag(Optional(address))
          }
        }
      }
    } header: {
      Text("Then")
    }
    .listRowBackground(paper.card)
  }

  // the addresses Forward to offers: Gmail's, in its order, then the one set if not among them.
  private var forwardChoices: [String] {
    var seen: Set<String> = []
    return (forwarding + [actions.forward].compactMap { $0 }).filter { seen.insert($0).inserted }
  }

  // a binding to one of the actions, which are made whole each time.
  private func actionBinding<Value>(_ keyPath: WritableKeyPath<ActionFields, Value>)
    -> Binding<Value>
  {
    Binding(
      get: { ActionFields(actions)[keyPath: keyPath] },
      set: { value in
        var fields = ActionFields(actions)
        fields[keyPath: keyPath] = value
        actions = fields.actions
      })
  }

  private var matchesText: String {
    if query.trimmingCharacters(in: .whitespaces).isEmpty {
      "Matches nothing yet"
    } else if let preview {
      preview == "1" ? "Matches 1 conversation" : "Matches \(preview) conversations"
    } else {
      "Counting matches…"
    }
  }

  // the switch's title, with the count once known ("12", or "about 100" past a page).
  private var applyExistingText: String {
    let count = Int(preview?.replacing("+", with: "") ?? "") ?? 0
    if count > 0 {
      let about = preview?.hasSuffix("+") == true ? "about " : ""
      return "Also apply to the \(about)\(count) existing conversation\(count == 1 ? "" : "s")"
    } else {
      return "Also apply to existing conversations"
    }
  }

  private var changed: Bool { conditions != start.conditions || actions != start.actions }

  private func save() {
    guard !finished else { return }
    finished = true
    model.saveFilter(
      FilterEditor(conditions: conditions, actions: actions), applyToExisting: applyExisting,
      replacing: filter?.id)
    dismiss()
  }

  private func leave() {
    if changed && whole {
      save()
    } else {
      finished = true
      dismiss()
    }
  }

  // a page already on its way out keeps a changed filter as `leave` does, without dismissing.
  private func keepIfChanged() {
    finished = true
    if changed && whole {
      model.saveFilter(
        FilterEditor(conditions: conditions, actions: actions), applyToExisting: applyExisting,
        replacing: filter?.id)
    }
  }
}

/// the fields of `FilterActions`, writable one at a time by key path.
private struct ActionFields {
  var labelId: String?
  var archive: Bool
  var markRead: Bool
  var star: Bool
  var neverSpam: Bool
  var important: ImportantChoice?
  var trash: Bool
  var forward: String?
  let others: FilterActions

  init(_ actions: FilterActions) {
    labelId = actions.labelId
    archive = actions.archive
    markRead = actions.markRead
    star = actions.star
    neverSpam = actions.neverSpam
    important = actions.important
    trash = actions.trash
    forward = actions.forward
    others = actions
  }

  var actions: FilterActions {
    FilterActions(
      labelId: labelId, archive: archive, markRead: markRead, star: star, neverSpam: neverSpam,
      important: important, trash: trash, forward: forward,
      otherAddLabelIds: others.otherAddLabelIds, otherRemoveLabelIds: others.otherRemoveLabelIds)
  }

}
