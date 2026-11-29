import InboxCore
import SwiftUI

/// settings › Address, as Android's `AddressScreen`: pick a name@hafa.cc (checked as typed) or
/// take back the one this account had before it was deleted, watch setup confirm it, find
/// Cloudflare's mail when it has to be confirmed by hand, and the addresses compose sends from.
struct AddressScreen: View {
  /// the session's mail.
  var model: MailModel
  /// whether to point at Try again, as the inbox notice's Fix it asks.
  var pointAtRetry = false
  /// searches for Cloudflare's confirmation mail.
  var onFindConfirmation: () -> Void
  @State private var name: String
  @State private var working = false
  @State private var error: String?
  @State private var former: String?
  @State private var ringShown = false
  // fix it points at Try again once, not on each return to the screen.
  @State private var pointedAtRetry = false
  @AccessibilityFocusState private var retryFocused: Bool
  @Environment(\.dismiss) private var dismiss
  @Environment(\.paper) private var paper

  // how long the ring Fix it draws around Try again stays.
  private static let pointAtRetryTime: Duration = .milliseconds(2_500)

  /// the address screen for the account of `model`.
  init(model: MailModel, pointAtRetry: Bool = false, onFindConfirmation: @escaping () -> Void) {
    self.model = model
    self.pointAtRetry = pointAtRetry
    self.onFindConfirmation = onFindConfirmation
    let local = model.email.split(separator: "@").first.map(String.init) ?? ""
    _name = State(
      initialValue: String(
        local.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" }))
  }

  private var account: AccountState { model.account }

  private func run(_ action: @escaping @MainActor () async -> String?) {
    working = true
    error = nil
    Task {
      error = await action()
      working = false
    }
  }

  var body: some View {
    ScrollViewReader { proxy in
      scroll.onChange(of: ringShown) { _, shown in
        if shown { withAnimation { proxy.scrollTo(Self.retryId, anchor: .center) } }
      }
    }
  }

  private static let retryId = "retry"

  private var scroll: some View {
    Form {
      if let address = account.hafaAddress {
        setupContent(address)
      } else if let former {
        takeBackContent(former)
      } else {
        pickContent
      }
      SendAsSection(model: model)
    }
    .listRowBackground(paper.card)
    .tint(paper.accent)
    .scrollContentBackground(.hidden)
    .background(paper.page)
    .navigationTitle("Address")
    .navigationBarTitleDisplayMode(.inline)
    // only the address this account had before it was deleted can be claimed, so offer just that.
    .task(id: account.hafaAddress == nil) {
      if account.hafaAddress == nil { former = await model.formerAddress() }
    }
  }

  @ViewBuilder private func takeBackContent(_ previous: String) -> some View {
    Section {
      Text(previous).font(.headline)
    } header: {
      Text("Take back your address")
    } footer: {
      VStack(alignment: .leading, spacing: 4) {
        Text(
          "This account had this address before it was deleted. It is the only one it can have, "
            + "and mail to it will land in \(model.email) again.")
        if let error { Text(error).foregroundStyle(paper.snooze) }
      }
    }
    Section {
      PrimaryButton(label: "Take back \(previous)", symbol: nil, working: working) {
        run { await model.claimAddress(AddressName.nameOf(previous).lowercased()) }
      }
      skipButton
    }
    .listRowBackground(Color.clear)
    .listRowInsets(EdgeInsets())
  }

  @ViewBuilder private var pickContent: some View {
    let check = AddressName.checkName(name)
    let blank = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    let problem: NameProblem? =
      if case .refused(let problem) = check, !blank { problem } else { nil }
    Section {
      HStack(spacing: 0) {
        // no placeholder, as Android's; VoiceOver still hears its name.
        TextField("", text: $name)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
          .submitLabel(.done)
          .onChange(of: name) { error = nil }
          .accessibilityLabel("Address name")
        Text("@\(AddressName.addressDomain)").foregroundStyle(paper.textSecondary)
      }
    } header: {
      Text("Pick your address")
    } footer: {
      VStack(alignment: .leading, spacing: 8) {
        if let problem, let reason = ClaimReason(rawValue: problem.rawValue) {
          Text(AddressName.reasonText(reason)).foregroundStyle(paper.snooze)
        } else if let error {
          Text(error).foregroundStyle(paper.snooze)
        } else if case .ok(let normalized) = check {
          Text(AddressName.addressOf(normalized))
        }
        Text(
          "Mail to this address lands in \(model.email). You can send from it here. It stays yours "
            + "for good and can't be changed later.")
      }
    }
    Section {
      PrimaryButton(label: "Continue", symbol: nil, working: working) {
        if case .ok(let normalized) = check { run { await model.claimAddress(normalized) } }
      }
      .disabled(blank || problem != nil)
      skipButton
    }
    .listRowBackground(Color.clear)
    .listRowInsets(EdgeInsets())
  }

  private var skipButton: some View {
    Button("Skip for now") { dismiss() }
      .buttonStyle(.borderless)
      .foregroundStyle(paper.textSecondary)
      .frame(maxWidth: .infinity, minHeight: 44)
  }

  @ViewBuilder private func setupContent(_ address: String) -> some View {
    let setup = account.addressSetup
    let status = setup?.status
    let byHand = setup?.errorCode == "confirm-by-hand"
    let stopped =
      !byHand && AddressNotice.addressNoticeState(setup, now: model.now.epochMs) == .error
    Section {
      Text(address).font(.headline)
      StepLine(text: "Creating address", mark: .done)
      StepLine(
        text: "Confirming with Cloudflare",
        mark: status == "active" ? .done : byHand ? .problem : .working)
      if byHand {
        Button("Find the email", action: onFindConfirmation)
        Button("Check again") { run { await model.checkAddress() } }.disabled(working)
      }
    } footer: {
      VStack(alignment: .leading, spacing: 8) {
        Text(AddressNotice.statusText(status, address: address))
        if let text = AddressNotice.errorText(setup?.errorCode) {
          Text(text).foregroundStyle(paper.text)
        } else if stopped {
          Text("Setup stopped partway. Try again to pick up where it left off.")
        }
        if let error { Text(error).foregroundStyle(paper.snooze) }
      }
    }
    if stopped {
      Section {
        PrimaryButton(label: "Try again", symbol: nil, working: working) {
          run { await model.checkAddress() }
        }
        .id(Self.retryId)
        .accessibilityFocused($retryFocused)
        .padding(4)
        .overlay(
          RoundedRectangle(cornerRadius: 16).stroke(
            ringShown ? paper.accentSoft : .clear, lineWidth: 4)
        )
        .animation(.easeInOut(duration: 0.3), value: ringShown)
        .task {
          guard pointAtRetry, !pointedAtRetry else { return }
          pointedAtRetry = true
          ringShown = true
          retryFocused = true
          try? await Task.sleep(for: Self.pointAtRetryTime)
          ringShown = false
        }
      }
      .listRowBackground(Color.clear)
      .listRowInsets(EdgeInsets())
    }
  }
}

/// where a step of setting up the address stands.
private enum StepMark {
  case done
  case working
  case problem
}

/// one step of setting up the address: a check, a spinner, or a problem mark, and what it is.
private struct StepLine: View {
  var text: String
  var mark: StepMark
  @Environment(\.paper) private var paper

  var body: some View {
    HStack(spacing: 12) {
      Group {
        switch mark {
        case .done:
          Image(systemName: "checkmark").foregroundStyle(paper.accent)
            .accessibilityLabel("Done")
        case .working:
          ProgressView().controlSize(.small).tint(paper.accent)
        case .problem:
          Image(systemName: "exclamationmark.circle").foregroundStyle(paper.snooze)
            .accessibilityLabel("Waiting on you")
        }
      }
      .frame(width: 20, height: 20)
      Text(text).font(.body).foregroundStyle(paper.text)
    }
    .accessibilityElement(children: .combine)
  }
}

/// the addresses compose can send from, unconfirmed Gmail ones below, and where to change them.
private struct SendAsSection: View {
  var model: MailModel
  @State private var refreshing = false
  @Environment(\.openURL) private var openURL
  @Environment(\.paper) private var paper

  // gmail's settings page for send-as addresses; the Gmail API can't add one on a personal
  // account.
  private static let gmailAccountsSettings = URL(
    string: "https://mail.google.com/mail/u/0/#settings/accounts")!

  var body: some View {
    let senders = model.sending.senders
    let unconfirmed = model.sending.sendAsList.filter {
      $0.isPrimary != true && $0.verificationStatus == "pending"
    }
    Section {
      ForEach(senders) { sender in
        VStack(alignment: .leading, spacing: 2) {
          Text(sender.email)
          if !sender.name.isEmpty {
            Text(sender.name).font(.footnote).foregroundStyle(paper.textSecondary)
          }
        }
      }
      ForEach(unconfirmed, id: \.sendAsEmail) { entry in
        VStack(alignment: .leading, spacing: 2) {
          Text(entry.sendAsEmail).foregroundStyle(paper.textSecondary)
          Text("Waiting for its confirmation in Gmail").font(.footnote)
            .foregroundStyle(paper.textSecondary)
        }
      }
      Button("Add or change these in Gmail's settings") { openURL(Self.gmailAccountsSettings) }
    } header: {
      HStack {
        Text("Send mail as")
        Spacer()
        Button {
          refreshing = true
          Task {
            await model.sending.reloadSendAs()
            refreshing = false
          }
        } label: {
          Image(systemName: "arrow.clockwise")
        }
        .disabled(refreshing)
        .accessibilityLabel("Check Gmail for changes")
      }
    } footer: {
      Text(
        "Compose offers these in From. Your @hafa.cc address joins them once mail to it arrives.")
    }
  }
}
