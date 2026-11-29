import InboxCore
import SwiftUI

/// settings › Filters, as Android's `FiltersScreen`: the account's Gmail filters, each with the
/// search it matches and what it does; tapping one edits it (saving replaces it), swiping it left
/// or holding it deletes it (asked first), and New filter adds one.
struct FiltersScreen: View {
  /// the session's mail.
  var model: MailModel
  /// runs a search for the mail a filter matches, the editor's Show.
  var onShow: (String) -> Void
  @State private var editing: FilterEditing?
  @State private var deleting: GmailFilter?
  @State private var error: String?
  @State private var loading = false
  @Environment(\.paper) private var paper

  // an editor to open: the filter it edits, nil for a new one.
  private struct FilterEditing: Identifiable, Hashable {
    let id = UUID()
    let filter: GmailFilter?
  }

  var body: some View {
    Form {
      Section {
        if let filters = model.filters {
          if let error {
            Text(error).foregroundStyle(paper.textSecondary)
          } else if filters.isEmpty {
            Text("No filters yet.").foregroundStyle(paper.textSecondary)
          }
          ForEach(Array(filters.enumerated()), id: \.offset) { _, filter in
            row(filter)
          }
        } else if let error {
          Text(error).foregroundStyle(paper.textSecondary)
        } else {
          ProgressView().frame(maxWidth: .infinity)
        }
      } footer: {
        Text("Gmail filters sort mail everywhere you read it.")
      }
    }
    .swipeRowsContainer()
    .listRowBackground(paper.card)
    .tint(paper.accent)
    .scrollContentBackground(.hidden)
    .background(paper.page)
    .navigationTitle("Filters")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .primaryAction) {
        Button("New filter") { editing = FilterEditing(filter: nil) }
          .fontWeight(.semibold)
          .foregroundStyle(paper.accent)
      }
    }
    .task { await load() }
    // pushed as a page, as Android's and the other Settings screens.
    .navigationDestination(item: $editing) { open in
      FilterEditorScreen(
        model: model,
        start: open.filter.map(Filters.filterToEditor) ?? FilterEditorScreen.blank,
        filter: open.filter, asPage: true, onShow: onShow)
    }
    .alert(
      "Delete this filter?",
      isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
      presenting: deleting
    ) { filter in
      Button("Delete", role: .destructive) {
        if let id = filter.id { model.deleteFilter(id) }
      }
      Button("Cancel", role: .cancel) {}
    } message: { _ in
      Text("Gmail stops applying it everywhere. Mail it already sorted stays where it is.")
    }
  }

  private func row(_ filter: GmailFilter) -> some View {
    let search = filter.criteria.map(Filters.criteriaToSearch) ?? ""
    return Button {
      editing = FilterEditing(filter: filter)
    } label: {
      VStack(alignment: .leading, spacing: 4) {
        Text(search.isEmpty ? "(matches everything)" : search)
          .font(.subheadline.monospaced())
          .foregroundStyle(.primary)
          .lineLimit(3)
        Text(actionsLine(Filters.actionFromGmail(filter.action ?? GmailFilterAction())))
          .font(.footnote)
          .foregroundStyle(.secondary)
      }
      .padding(.vertical, 2)
    }
    .swipeRow(
      RowSwipes(
        leading: [], fullLeading: false,
        trailing: [
          SwipeChoice(
            action: ItemAction(id: "delete", label: "Delete", symbol: "trash", destructive: true) {
              deleting = filter
            }, tint: paper.swipeFills.danger)
        ], fullTrailing: true),
      id: filter.id ?? search, fill: paper.card, insets: SwipeRow.formRowInsets
    )
    .listRowBackground(paper.card)
    .contextMenu {
      Button("Edit", systemImage: "pencil") { editing = FilterEditing(filter: filter) }
      Button("Delete", systemImage: "trash", role: .destructive) { deleting = filter }
    }
  }

  // what a filter does, in a few words, as Android's list says it.
  private func actionsLine(_ actions: FilterActions) -> String {
    var parts: [String] = []
    if let labelId = actions.labelId { parts.append(model.label(labelId)?.name ?? "Label") }
    if actions.archive { parts.append("Skip inbox") }
    if actions.markRead { parts.append("Mark as read") }
    if actions.star { parts.append("Pin") }
    if actions.neverSpam { parts.append("Never spam") }
    switch actions.important {
    case .always: parts.append("Mark important")
    case .never: parts.append("Never important")
    case nil: break
    }
    if actions.trash { parts.append("Delete") }
    if let forward = actions.forward { parts.append("Forward to \(forward)") }
    return parts.isEmpty ? "Does nothing" : parts.joined(separator: " · ")
  }

  private func load() async {
    guard !loading else { return }
    loading = true
    defer { loading = false }
    do {
      try await model.loadFilters()
      error = nil
    } catch {
      self.error = GmailErrors.isNetworkError(error) ? "You're offline." : "Couldn't load filters."
    }
  }
}
