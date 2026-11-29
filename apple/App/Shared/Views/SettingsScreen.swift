import InboxCore
import SwiftUI
import UIKit
import UserNotifications

/// settings, as Android's, in a grouped list of plain rows as iOS Settings' own pages, values in
/// gray and toggles and buttons in the theme's color: Mail (address, default From, signature,
/// images, varied send times, Send marks the thread done), Look (light or dark, theme), Inbox
/// (notifications, quiet bundles, labels, filters, todos, encryption), Offline, Account (who is
/// signed in, sign out, delete the account), and the project's pages.
struct SettingsScreen: View {
  @Bindable var app: AppModel
  var model: MailModel
  @State private var deleting = false
  @State private var savedDays: Double?
  @State private var savedBytes: Int64?
  @State private var varyMinutes: Double?
  @State private var reading: InfoPage?
  @State private var web: URL?
  @Environment(\.paper) private var paper
  @Environment(\.colorScheme) private var colorScheme

  private var settings: AccountSettings { model.account.settings }

  private func binding<Value>(_ keyPath: WritableKeyPath<AccountSettings, Value>) -> Binding<Value>
  {
    Binding(
      get: { model.account.settings[keyPath: keyPath] },
      set: { value in model.updateSettings { $0[keyPath: keyPath] = value } })
  }

  var body: some View {
    Form {
      mailSection
      imageSendersSection
      sendTimesSection
      sendMarksDoneSection
      lookSection
      themeSection
      inboxSection
      quietBundlesSection
      todosSection
      offlineSection
      // the account last, as Android's App section: who is signed in, signing out and deleting.
      Section("Account") {
        LabeledContent("Signed in as") {
          Text(model.email).lineLimit(1).truncationMode(.middle)
            .foregroundStyle(paper.textSecondary)
        }
        Button("Sign out") { app.askSignOut() }
        Button("Delete account", role: .destructive) { deleting = true }
          .foregroundStyle(paper.danger)
      }
      Section("About") {
        ForEach(ProjectLink.all) { link in
          Button(link.label) {
            if let page = link.page { reading = page } else { web = link.url }
          }
        }
      }
    }
    .listRowBackground(paper.card)
    .tint(paper.accent)
    .scrollContentBackground(.hidden)
    .background(paper.page)
    .navigationTitle("Settings")
    .navigationBarTitleDisplayMode(.inline)
    .sheet(isPresented: $deleting) {
      DeleteAccountSheet(app: app)
    }
    .sheet(item: $reading) { page in InfoSheet(page: page) }
    .webPage($web)
  }

  private var addressValue: String {
    if let address = model.account.hafaAddress {
      let setup = model.account.addressSetup
      return setup == nil || setup?.status == "active" ? address : "\(address) (setting up)"
    } else {
      return "Pick one"
    }
  }

  private var mailSection: some View {
    Section("Mail") {
      NavigationLink(value: Route.address(pointAtRetry: false)) {
        LabeledContent {
          Text(addressValue).lineLimit(1).foregroundStyle(paper.textSecondary)
        } label: {
          Text("Address")
            .indicatorDot(model.addressNotice != nil, tone: paper.snooze, ring: paper.card)
            .accessibilityLabel(
              model.addressNotice != nil
                ? "Address. Your @hafa.cc address isn't set up" : "Address")
        }
      }
      defaultFromRow
      NavigationLink(value: Route.signature) {
        LabeledContent {
          Text(settings.signature.flatMap(Self.signatureLine) ?? "None").lineLimit(1)
            .foregroundStyle(paper.textSecondary)
        } label: {
          Text("Signature")
        }
      }
      Picker(selection: binding(\.images)) {
        Text("Ask first").tag(ImagePolicy.ask)
        Text("Always show").tag(ImagePolicy.always)
      } label: {
        Text("Images")
      }
      .tint(paper.textSecondary)
    }
  }

