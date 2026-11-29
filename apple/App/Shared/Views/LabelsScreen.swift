import InboxCore
import SwiftUI

/// a label whose settings sheet is open, by id.
struct LabelSettingsTarget: Identifiable {
  /// the label's id.
  let labelId: String

  /// the sheet's key.
  var id: String { labelId }
}

/// a row of settings › Labels: a label, or a todo tag that names none yet, placed by the name of
/// the label it would make.
private enum LabelListRow: Identifiable {
  case label(MailLabel)
  case tag(UnlabeledTag)

  /// the label's name, or the name of the label the tag would make.
  var name: String {
    switch self {
    case .label(let label): label.name
    case .tag(let tag): tag.label
    }
  }

  /// how deep it is nested: the `/`s in a label's name; tags don't nest.
  var depth: Int {
    switch self {
    case .label(let label): label.name.count { $0 == "/" }
    case .tag: 0
    }
  }

  var id: String {
    switch self {
    case .label(let label): label.id
    case .tag(let tag): "#\(tag.label)"
    }
  }
}

/// settings › Labels, as Android's `LabelsSettingsScreen`: one list of the labels (Gmail's
/// categories too), nested as their names are, each saying where it shows and opening its
/// settings as a page; the todos' tags that name no label yet sit in it where their label would,
/// dimmed, each an insert row (a + in the mark's place) whose tap makes the tag a label; New label
/// opens the editor as a page.
struct LabelsScreen: View {
  /// the session's mail.
  var model: MailModel
  @State private var opened: String?
  @State private var creating = false
  @Environment(\.paper) private var paper

  private var rows: [LabelListRow] {
    LabelNames.sortLabels(
      model.listLabels.map(LabelListRow.label) + model.unlabeledTags.map(LabelListRow.tag),
      name: \.name)
  }

  var body: some View {
    Form {
      Section {
        let rows = rows
        if rows.isEmpty {
          Text("No labels yet.").foregroundStyle(paper.faint)
        }
        ForEach(rows) { row in
          switch row {
          case .label(let label): labelRow(label, depth: row.depth)
          case .tag(let tag): tagRow(tag, depth: row.depth)
          }
        }
      }
    }
    .listRowBackground(paper.card)
    .tint(paper.accent)
    .scrollContentBackground(.hidden)
    .background(paper.page)
    .navigationTitle("Labels")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .primaryAction) {
        Button("New label") { creating = true }
          .fontWeight(.semibold)
          .foregroundStyle(paper.accent)
      }
    }
    // pushed as pages, as Filters' editor.
    .navigationDestination(item: $opened) { labelId in
      LabelSettingsForm(model: model, labelId: labelId)
    }
    .navigationDestination(isPresented: $creating) {
      LabelEditor(model: model, label: nil) { fullName, color in
        model.createLabel(fullName, color: color)
        creating = false
      }
    }
  }

  // a row that opens the label's settings, saying where it shows, as a Settings row with a
  // value; a nested label is indented under its parent and shows its last part.
  private func labelRow(_ label: MailLabel, depth: Int) -> some View {
    Button {
      opened = label.id
    } label: {
      HStack(spacing: 12) {
        LabelMark(label: label, size: 28)
        Text(LabelNames.leafName(label.name)).foregroundStyle(paper.text).lineLimit(1)
        Spacer(minLength: 8)
        Text(Self.shownIn(label)).foregroundStyle(paper.textSecondary).lineLimit(1)
        Image(systemName: "chevron.right")
          .font(.footnote.weight(.semibold))
          .foregroundStyle(paper.faint)
      }
      .padding(.leading, CGFloat(depth) * Self.nestIndent)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(label.name)
    .accessibilityValue(Self.shownIn(label))
    .accessibilityAddTraits(.isButton)
    .accessibilityHint("Opens its settings")
  }

  // a tag that names no label: dimmed, as the tag is written, the whole row a button that makes
  // it a label, with iOS's insert mark (a filled +) where a label's mark would be, as lists offer
  // an item to add; the label's own row takes its place once made.
  private func tagRow(_ tag: UnlabeledTag, depth: Int) -> some View {
    Button {
      model.createLabel(tag.label)
    } label: {
      HStack(spacing: 12) {
        Image(systemName: "plus.circle.fill")
          .font(.system(size: 24))
          .foregroundStyle(paper.accent)
          .frame(width: 28, height: 28)
        Text("#\(tag.tag)").foregroundStyle(paper.textSecondary).lineLimit(1)
        Spacer(minLength: 8)
      }
      .padding(.leading, CGFloat(depth) * Self.nestIndent)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Make label \(tag.label)")
    .accessibilityHint("Tag \(tag.tag) has no label yet")
    .accessibilityAddTraits(.isButton)
  }

  /// the indent of one level of nesting.
  static let nestIndent: CGFloat = 20

  /// where label `label` shows: More, the inbox's bundles, both or neither.
  static func shownIn(_ label: MailLabel) -> String {
    switch (label.sidebar, label.bundle) {
    case (true, true): "More, Bundle"
    case (true, false): "More"
    case (false, true): "Bundle"
    case (false, false): "Off"
    }
  }
}

/// one label's settings in a sheet, as Android's `LabelSettingsSheet`, from a bundle or a label's
/// list: ``LabelSettingsForm`` with a close button.
struct LabelSettingsSheet: View {
  /// the session's mail.
  var model: MailModel
  /// the label's id.
  var labelId: String
  @Environment(\.paper) private var paper
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      LabelSettingsForm(model: model, labelId: labelId)
        .toolbar {
          ToolbarItem(placement: .cancellationAction) {
            Button(role: .close) { dismiss() }
          }
        }
    }
    .tint(paper.accent)
    // a form's grouped rows read on an opaque, full-height sheet, not on glass.
    .presentationDetents([.large])
    .presentationDragIndicator(.visible)
  }
}

