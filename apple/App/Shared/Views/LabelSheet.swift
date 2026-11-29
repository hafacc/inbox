import InboxCore
import SwiftUI

/// the label sheet for threads and todos, as Android's `LabelSheet`: every user label, nested
/// labels indented under their parents, to apply or remove (a todo carries it as a `#tag` in its
/// text; one only some carry shows a dash and adds to the rest); a filter field once there are
/// many; Manage labels to rename, nest or color one; New label… to make one and apply it; and,
/// with threads, the Category group to move them to another of Gmail's categories.
struct LabelSheet: View {
  /// the session's mail.
  var model: MailModel
  /// the threads labeled.
  var threadIds: [String]
  /// the todos labeled.
  var todoIds: [String] = []
  /// hears each change applied, as Android's `onAction`: `.label` or `.category`.
  var onAction: (SetAction) -> Void = { _ in }
  @State private var editing: LabelEditing?
  @State private var managing = false
  @State private var filter = ""
  @Environment(\.dismiss) private var dismiss
  @Environment(\.paper) private var paper

  // a list this long gets the filter box.
  private static let filterMinLabels = 8

  // the editor shown: the label it edits, nil for a new one.
  private struct LabelEditing: Hashable {
    let label: MailLabel?
  }

  private var labels: [MailLabel] { model.userLabels }

  private var filtering: Bool { !filter.trimmingCharacters(in: .whitespaces).isEmpty }

  private var shown: [MailLabel] {
    let query = filter.trimmingCharacters(in: .whitespaces)
    return query.isEmpty
      ? labels : labels.filter { $0.name.localizedCaseInsensitiveContains(query) }
  }

  var body: some View {
    NavigationStack {
      filterable(list)
        .navigationTitle("Label as")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .cancellationAction) {
            Button(role: .close) { dismiss() }
          }
          ToolbarItem(placement: .primaryAction) {
            Button(managing ? "Done" : "Manage labels") { managing.toggle() }
          }
        }
        .navigationDestination(item: $editing) { target in
          LabelEditor(model: model, label: target.label) { fullName, color in
            if let existing = target.label {
              model.renameLabel(existing.id, to: fullName)
              if let color, color.backgroundColor != existing.color {
                model.colorLabel(existing.id, color: color)
              }
            } else {
              let made = model.createLabel(fullName, color: color)
              model.chooseLabel(made, name: fullName, threads: threadIds, todos: todoIds)
              onAction(.label)
            }
            editing = nil
          }
        }
    }
    .tint(paper.accent)
    .presentationDetents([.medium, .large])
    .presentationDragIndicator(.visible)
  }

  // the list with the filter box once there are many labels.
  @ViewBuilder
  private func filterable(_ content: some View) -> some View {
    if labels.count >= Self.filterMinLabels {
      content.searchable(
        text: $filter, placement: .navigationBarDrawer(displayMode: .always),
        prompt: "Filter labels")
    } else {
      content
    }
  }

  private var list: some View {
    List {
      Section {
        if filtering && shown.isEmpty {
          Text("No labels match").foregroundStyle(paper.textSecondary)
        }
        ForEach(shown) { label in labelRow(label) }
      }
      if !managing && !filtering && !threadIds.isEmpty { categoryGroup }
      Section {
        Button {
          editing = LabelEditing(label: nil)
        } label: {
          Label("New label…", systemImage: "plus")
        }
      }
    }
    // rows straight on the sheet, not in groups inside it.
    .listStyle(.plain)
    .scrollContentBackground(.hidden)
  }

  private func labelRow(_ label: MailLabel) -> some View {
    // while filtering, matches show their whole path, unindented.
    let depth = filtering ? 0 : label.name.filter { $0 == "/" }.count
    let state = model.labelState(label.id, threads: threadIds, todos: todoIds)
    return Button {
      if managing {
        editing = LabelEditing(label: label)
      } else {
        model.chooseLabel(label.id, threads: threadIds, todos: todoIds)
        onAction(.label)
      }
    } label: {
      HStack(spacing: 16) {
        Circle().fill(paper.tone(LabelDisplay.tone(label))).frame(width: 12, height: 12)
          .frame(width: 20)
          .padding(.leading, CGFloat(depth * 16))
        Text(filtering ? label.name : LabelNames.leafName(label.name))
          .foregroundStyle(paper.text).lineLimit(1)
        Spacer(minLength: 0)
        if managing {
          Image(systemName: "pencil").foregroundStyle(paper.textSecondary)
        } else {
          switch state {
          case .all: Image(systemName: "checkmark").foregroundStyle(paper.accent)
          case .some: Image(systemName: "minus").foregroundStyle(paper.accent)
          case .none: EmptyView()
          }
        }
      }
    }
    .accessibilityHint(managing ? "Edit" : "")
    .accessibilityAddTraits(!managing && state == .all ? .isSelected : [])
  }

  // gmail's categories, Primary first, the threads' own checked when they share one.
  private var categoryGroup: some View {
    let current = Selection.selectionCategory(model.selectedThreads(threadIds))
    return Section("Category") {
      ForEach(Categories.categoryIds, id: \.self) { category in
        Button {
          model.changeCategory(threadIds, to: category)
          onAction(.category)
          dismiss()
        } label: {
          HStack(spacing: 16) {
            let tint = paper.tone(Categories.categoryChoiceTones[category]?.rawValue ?? "gray")
            Group {
              if let icon = Categories.categoryChoiceIcons[category],
                let symbol = LabelDisplay.symbol(icon)
              {
                Image(systemName: symbol).foregroundStyle(tint)
              }
            }
            .frame(width: 20)
            Text(LabelDisplay.categoryNames[category] ?? "Primary").foregroundStyle(paper.text)
            Spacer()
            if category == current {
              Image(systemName: "checkmark").foregroundStyle(paper.accent)
            }
          }
        }
        .accessibilityAddTraits(category == current ? .isSelected : [])
      }
    }
  }
}