  @ViewBuilder private var defaultFromRow: some View {
    let senders = model.sending.senders
    let current = model.sending.defaultFrom.email
    if senders.count > 1 {
      Picker(
        selection: Binding(
          get: { current }, set: { picked in model.updateSettings { $0.sendAsDefault = picked } })
      ) {
        ForEach(senders) { sender in Text(sender.email).tag(sender.email) }
      } label: {
        Text("Default from")
      }
      .tint(paper.textSecondary)
    } else {
      LabeledContent {
        Text(current).lineLimit(1).foregroundStyle(paper.textSecondary)
      } label: {
        Text("Default from")
      }
    }
  }

  // the senders whose images always show while images ask first, each with a way to stop, as the
  // web's and Android's settings have it.
  @ViewBuilder private var imageSendersSection: some View {
    if settings.images == .ask, !settings.imageSenders.isEmpty {
      Section("Images always shown from") {
        ForEach(settings.imageSenders.sorted(), id: \.self) { sender in
          HStack {
            Text(sender).lineLimit(1).truncationMode(.middle)
            Spacer()
            Button {
              model.setImageSender(Person(name: "", email: sender), always: false)
            } label: {
              Image(systemName: "xmark.circle.fill").foregroundStyle(paper.faint)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Stop always showing images from \(sender)")
          }
        }
      }
    }
  }

  // varied send times, and the largest shift, from `SendSuggest`'s least to its most.
  private var sendTimesSection: some View {
    let shown = Int(varyMinutes ?? Double(settings.varySendMaxMinutes))
    return Section {
      Toggle(isOn: binding(\.varySendTimes)) {
        Text("Vary scheduled send times")
      }
      if settings.varySendTimes {
        VStack(alignment: .leading, spacing: 4) {
          Text(shown == 1 ? "Up to 1 minute" : "Up to \(shown) minutes")
            .foregroundStyle(paper.textSecondary)
          Slider(
            value: Binding(
              get: { varyMinutes ?? Double(settings.varySendMaxMinutes) },
              set: { varyMinutes = $0.rounded() }),
            in: Double(SendSuggest.minMaxShiftMinutes)...Double(SendSuggest.maxMaxShiftMinutes),
            step: 1
          ) { editing in
            guard !editing, let minutes = varyMinutes else { return }
            model.updateSettings { $0.varySendMaxMinutes = Int(minutes) }
            varyMinutes = nil
          }
          .accessibilityLabel("Largest shift in minutes")
        }
      }
    } footer: {
      Text("So mail doesn't go out right on the hour.")
    }
  }

  private var sendMarksDoneSection: some View {
    Section {
      Toggle(isOn: binding(\.sendMarksDone)) {
        Text("Send marks the thread done")
      }
    } footer: {
      Text("Plain Send moves to the menu beside Send.")
    }
  }

  private var lookSection: some View {
    Section {
      Picker(selection: $app.appearance) {
        ForEach(Appearance.allCases) { appearance in Text(appearance.title).tag(appearance) }
      } label: {
        Text("Light or dark")
      }
      .tint(paper.textSecondary)
    } header: {
      Text("Look")
    } footer: {
      Text("Set on this phone only.")
    }
  }

  // the account's theme as swatches in the mode now showing, the chosen one checked.
  private var themeSection: some View {
    let mode: ColorMode = colorScheme == .dark ? .dark : .light
    return Section {
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 8) {
          ForEach(Themes.themes, id: \.id) { theme in
            let colors = Paper(themeId: theme.id.rawValue, mode: mode)
            let chosen = theme.id.rawValue == settings.theme
            Button {
              model.updateSettings { $0.theme = theme.id.rawValue }
            } label: {
              VStack(spacing: 6) {
                ZStack {
                  Circle().fill(colors.accent).frame(width: 36, height: 36)
                  if chosen {
                    Image(systemName: "checkmark").font(.subheadline.weight(.semibold))
                      .foregroundStyle(colors.onAccent)
                  }
                }
                Text(theme.name).font(.caption.weight(chosen ? .semibold : .medium))
                  .foregroundStyle(chosen ? paper.text : paper.textSecondary)
              }
              .padding(.horizontal, 10)
              .padding(.vertical, 8)
              .background(chosen ? paper.muted : .clear, in: RoundedRectangle(cornerRadius: 14))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(theme.name)
            .accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton)
          }
        }
      }
    } header: {
      Text("Theme")
    } footer: {
      Text("Follows your account to every device.")
    }
  }

  private var inboxSection: some View {
    Section("Inbox") {
      NotificationsRow()
      NavigationLink(value: Route.labels) {
        Text("Labels")
      }
      NavigationLink(value: Route.filters) {
        Text("Filters")
      }
      if model.encryption.available == true {
        NavigationLink(value: Route.encryption) {
          LabeledContent {
            Text(encryptionValue ?? "").foregroundStyle(paper.textSecondary)
          } label: {
            Text("Encryption")
          }
        }
      }
    }
  }

  private var quietBundlesSection: some View {
    Section {
      Toggle(isOn: binding(\.quietBundles)) {
        Text("Skip notifications for bundled mail")
      }
    } footer: {
      Text("Also for bundled mail and todos coming back from snooze.")
    }
  }

  private var todosSection: some View {
    Section {
      Toggle(isOn: binding(\.showTodos)) {
        Text("Show todos")
      }
    } footer: {
      Text("Todos sit among your mail and snooze like it.")
    }
  }

  // how many days of mail are saved besides the inbox, and how much is saved, as Android's
  // `OfflineRows`.
  private var offlineSection: some View {
    let info = model.savedMail
    let shown = Int(savedDays ?? Double(info.days))
    let count = info.count == 1 ? "1 thread saved" : "\(info.count) threads saved"
    return Section {
      VStack(alignment: .leading, spacing: 4) {
        Text(
          !info.loaded
            ? ""
            : shown == 0
              ? "No other mail" : shown == 1 ? "Also the last day" : "Also the last \(shown) days")
        Slider(
          value: Binding(
            get: { savedDays ?? Double(info.days) }, set: { savedDays = $0.rounded() }),
          in: 0...Double(OfflineSet.maxDays), step: 1
        ) { editing in
          guard !editing, let days = savedDays else { return }
          Task {
            await model.setSavedMailDays(Int(days))
            savedDays = nil
          }
        }
        .disabled(!info.loaded)
        .accessibilityLabel("Days of mail saved")
      }
      Text(
        savedBytes.map { "\(count), using \(TimeFormat.formatSize($0)) on this phone" } ?? count
      )
      .foregroundStyle(paper.textSecondary)
    } header: {
      Text("Offline")
    } footer: {
      Text(
        "Your inbox, snoozed mail, drafts and encrypted mail are always saved to read offline. "
          + "The first download waits for Wi-Fi.")
    }
    .task(id: info.count) { savedBytes = await model.savedMailBytes() }
  }

  private var encryptionValue: String? {
    let passkeys = model.encryption.record?.sealed.count ?? 0
    switch model.encryption.status {
    case .unlocked: return passkeys == 1 ? "1 passkey" : "\(passkeys) passkeys"
    case .locked: return "Locked"
    case .loading: return nil
    case .off, .noAddress: return "Off"
    }
  }

  /// the signature's first line with words in it, as plain text without its markers; nil for
  /// none.
  static func signatureLine(_ signature: String) -> String? {
    RichText.markdownToRich(signature).map { block in block.runs.map(\.text).joined() }
      .first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
  }
}

