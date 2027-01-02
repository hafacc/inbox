import InboxCore
import SwiftUI

/// the search tab's screen, in the system's search field at the bottom, as Android's search bar.
///
/// Finished operators turn into tokens as they're typed (and, while todos show, `#tags`), the
/// completions for the word being typed show as suggestions once typing pauses (`#tags` complete
/// from todos' tags and the labels), deleting the last token turns it back into text, recent
/// searches are suggested while the field is empty, and the results show as list rows. The search
/// key on an operator with no value yet completes its first suggestion instead of searching;
/// `in:outbox` opens the Outbox.
struct SearchScreen: View {
  /// the session's mail.
  var model: MailModel
  /// what rows ask of the screen.
  var actions: ListActions
  /// the query it opens with, empty for none.
  var initialQuery = ""
  /// text it opens with typed but not searched, its completions open, empty for none.
  var typing = ""
  @State private var tokens: [SearchToken] = []
  @State private var fieldText = ""
  // where the cursor sits in the free text, a UTF-16 offset, as the last edit left it.
  @State private var caret = 0
  @State private var context: SearchCompletionContext?
  @State private var spot: ChipSpot?
  // the field text this screen set last, which needs no parsing again.
  @State private var applied = ""
  @State private var suggesting = false
  @State private var edits = 0
  @State private var searched: String?
  @State private var helping = false
  @FocusState private var focused: Bool
  @Environment(\.paper) private var paper
  @Environment(\.labelTagTones) private var labelTagTones
  @Environment(\.editMode) private var editMode

  // how long typing must pause before completions open.
  private static let suggestDelay = Duration.milliseconds(300)

  private var tagChips: Bool { model.account.settings.showTodos }

  private var chips: [SearchChip] { tokens.map(\.chip) }

  private var cursor: Int { min(max(caret, 0), fieldText.utf16.count) }

  private var typedTag: TypedTag? {
    tagChips ? Tags.typingTag(fieldText, caret: cursor) : nil
  }

  private var candidates: [SearchCandidate] {
    if let typedTag {
      return model.suggestTags(text: "", prefix: typedTag.prefix).map { name in
        SearchCandidate(label: "#\(name)", value: name, detail: nil)
      }
    } else if let context {
      return Search.completions(
        context,
        options: SearchCompletionOptions(
          now: Date().epochMs, labels: model.userLabels.map(\.name),
          contacts: model.searchContacts))
    } else {
      return []
    }
  }

  private var tokenBinding: Binding<[SearchToken]> {
    Binding(get: { tokens }, set: { kept in removeTokens(keeping: kept) })
  }

  var body: some View {
    Group {
      if let searched {
        results(searched)
      } else {
        Color.clear
      }
    }
    .background(paper.page)
    .navigationBarTitleDisplayMode(.inline)
    .searchable(
      text: $fieldText, tokens: tokenBinding, prompt: "Search mail"
    ) { token in
      Text(Search.formatChip(token.chip))
    }
    .searchFocused($focused)
    #if os(iOS)
      // escape ends typing, as the field's close button does; a bar's field doesn't take it.
      .background { SearchEscape { focused = false } }
    #endif
    .searchSuggestions { suggestions }
    .textInputAutocapitalization(.never)
    .autocorrectionDisabled()
    .onSubmit(of: .search, searchKey)
    .toolbar {
      if editMode?.wrappedValue.isEditing != true {
        ToolbarItem(placement: .topBarTrailing) {
          Button("All search operators", systemImage: "questionmark.circle") { helping = true }
        }
      }
    }
    .sheet(isPresented: $helping) { SearchHelp() }
    .onChange(of: fieldText) { old, new in
      if new != applied { change(from: old, to: new) }
    }
    .onChange(of: focused) { _, now in
      if !now { suggesting = false }
    }
    .task(id: edits) {
      guard edits > 0, !suggesting else { return }
      try? await Task.sleep(for: Self.suggestDelay)
      guard !Task.isCancelled else { return }
      suggesting = true
    }
    .onAppear {
      if !initialQuery.isEmpty && searched == nil {
        parse([], free: initialQuery, cursor: nil)
        submit()
      } else if !typing.isEmpty && searched == nil {
        parse([], free: typing, cursor: typing.utf16.count)
        suggesting = true
        focusSoon()
      } else if searched == nil {
        focusSoon()
      }
    }
  }