/// the editor for a new or existing label's name, parent and color.
///
/// It is pushed in the label sheet, or from settings › Labels for a new one. Create or Save hands back the full name and the color chosen; Back
/// leaves a new label unmade and keeps a usable change to an existing one.
struct LabelEditor: View {
  /// the session's mail.
  var model: MailModel
  /// the label it edits; nil for a new one.
  var label: MailLabel?
  /// hands back the full name and the color chosen.
  var onSave: (_ fullName: String, _ color: LabelColorInput?) -> Void
  @State private var name = ""
  @State private var parent: String?
  @State private var color: LabelColorInput?
  @State private var error: String?
  @State private var refused = false
  @State private var finished = false
  @FocusState private var focused: Bool

  private var initialName: String { label?.name ?? "" }

  // the labels it can nest under: any but itself and those under it.
  private var parents: [String] {
    model.userLabels.map(\.name).filter { name in
      label == nil
        || (name != initialName && !name.lowercased().hasPrefix("\(initialName.lowercased())/"))
    }
  }

  var body: some View {
    Form {
      Section {
        TextField("Name", text: $name)
          .focused($focused)
          .onChange(of: name) { _, _ in error = nil }
          .accessibilityLabel("Label name")
        Picker("Nest under", selection: $parent) {
          Text("Top level").tag(String?.none)
          ForEach(parents, id: \.self) { option in Text(option).tag(Optional(option)) }
        }
        .onChange(of: parent) { _, _ in error = nil }
      }
      Section("Color") {
        SwatchRow(chosen: color.map { Themes.labelTone($0.backgroundColor) }) { color = $0 }
      }
    }
    // a refused name is told in an alert, as Files and Notes do, so the form doesn't move.
    .alert(error ?? "", isPresented: $refused) {
      Button("OK", role: .cancel) {}
    }
    .navigationTitle(label == nil ? "New label" : "Edit label")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .confirmationAction) {
        Button(label == nil ? "Create" : "Save", action: save)
          .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
      }
    }
    .onAppear {
      name = LabelNames.leafName(initialName)
      parent = LabelNames.parentName(initialName)
      color = label?.color.flatMap { hex in
        LabelPrefsRules.labelSwatches.first { $0.color.backgroundColor == hex }?.color
          ?? LabelColorInput(textColor: "#ffffff", backgroundColor: hex)
      }
      if label == nil { focused = true }
    }
    // back or swiping the sheet away keeps a usable change to an existing label, as Save does
    // and Android's Back; a new label needs Create.
    .onDisappear {
      if label != nil, changed, problem() == nil { save() }
    }
  }

  private var changed: Bool {
    let startColor = label?.color
    return name != LabelNames.leafName(initialName)
      || parent != LabelNames.parentName(initialName) || color?.backgroundColor != startColor
  }

  private func problem() -> String? {
    let full = LabelNames.nestedName(parent: parent, leaf: name)
    if label != nil && full == initialName {
      return nil
    } else {
      return LabelNames.labelNameError(model.namedLabels, name: full, exceptId: label?.id)
    }
  }

  private func save() {
    error = problem()
    if error != nil { refused = true }
    guard !finished, error == nil else { return }
    finished = true
    onSave(LabelNames.nestedName(parent: parent, leaf: name), color)
  }
}

/// gmail's label colors to choose from, one circle per tone, the chosen one checked.
struct SwatchRow: View {
  /// the tone chosen, nil for none.
  var chosen: LabelTone?
  /// runs with the colors picked.
  var onPick: (LabelColorInput) -> Void
  @Environment(\.paper) private var paper

  var body: some View {
    HStack(spacing: 2) {
      ForEach(LabelPrefsRules.labelSwatches, id: \.tone) { swatch in
        Button {
          onPick(swatch.color)
        } label: {
          ZStack {
            Circle().fill(paper.tone(swatch.tone.rawValue)).frame(width: 30, height: 30)
            if chosen == swatch.tone {
              Image(systemName: "checkmark").font(.system(size: 13, weight: .bold))
                .foregroundStyle(paper.card)
            }
          }
          .frame(width: 38, height: 44)
          .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(swatch.tone.rawValue.capitalized)
        .accessibilityAddTraits(chosen == swatch.tone ? .isSelected : [])
      }
    }
  }
}