/// notifications, On or Off: the first tap asks for permission, later ones open the system's
/// notification settings for the app, as Android's.
private struct NotificationsRow: View {
  @State private var status: UNAuthorizationStatus?
  @Environment(\.scenePhase) private var scenePhase
  @Environment(\.openURL) private var openURL
  @Environment(\.paper) private var paper

  private var allowed: Bool {
    status == .authorized || status == .provisional || status == .ephemeral
  }

  var body: some View {
    Button {
      if status == .notDetermined {
        Task {
          _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [
            .alert, .sound, .badge,
          ])
          await read()
        }
      } else if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
        openURL(url)
      }
    } label: {
      LabeledContent {
        Text(status == nil ? "" : allowed ? "On" : "Off").foregroundStyle(paper.textSecondary)
      } label: {
        Text("Notifications")
      }
      .contentShape(Rectangle())
    }
    .foregroundStyle(.primary)
    .task(id: scenePhase) { await read() }
  }

  private func read() async {
    status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
  }
}

/// deleting the account, once "delete" is typed, as Android's dialog: it stays open with a
/// spinner while it works and says so inline when it fails; on success the app signs out and
/// this goes with it.
private struct DeleteAccountSheet: View {
  var app: AppModel
  @State private var typed = ""
  @State private var working = false
  @State private var error: String?
  @Environment(\.dismiss) private var dismiss
  @Environment(\.paper) private var paper