  // the completions for the word at the cursor once typing pauses, else the recent searches
  // while the field is empty.
  @ViewBuilder
  private var suggestions: some View {
    let offered = focused && suggesting ? candidates : []
    if !offered.isEmpty {
      ForEach(offered, id: \.self) { candidate in
        Button {
          complete(candidate)
        } label: {
          VStack(alignment: .leading, spacing: 2) {
            Text(candidate.label).foregroundStyle(
              typedTag == nil ? paper.text : tagColor(candidate.value))
            if let detail = candidate.detail {
              Text(detail).font(.footnote).foregroundStyle(paper.textSecondary)
            }
          }
          .lineLimit(1)
        }
        .accessibilityHint("Add to search")
      }
      if fieldText.isEmpty {
        Button("All search operators", systemImage: "questionmark.circle") { helping = true }
      }
    } else if focused && tokens.isEmpty && fieldText.isEmpty && !model.recentSearches.isEmpty {
      Section("Recent searches") {
        ForEach(model.recentSearches, id: \.self) { recent in
          Button {
            parse([], free: recent, cursor: nil)
            submit()
          } label: {
            Label(recent, systemImage: "clock.arrow.circlepath").foregroundStyle(paper.text)
              .lineLimit(1)
              .frame(maxWidth: .infinity, alignment: .leading)
              .contentShape(Rectangle())
          }
          .accessibilityHint("Search")
          .swipeRow(
            RowSwipes(
              leading: [], fullLeading: false,
              trailing: [
                SwipeChoice(
                  action: ItemAction(
                    id: "remove", label: "Remove", symbol: "trash", destructive: true
                  ) { model.forgetSearch(recent) }, tint: paper.swipeFills.danger)
              ], fullTrailing: true),
            id: recent, fill: paper.card
          )
          .listRowBackground(paper.card)
          .contextMenu {
            Button("Remove from recent searches", systemImage: "trash", role: .destructive) {
              model.forgetSearch(recent)
            }
          }
        }
      }
      .swipeRowsContainer()
    }
  }

  // a `#tag`'s color: its label's, else the accent.
  private func tagColor(_ name: String) -> Color {
    labelTagTones[Tags.tagKey(name)].map(paper.tone) ?? paper.accentStrong
  }

  // focuses the field once the screen has slid in; asked sooner, the focus is lost.
  private func focusSoon() {
    Task {
      try? await Task.sleep(for: .milliseconds(350))
      focused = true
    }
  }

