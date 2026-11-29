import SwiftUI

/// the More tab, as iOS's own.
///
/// It lists the views without a tab (Done while todos show, Sent, Drafts, the Outbox while it is
/// due, Spam) with their counts, the labels listed in the menu with how many inbox threads carry
/// each (a section that folds), the Focus switch, Settings, and the account with Sign out. A view
/// or Settings opens pushed in the tab's stack.
struct MoreScreen: View {
  /// the app, which signs out.
  var app: AppModel
  /// the session's mail.
  var model: MailModel
  @AppStorage("menu.labelsCollapsed") private var labelsCollapsed = false
  @Environment(\.paper) private var paper

  private var entries: [MailView] {
    var views: [MailView] = model.account.settings.showTodos ? [.done] : []
    for view in MailView.moreViews {
      views.append(view)
      if view == .drafts && (model.view == .outbox || outboxDue) { views.append(.outbox) }
    }
    return views
  }

  // whether the Outbox is listed now (`SendSuggest.outboxShownAt`): a send is held up, or one
  // due is past its grace.
  private var outboxDue: Bool {
    model.outboxShownAt.map { $0 <= model.now.epochMs } ?? false
  }

  private func count(_ view: MailView) -> Int {
    switch view {
    case .drafts: model.draftCount
    case .outbox: model.outboxCount
    default: 0
    }
  }

  private var outboxFailed: Int {
    model.account.outbox.count { $0.status == .failed }
  }

  private var labelsExpanded: Binding<Bool> {
    Binding(get: { !labelsCollapsed }, set: { labelsCollapsed = !$0 })
  }

  var body: some View {
    List {
      Section {
        ForEach(entries, id: \.self) { view in
          NavigationLink(value: Route.list(view)) {
            MoreRow(
              title: model.title(of: view), count: count(view),
              failed: view == .outbox ? outboxFailed : 0
            ) {
              Image(systemName: view.symbol)
            }
          }
          .listRowBackground(paper.card)
        }
      }
      let labels = model.menuLabels
      let labelCounts = model.labelCounts
      if !labels.isEmpty {
        Section("Labels", isExpanded: labelsExpanded) {
          ForEach(labels) { label in
            NavigationLink(value: Route.list(.label(label.id))) {
              MoreRow(title: label.name, count: labelCounts[label.id] ?? 0) {
                LabelMark(label: label, size: label.icon == nil ? 14 : 18, plain: true)
              }
            }
            .listRowBackground(paper.card)
          }
        }
      }
      Section {
        Toggle(isOn: Binding(get: { model.focusOn }, set: { model.setFocus($0) })) {
          Label {
            Text("Focus").foregroundStyle(paper.text)
            Text("Only pinned mail and todos in the inbox")
          } icon: {
            Image(systemName: "viewfinder").foregroundStyle(paper.textSecondary)
          }
        }
        .tint(paper.accent)
        .listRowBackground(paper.card)
        let alert = model.addressNotice != nil
        NavigationLink(value: Route.settings) {
          MoreRow(title: "Settings", count: 0) {
            Image(systemName: "gearshape")
              .indicatorDot(alert, tone: paper.snooze, ring: paper.card)
              // the dot is read, as Android's.
              .accessibilityLabel("Your @hafa.cc address isn't set up")
              .accessibilityHidden(!alert)
          }
        }
        .listRowBackground(paper.card)
      }
      Section {
        Button("Sign out", systemImage: "rectangle.portrait.and.arrow.right") {
          app.askSignOut()
        }
        .foregroundStyle(paper.danger)
        .listRowBackground(paper.card)
      } header: {
        Text(model.email).textCase(nil)
      }
    }
    .listStyle(.sidebar)
    .scrollContentBackground(.hidden)
    .background(paper.page)
    .navigationTitle("More")
    .navigationBarTitleDisplayMode(.large)
  }
}

/// one row of More: icon, name and count, or how many failed as a red badge in its place.
struct MoreRow<Icon: View>: View {
  /// the name.
  var title: String
  /// how many it holds; 0 shows none.
  var count: Int
  /// how many of them failed; above 0 it shows as a red badge instead of the count.
  var failed: Int = 0
  /// the icon.
  @ViewBuilder var icon: () -> Icon
  @Environment(\.paper) private var paper

  var body: some View {
    LabeledContent {
      if failed > 0 {
        Text("\(failed)").font(.subheadline.weight(.semibold)).monospacedDigit()
          .foregroundStyle(paper.onDanger)
          .padding(.horizontal, 7).frame(minWidth: 22, minHeight: 22)
          .background(paper.danger, in: Capsule())
          .accessibilityLabel("\(failed) couldn't send")
      } else if count > 0 {
        Text("\(count)").foregroundStyle(paper.textSecondary)
      }
    } label: {
      Label {
        Text(title).foregroundStyle(paper.text).lineLimit(1)
      } icon: {
        icon().foregroundStyle(paper.textSecondary)
      }
    }
  }
}