  private static let word = "delete"

  private var confirmed: Bool {
    typed.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == Self.word
  }

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 12) {
          Text(
            "Deletes everything Inbox keeps about you, including your @hafa.cc address and "
              + "encryption keys, and ends its access to your Google account. Your mail stays in "
              + "Gmail. This can't be undone."
          )
          .font(.subheadline).foregroundStyle(paper.textSecondary)
          .fixedSize(horizontal: false, vertical: true)
          Text("Type \(Self.word) to confirm").font(.subheadline).foregroundStyle(paper.text)
          PlainField(text: $typed, label: "Type \(Self.word) to confirm")
            .disabled(working)
          ErrorLine(error)
        }
        .padding(24)
      }
      .background(paper.card)
      .navigationTitle("Delete account")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel") { dismiss() }.disabled(working)
        }
        ToolbarItem(placement: .confirmationAction) {
          if working {
            ProgressView().tint(paper.accent)
          } else {
            Button("Delete account", role: .destructive) { delete() }
              .foregroundStyle(confirmed ? paper.danger : paper.faint)
              .disabled(!confirmed)
          }
        }
      }
    }
    .interactiveDismissDisabled(working)
    // a form's grouped rows read on an opaque, full-height sheet, not on glass.
    .presentationDetents([.large])
  }

  private func delete() {
    working = true
    error = nil
    Task {
      do {
        try await app.deleteAccount()
      } catch {
        self.error = "Couldn't delete the account. Check your connection and try again."
        working = false
      }
    }
  }
}

/// settings › Signature, as Android's: the signature as rich text in a grouped field (Bold and
/// Italic in the text's own Format menu), a bare web address in it a link as when it is sent,
/// saved a moment after typing stops and on leaving, so Back keeps it.
struct SignatureScreen: View {
  var model: MailModel
  @State private var markdown: String?
  @State private var stored = ""
  @State private var focused = false
  @State private var pendingSave: Task<Void, Never>?
  @Environment(\.paper) private var paper

  // how long typing in the signature pauses before it is saved, as on the web.
  private static let saveDelay: Duration = .milliseconds(600)

  var body: some View {
    Form {
      Section {
        // typing waits for the saved signature, which it would otherwise be saved over.
        if model.account.profileLoaded {
          RichBodyEditor(
            markdown: Binding(
              get: { markdown ?? model.account.settings.signature ?? "" },
              set: { changed in
                markdown = changed
                saveLater()
              }),
            focused: $focused, placeholder: "No signature", minHeight: 88, bareLinks: true,
            formatBar: false, formatMenu: true, onNotice: { model.sending.showNotice($0) }
          )
          .padding(.vertical, 4)
        }
      } footer: {
        Text(
          "Added below every message you send. Select text to make it bold or italic.")
      }
      .listRowBackground(paper.card)
    }
    .scrollContentBackground(.hidden)
    .background(paper.page)
    .navigationTitle("Signature")
    .navigationBarTitleDisplayMode(.inline)
    .onAppear { stored = model.account.settings.signature ?? "" }
    .onDisappear {
      pendingSave?.cancel()
      save()
    }
  }

  private func saveLater() {
    pendingSave?.cancel()
    pendingSave = Task {
      try? await Task.sleep(for: Self.saveDelay)
      if !Task.isCancelled { save() }
    }
  }

  private func save() {
    guard let markdown, markdown != stored else { return }
    stored = markdown
    model.updateSettings { $0.signature = markdown.isEmpty ? nil : markdown }
  }
}