/// one label's settings, as Android's `LabelSettingsSheet`: a page pushed from settings ›
/// Labels, or the root of ``LabelSettingsSheet``.
///
/// It edits the label's name, parent (Nest under), color and icon (user labels only; Gmail's
/// categories keep theirs), Show in More, and Bundle in inbox. Each change is kept as it is made;
/// a changed name when the field is left or the page goes.
struct LabelSettingsForm: View {
  /// the session's mail.
  var model: MailModel
  /// the label's id.
  var labelId: String
  @State private var draftName = ""
  // why the last name was refused, shown in an alert until dismissed; typing doesn't clear it, as
  // the keystrokes before a Return can land after it.
  @State private var refusal: String?
  @FocusState private var naming: Bool
  @Environment(\.paper) private var paper

  private var label: MailLabel? { model.label(labelId) }

  var body: some View {
    Form {
      if let label {
        content(label)
      }
    }
    .listRowBackground(paper.card)
    .scrollContentBackground(.hidden)
    .background(paper.page)
    .navigationTitle("Label settings")
    .navigationBarTitleDisplayMode(.inline)
    // the name may load after the page opens.
    .onChange(of: label?.name, initial: true) { _, name in
      if !naming { draftName = LabelNames.leafName(name ?? "") }
    }
    .onDisappear(perform: rename)
    // a refused name is told in an alert, as Files and Notes do, so the form doesn't move.
    .alert(
      refusal ?? "",
      isPresented: Binding(get: { refusal != nil }, set: { if !$0 { refusal = nil } })
    ) {
      Button("OK", role: .cancel) {}
    }
  }

  @ViewBuilder private func content(_ label: MailLabel) -> some View {
    let editable = !label.isSystem
    Section {
      // its mark beside its name, typed into in place where it can change, as Reminders' lists.
      HStack(spacing: 12) {
        LabelMark(label: label, size: 36)
        if editable {
          TextField("Label name", text: $draftName)
            .font(.headline)
            .focused($naming)
            .submitLabel(.done)
            .onSubmit(rename)
            .onChange(of: naming) { _, now in
              if !now { rename() }
            }
        } else {
          Text(label.name).font(.headline)
        }
      }
      if editable {
        Picker(
          "Nest under",
          selection: Binding(
            get: { LabelNames.parentName(label.name) },
            set: { rename(parent: $0) })
        ) {
          Text("Top level").tag(String?.none)
          ForEach(parents(of: label), id: \.self) { option in Text(option).tag(Optional(option)) }
        }
      }
    }
    if editable {
      Section("Color") {
        SwatchRow(chosen: Themes.labelTone(label.color)) { color in
          model.colorLabel(label.id, color: color)
        }
      }
    }
    Section {
      Toggle(
        "Show in More",
        isOn: Binding(
          get: { label.sidebar },
          set: { model.setLabelPrefs(label.id, ["sidebar": .bool($0)]) })
      )
      Toggle(
        "Bundle in inbox",
        isOn: Binding(
          get: { label.bundle },
          set: { model.setLabelPrefs(label.id, ["bundle": .bool($0)]) })
      )
    } footer: {
      Text("Three or more threads fold into one row.")
    }
    if editable {
      Section("Icon") {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 6)], spacing: 6) {
          iconChoice("No icon", symbol: "nosign", selected: label.icon == nil) {
            model.setLabelPrefs(label.id, ["icon": .string(LabelPrefsRules.noIcon)])
          }
          ForEach(LabelPrefsRules.labelIcons, id: \.id) { icon in
            if let symbol = LabelDisplay.symbol(icon.id) {
              iconChoice(icon.name, symbol: symbol, selected: label.icon == icon.id) {
                model.setLabelPrefs(label.id, ["icon": .string(icon.id)])
              }
            }
          }
        }
        .padding(.vertical, 4)
      }
    }
  }

  private func iconChoice(
    _ name: String, symbol: String, selected: Bool, pick: @escaping () -> Void
  ) -> some View {
    Button(action: pick) {
      Image(systemName: symbol).font(.body)
        .foregroundStyle(selected ? paper.onAccent : paper.textSecondary)
        .frame(width: 44, height: 44)
        .background(selected ? paper.accent : paper.muted, in: Circle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(name)
    .accessibilityAddTraits(selected ? .isSelected : [])
  }

  // the labels it can nest under: any user label but itself and those under it.
  private func parents(of label: MailLabel) -> [String] {
    let inside = "\(label.name.lowercased())/"
    return model.userLabels.map(\.name).filter { name in
      name != label.name && !name.lowercased().hasPrefix(inside)
    }
  }

  // keeps a changed name, or moves it under `parent`, unless the name can't be used; an alert
  // then says why.
  private func rename() {
    rename(parent: label.flatMap { LabelNames.parentName($0.name) })
  }

  private func rename(parent: String?) {
    guard let label, !label.isSystem else { return }
    let full = LabelNames.nestedName(parent: parent, leaf: draftName)
    if full == label.name { return }
    refusal = LabelNames.labelNameError(model.namedLabels, name: full, exceptId: label.id)
    if refusal == nil {
      model.renameLabel(label.id, to: full)
    }
  }
}