  private func results(_ query: String) -> some View {
    let supply = model.supply(for: .search(query))
    let sections = supply.sections
    return VStack(spacing: 0) {
      // whenever the results came from the device, matches or not, as Android's.
      if model.searchedOffline {
        Label("Offline. These are matches saved on this device.", systemImage: "icloud.slash")
          .font(.footnote).foregroundStyle(paper.textSecondary)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, 20)
          .padding(.vertical, 4)
      }
      if (model.searching || model.searchingEncrypted) && sections.isEmpty {
        VStack(spacing: 12) {
          ProgressView()
          if model.searchingEncrypted {
            Text("Searching encrypted mail…").font(.footnote).foregroundStyle(paper.textSecondary)
          }
        }
        .frame(maxHeight: .infinity)
      } else if sections.isEmpty {
        Text(emptyText(.search(query))).font(.subheadline).foregroundStyle(paper.textSecondary)
          .frame(maxHeight: .infinity)
      } else {
        MailList(
          model: model, list: model.searchList, supply: supply, view: .search(query),
          actions: actions
        )
        .refreshable {
          await model.search(query)
          await model.reload()
        }
      }
    }
  }

  // shows chips, free text and cursor, as the field and what it completes.
  private func show(
    _ chips: [SearchChip], free: String, cursor: Int, context: SearchCompletionContext?,
    spot: ChipSpot?
  ) {
    tokens = chips.enumerated().map { index, chip in SearchToken(index: index, chip: chip) }
    self.context = context
    self.spot = spot
    applied = free
    fieldText = free
    caret = min(cursor, free.utf16.count)
  }

  // shows `free` parsed after `chips` (`ChipOr.typeFree`): finished operators, and `#tags` while
  // todos show, become chips; a chip goes back to text when `OR` follows it.
  private func parse(
    _ chips: [SearchChip], free: String, cursor: Int?, spot: ChipSpot? = nil
  ) {
    let typed = ChipOr.typeFree(chips, spot: spot, text: free, cursor: cursor, tags: tagChips)
    show(
      typed.chips, free: typed.parsed.free, cursor: typed.parsed.cursor,
      context: typed.parsed.context, spot: typed.spot)
  }

  // the field's text changed by typing: the cursor is past what changed, found by the text kept
  // before and after it.
  private func change(from old: String, to new: String) {
    edits += 1
    let oldUnits = Array(old.utf16)
    let newUnits = Array(new.utf16)
    var common = 0
    while common < min(oldUnits.count, newUnits.count) && oldUnits[common] == newUnits[common] {
      common += 1
    }
    var kept = 0
    while kept < min(oldUnits.count, newUnits.count) - common
      && oldUnits[oldUnits.count - 1 - kept] == newUnits[newUnits.count - 1 - kept]
    {
      kept += 1
    }
    let caret = newUnits.count - kept
    parse(chips, free: new, cursor: min(max(caret, 0), newUnits.count), spot: spot)
  }

  // the field took tokens out: the last one deleted goes back into the text, as backspace at the
  // start of Android's field does; any other just goes. The field also writes them back as they
  // were as text is typed, which changes nothing.
  private func removeTokens(keeping kept: [SearchToken]) {
    guard kept != tokens else { return }
    edits += 1
    let keptChips = kept.map(\.chip)
    if keptChips == Array(chips.dropLast()), !chips.isEmpty {
      let back = Search.unchip(chips, index: chips.count - 1, free: fieldText)
      parse(back.chips, free: back.free, cursor: back.cursor)
    } else {
      show(keptChips, free: fieldText, cursor: cursor, context: context, spot: spot)
    }
  }

  private func complete(_ candidate: SearchCandidate) {
    if let typedTag {
      let done = Tags.completeTag(fieldText, typed: typedTag, caret: cursor, name: candidate.value)
      model.recordTagUse([candidate.value])
      parse(chips, free: done.text, cursor: done.caret, spot: spot)
    } else if let context {
      let edit = Search.applyCompletion(fieldText, context: context, candidate: candidate)
      parse(chips, free: edit.text, cursor: edit.cursor, spot: spot)
    }
  }

  // the search key: an operator with no value yet isn't a query to search, so it takes the
  // first suggestion, else the search runs without it.
  private func searchKey() {
    if typedTag == nil, let context, Search.awaitsValue(context) {
      if let first = candidates.first {
        complete(first)
        focused = true
      } else {
        submit(free: Search.withoutOperator(fieldText, context: context))
      }
    } else {
      submit()
    }
  }

  private func submit(free typed: String? = nil) {
    let query = Search.queryText(chips, free: typed ?? fieldText)
      .trimmingCharacters(in: .whitespaces)
    guard !query.isEmpty else { return }
    focused = false
    suggesting = false
    if SearchScopeRules.opensOutbox(query) {
      model.rememberSearch(query)
      model.show(.outbox)
    } else {
      searched = query
      Task { await model.search(query) }
    }
  }
}

/// a finished operator (or `#tag`) in the search field, as a token.
struct SearchToken: Identifiable, Hashable {
  /// its place among the tokens.
  var index: Int
  /// the operator and value it stands for.
  var chip: SearchChip
  /// its place and text, which tell it apart.
  var id: String { "\(index):\(Search.formatChip(chip))" }
}

/// every search operator with what it matches and an example, then the terms that are ours and
/// not Gmail's, from the list both apps share.
struct SearchHelp: View {
  @Environment(\.paper) private var paper
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      List {
        Section {
          ForEach(Search.operators, id: \.self) { searchOperator in
            VStack(alignment: .leading, spacing: 2) {
              HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(searchOperator.rawValue):").font(.subheadline.weight(.semibold))
                Text(Search.operatorDetail(searchOperator)).font(.subheadline)
                  .foregroundStyle(paper.textSecondary)
              }
              Text(Search.operatorExample(searchOperator))
                .font(.footnote.monospaced()).foregroundStyle(paper.accent)
            }
            .listRowBackground(paper.card)
          }
        } header: {
          Text("Type one in the search box; put - in front to leave matches out.")
            .font(.footnote).foregroundStyle(paper.textSecondary).textCase(nil)
        }
        Section {
          ForEach(Search.ownTerms, id: \.term) { own in
            HStack(alignment: .firstTextBaseline, spacing: 8) {
              Text(own.term).font(.footnote.monospaced())
                .foregroundStyle(paper.accent)
              Text(own.detail).font(.subheadline).foregroundStyle(paper.textSecondary)
            }
            .listRowBackground(paper.card)
          }
        } header: {
          Text("Ours, not Gmail's").font(AppFont.section).foregroundStyle(paper.text).textCase(nil)
        }
      }
      .scrollContentBackground(.hidden)
      .background(paper.page)
      .navigationTitle("Search operators")
      .toolbarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button(role: .close) { dismiss() }
        }
      }
    }
    .presentationDetents([.large])
    .presentationDragIndicator(.visible)
  }
}
