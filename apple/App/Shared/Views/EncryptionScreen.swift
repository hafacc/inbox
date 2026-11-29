import InboxCore
import SwiftUI

#if canImport(UIKit)
  import UIKit
#endif

/// what a failed passkey, phrase or write step says; nil when there is nothing to say (the user
/// closed the prompt).
@MainActor
func encryptionErrorText(_ error: Error) -> String? {
  if let passkey = error as? PasskeyError {
    switch passkey.problem {
    case .canceled: return nil
    case .noPrf: return EncryptionScreen.noPrfText
    case .noneFound: return "No passkey for your mail is on this iPhone. Use your recovery phrase."
    case .alreadyHere: return "This password manager already has a passkey for your mail."
    case .failed: return "The passkey didn't work. Try again."
    }
  } else if error is SealError {
    return "That phrase doesn't unlock your mail."
  } else {
    return "Something went wrong. Try again."
  }
}

/// settings › Encryption, as Android's: turn on encrypted mail (key, passkey, recovery phrase),
/// unlock it on this iPhone, and manage passkeys, the recovery phrase and reset.
struct EncryptionScreen: View {
  /// the session's mail.
  var model: MailModel
  /// opens Settings › Address.
  var onAddress: () -> Void = {}
  @State private var making: Making?
  @State private var newPhrase: String?
  @State private var working = false
  // whether the locked step's unlock runs.
  @State private var unlocking = false
  @State private var error: String?
  @State private var noPrf = false
  @State private var resetting = false
  @State private var removing: SealedCopy?
  @State private var unlockedByPhrase = false
  // whether the page asking for two of the phrase's words is pushed.
  @State private var checkingPhrase = false
  // what that page checks and saves, kept while it pops after the save.
  @State private var pending: PendingPhrase?
  @Environment(\.paper) private var paper

  /// shown when the passkey provider can't do PRF.
  static let noPrfText =
    "This password manager can't unlock mail. Use Google Password Manager or iCloud Keychain."

  /// a phrase waiting for two of its words before it is saved.
  private struct PendingPhrase {
    /// the phrase.
    var phrase: String
    /// the word positions asked for, from 0, kept so going back and on asks the same.
    var positions: [Int]
    /// what the save button says.
    var finishLabel: String
    /// saves the phrase.
    var save: @MainActor () async throws -> Void
  }

  /// where making a new key (setup or reset) stands.
  private enum Making {
    /// about to make a passkey.
    case start
    /// the passkey step is done; the phrase is shown and confirmed next.
    case phrase(PgpKeyPair, [SealedCopy], String)
  }

  private var encryption: Encryption { model.encryption }
  private var address: String { encryption.account.hafaAddress ?? "" }

  private func run(_ action: @escaping @MainActor () async throws -> Void) {
    working = true
    error = nil
    Task {
      defer { working = false }
      do {
        try await action()
      } catch {
        noPrf = (error as? PasskeyError)?.problem == .noPrf
        self.error = encryptionErrorText(error)
      }
    }
  }

  private func startMaking(withPasskey: Bool) {
    run {
      // named as the default From address, as Android's.
      let pair = try await encryption.newKeyPair(name: model.defaultSender.name)
      let sealed =
        withPasskey
        ? [try await encryption.createPasskey(privateKey: pair.privateKey, existing: [])] : []
      making = .phrase(pair, sealed, Pgp.generatePhrase())
      noPrf = false
    }
  }

  var body: some View {
    Group {
      // once on, it is a list of what can be managed; the steps before that are a page each.
      if making == nil, newPhrase == nil, case .unlocked = encryption.status,
        let record = encryption.record
      {
        manageForm(record)
      } else {
        ScrollView {
          VStack(alignment: .leading, spacing: 12) {
            content
          }
          .padding(.horizontal, 24)
          .padding(.vertical, 12)
          .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(paper.page)
      }
    }
    .navigationTitle("Encryption")
    .navigationBarTitleDisplayMode(.inline)
    .navigationDestination(isPresented: $checkingPhrase) {
      phraseCheck
    }
    .alert(
      "Remove \(removing.map { $0.name.isEmpty ? "this passkey" : $0.name } ?? "")?",
      isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })
    ) {
      Button("Remove", role: .destructive) {
        if let copy = removing { run { try await encryption.removePasskey(copy.credentialId) } }
      }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text(
        encryption.record?.sealed.count == 1
          ? "Then only your recovery phrase unlocks your mail."
          : "It won't unlock your mail anymore.")
    }
    .alert("Reset encryption?", isPresented: $resetting) {
      Button("Reset", role: .destructive) {
        error = nil
        making = .start
      }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text(
        "This makes a new key. Mail encrypted to your current key can't be opened again, here or "
          + "anywhere.")
    }
  }

  private func showCheck(
    _ phrase: String, finishLabel: String, save: @escaping @MainActor () async throws -> Void
  ) {
    let positions =
      pending?.phrase == phrase
      ? pending?.positions ?? []
      : Array(Array(0..<Pgp.phraseWords).shuffled().prefix(2)).sorted()
    pending = PendingPhrase(
      phrase: phrase, positions: positions, finishLabel: finishLabel, save: save)
    error = nil
    checkingPhrase = true
  }

  @ViewBuilder private var phraseCheck: some View {
    if let pending {
      PhraseCheck(
        phrase: pending.phrase, positions: pending.positions, working: working,
        error: Binding(get: { error }, set: { error = $0 }), finishLabel: pending.finishLabel
      ) {
        run {
          try await pending.save()
          checkingPhrase = false
        }
      }
    }
  }

  @ViewBuilder private var content: some View {
    let record = encryption.record
    switch (making, newPhrase) {
    case (.phrase(let pair, let sealed, let phrase), _):
      PhraseStep(phrase: phrase) {
        showCheck(phrase, finishLabel: "Finish") {
          try await encryption.finishSetup(pair: pair, sealed: sealed, phrase: phrase)
          making = nil
        }
      }
    case (.start, _):
      EncryptionHeading(record != nil ? "Reset encryption" : "Turn on encrypted mail")
      EncryptionBody(
        "Mail you send from \(address) is encrypted on its own when every recipient has a key.")
      EncryptionBody(
        "Your private key is stored locked on our server. A passkey unlocks it on this iPhone "
          + "with Face ID or your passcode.")
      PrimaryButton(label: "Create passkey", symbol: "person.badge.key", working: working) {
        startMaking(withPasskey: true)
      }
      ErrorLine(error)
      if noPrf {
        TextLink("Continue with only a recovery phrase", disabled: working) {
          startMaking(withPasskey: false)
        }
      }
      TextLink("Cancel", tone: paper.textSecondary) { making = nil }
    case (nil, .some(let phrase)):
      PhraseStep(phrase: phrase) {
        showCheck(phrase, finishLabel: "Save new phrase") {
          try await encryption.replaceRecoveryPhrase(phrase)
          newPhrase = nil
        }
      }
    case (nil, nil):
      statusContent(record)
    }
  }

  @ViewBuilder private func statusContent(_ record: PgpRecord?) -> some View {
    switch encryption.status {
    case .loading:
      ProgressView().tint(paper.accent)
    case .noAddress:
      EncryptionHeading("Encrypted mail")
      EncryptionBody("Encrypted mail works with your @hafa.cc address. Set one up first.")
      PrimaryButton(label: "Set up address", symbol: nil, working: false, action: onAddress)
    case .off:
      EncryptionHeading("Encrypted mail")
      EncryptionBody(
        "Mail you send from \(address) is encrypted on its own when every recipient has a key, "
          + "and mail encrypted to you opens here.")
      PrimaryButton(label: "Turn on", symbol: "lock", working: false) {
        error = nil
        making = .start
      }
    case .locked:
      UnlockForm(
        model: model,
        intro: "Your mail is encrypted. Unlock it on this iPhone with a passkey or your "
          + "recovery phrase.",
        phraseLabel: "Unlock with phrase"
      ) {
        unlockedByPhrase = $0
      } onWorking: {
        unlocking = $0
      }
      EncryptionBody(
        "Lost every passkey and the phrase? Reset encryption to start again with a new key."
      )
      .padding(.top, 12)
      TextLink("Reset encryption", tone: paper.snooze, disabled: unlocking) { resetting = true }
    case .unlocked:
      // `manageForm` shows it once the record is in.
      if record == nil { ProgressView().tint(paper.accent) }
    }
  }

  private func manageForm(_ record: PgpRecord) -> some View {
    Form {
      Section {
        LabeledContent("Encrypted mail", value: "On")
      } footer: {
        Text(
          "Mail you send from \(address) is encrypted when every recipient has a key."
            + (unlockedByPhrase
              ? " Add a passkey for this iPhone so it unlocks without the phrase next time." : ""))
      }
      Section {
        if record.sealed.isEmpty {
          Text("No passkeys. Only your recovery phrase unlocks your mail.")
            .foregroundStyle(paper.textSecondary)
        }
        ForEach(record.sealed) { copy in
          PasskeyRow(copy: copy, enabled: !working) { removing = copy }
        }
        if record.sealed.count < PgpRecord.maxPasskeys {
          Button("Add a passkey") {
            run {
              try await encryption.addPasskey()
              unlockedByPhrase = false
            }
          }
          .disabled(working)
        }
      } header: {
        Text("Passkeys")
      } footer: {
        VStack(alignment: .leading, spacing: 4) {
          if record.sealed.count == 1 {
            Text("Only one passkey unlocks your mail. Keep your recovery phrase safe.")
              .foregroundStyle(paper.snooze)
          }
          ErrorLine(error)
          if noPrf { Text(Self.noPrfText) }
        }
      }
      Section {
        Button("New recovery phrase") { newPhrase = Pgp.generatePhrase() }
          .disabled(working)
      } header: {
        Text("Recovery phrase")
      } footer: {
        Text("If you lose every passkey, your 8-word recovery phrase unlocks your mail.")
      }
      Section {
        Button("Reset encryption", role: .destructive) { resetting = true }
          .foregroundStyle(paper.danger)
          .disabled(working)
      }
    }
    .listRowBackground(paper.card)
    .tint(paper.accent)
    .scrollContentBackground(.hidden)
    .background(paper.page)
  }
}

/// the large heading of an encryption step.
struct EncryptionHeading: View {
  /// what it says.
  var text: String
  @Environment(\.paper) private var paper

  /// a heading saying `text`.
  init(_ text: String) {
    self.text = text
  }

  var body: some View {
    Text(text).font(AppFont.title).foregroundStyle(paper.text)
      .accessibilityAddTraits(.isHeader)
  }
}

/// a paragraph of an encryption step.
struct EncryptionBody: View {
  /// what it says.
  var text: String
  @Environment(\.paper) private var paper

  /// a paragraph saying `text`.
  init(_ text: String) {
    self.text = text
  }

  var body: some View {
    Text(text).font(.subheadline).foregroundStyle(paper.textSecondary)
      .fixedSize(horizontal: false, vertical: true)
  }
}

/// a small label over a group of an encryption step.
private struct SectionLabel: View {
  var text: String
  @Environment(\.paper) private var paper

  init(_ text: String) {
    self.text = text
  }

  var body: some View {
    Text(text).font(AppFont.section).foregroundStyle(paper.textSecondary).padding(.top, 12)
  }
}

/// a short error line, or nothing.
struct ErrorLine: View {
  /// the error, or nil.
  var error: String?
  @Environment(\.paper) private var paper

  /// a line for `error`.
  init(_ error: String?) {
    self.error = error
  }

  var body: some View {
    if let error {
      Text(error).font(.footnote).foregroundStyle(paper.snooze)
    }
  }
}

/// a plain accent text button.
private struct TextLink: View {
  var label: String
  var tone: Color?
  var disabled = false
  var action: () -> Void
  @Environment(\.paper) private var paper

  init(_ label: String, tone: Color? = nil, disabled: Bool = false, action: @escaping () -> Void) {
    self.label = label
    self.tone = tone
    self.disabled = disabled
    self.action = action
  }

  var body: some View {
    Button(label, action: action)
      .font(.subheadline.weight(.medium))
      .foregroundStyle(tone ?? paper.accent)
      .disabled(disabled)
      .frame(minHeight: 44)
  }
}

/// the wide prominent button of a setup step, in the accent, a spinner while it works.
struct PrimaryButton: View {
  /// what it says.
  var label: String
  /// its SF Symbol, or nil.
  var symbol: String?
  /// whether its step is running.
  var working: Bool
  /// what it does.
  var action: () -> Void
  @Environment(\.paper) private var paper

  var body: some View {
    Button(action: action) {
      HStack(spacing: 8) {
        if working {
          ProgressView().tint(paper.onAccent)
        } else {
          if let symbol { Image(systemName: symbol) }
          Text(label).fontWeight(.semibold)
        }
      }
      .foregroundStyle(paper.onAccent)
      .frame(maxWidth: .infinity)
    }
    .buttonStyle(.borderedProminent)
    .controlSize(.large)
    .tint(paper.accent)
    .disabled(working)
    .padding(.top, 4)
  }
}

/// one passkey that unlocks mail: its name, when it was added, and Remove.
private struct PasskeyRow: View {
  var copy: SealedCopy
  var enabled: Bool
  var onRemove: () -> Void
  @Environment(\.paper) private var paper

  var body: some View {
    HStack(spacing: 12) {
      VStack(alignment: .leading, spacing: 2) {
        Text(copy.name.isEmpty ? "Passkey" : copy.name)
        Text("Added \(Date(epochMs: copy.addedAt).formatted(date: .abbreviated, time: .omitted))")
          .font(.subheadline).foregroundStyle(paper.textSecondary)
      }
      Spacer(minLength: 0)
      Button("Remove", role: .destructive, action: onRemove)
        .buttonStyle(.borderless)
        .foregroundStyle(paper.danger)
        .disabled(!enabled)
    }
  }
}

/// a plain bordered field with no autocorrect, outlined in the warning color on a problem.
struct PlainField: View {
  /// what it holds.
  @Binding var text: String
  /// its label, for VoiceOver and as the placeholder.
  var label: String
  /// whether its text has a problem.
  var problem = false
  /// whether it grows to several lines.
  var multiline = false
  @Environment(\.paper) private var paper

  var body: some View {
    Group {
      if multiline {
        TextField(label, text: $text, axis: .vertical).lineLimit(2...4)
      } else {
        TextField(label, text: $text)
      }
    }
    .font(.body)
    .textInputAutocapitalization(.never)
    .autocorrectionDisabled()
    .padding(14)
    .background(paper.field, in: RoundedRectangle(cornerRadius: 10))
    .overlay(
      RoundedRectangle(cornerRadius: 10).stroke(problem ? paper.danger : paper.border)
    )
    .accessibilityLabel(label)
  }
}

/// the recovery phrase shown once, numbered, with Copy and Continue, which pushes `PhraseCheck`.
private struct PhraseStep: View {
  var phrase: String
  var onContinue: () -> Void
  @Environment(\.paper) private var paper

  private var words: [String] { phrase.split(separator: " ").map(String.init) }

  var body: some View {
    let half = Pgp.phraseWords / 2
    EncryptionHeading("Your recovery phrase")
    EncryptionBody(
      "If you lose every passkey, these 8 words unlock your mail. This is the only time they're "
        + "shown.")
    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
      ForEach(0..<half, id: \.self) { row in
        GridRow {
          ForEach(0..<2, id: \.self) { column in
            let index = column * half + row
            HStack(spacing: 8) {
              Text("\(index + 1)").font(.footnote.monospacedDigit()).foregroundStyle(paper.faint)
                .frame(width: 20, alignment: .trailing)
              Text(index < words.count ? words[index] : "")
                .font(.body.weight(.medium))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
          }
        }
      }
    }
    .padding(16)
    .background(paper.card, in: RoundedRectangle(cornerRadius: 12))
    .overlay(RoundedRectangle(cornerRadius: 12).stroke(paper.border))
    .accessibilityElement(children: .combine)
    Button("Copy", systemImage: "doc.on.doc") {
      #if canImport(UIKit)
        // kept off other devices and out of the clipboard after a while.
        UIPasteboard.general.setItems(
          [["public.utf8-plain-text": phrase]],
          options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(120)])
      #endif
    }
    .buttonStyle(.bordered)
    .tint(paper.accent)
    PrimaryButton(label: "Continue", symbol: nil, working: false, action: onContinue)
  }
}

/// a pushed page asking for two of the phrase's words, with the words out of sight; a wrong word or
/// a failed save is told in an alert, as Files and Notes do, so the page doesn't move.
private struct PhraseCheck: View {
  /// the phrase being saved.
  var phrase: String
  /// the two word positions asked for, from 0.
  var positions: [Int]
  /// whether the save runs.
  var working: Bool
  /// why the save failed, cleared when its alert closes.
  @Binding var error: String?
  /// what the save button says.
  var finishLabel: String
  /// saves the phrase.
  var onFinish: () -> Void
  @State private var typed = ["", ""]
  @State private var wrongWord: String?
  @FocusState private var focused: Int?
  @Environment(\.paper) private var paper

  private var words: [String] { phrase.split(separator: " ").map(String.init) }

  private func finish() {
    focused = nil
    let wrong = positions.indices.first { index in
      typed[index].trimmingCharacters(in: .whitespaces).lowercased() != words[positions[index]]
    }
    if let wrong {
      wrongWord = "That's not word \(positions[wrong] + 1)."
    } else {
      onFinish()
    }
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 12) {
        EncryptionHeading("Check your recovery phrase")
        EncryptionBody("Type these two words from the phrase you saved.")
        ForEach(positions.indices, id: \.self) { index in
          VStack(alignment: .leading, spacing: 6) {
            // the field's own label goes once a word is typed, so this one stays above it.
            Text("Word \(positions[index] + 1)")
              .font(.subheadline).foregroundStyle(paper.textSecondary)
              .accessibilityHidden(true)
            PlainField(text: $typed[index], label: "Word \(positions[index] + 1)")
              .focused($focused, equals: index)
              .submitLabel(index == positions.count - 1 ? .done : .next)
              .onSubmit {
                if index == positions.count - 1 {
                  finish()
                } else {
                  focused = index + 1
                }
              }
          }
        }
        PrimaryButton(label: finishLabel, symbol: nil, working: working, action: finish)
          .disabled(typed.contains { $0.trimmingCharacters(in: .whitespaces).isEmpty })
      }
      .padding(.horizontal, 24)
      .padding(.vertical, 12)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .background(paper.page)
    .navigationTitle("Recovery phrase")
    .navigationBarTitleDisplayMode(.inline)
    .navigationBarBackButtonHidden(working)
    .alert(
      wrongWord ?? "",
      isPresented: Binding(get: { wrongWord != nil }, set: { if !$0 { wrongWord = nil } })
    ) {
      Button("OK", role: .cancel) {}
    } message: {
      Text("Go back to check your phrase.")
    }
    .alert(
      error ?? "", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })
    ) {
      Button("OK", role: .cancel) {}
    }
  }
}

/// the form that unlocks encrypted mail on this iPhone, by passkey or recovery phrase.
///
/// The phrase is checked word by word as it is typed, then takes a second of Argon2id with a
/// spinner. Used by Settings, the thread's locked messages and the composer.
struct UnlockForm: View {
  /// the session's mail.
  var model: MailModel
  /// the line under the heading.
  var intro: String
  /// what the phrase's button says.
  var phraseLabel: String
  /// called once unlocked, true when by the phrase.
  var onUnlocked: (Bool) -> Void
  /// hears when an unlock starts and ends.
  var onWorking: (Bool) -> Void = { _ in }
  /// whether the phrase waits behind "Use recovery phrase instead" while there are passkeys, as
  /// Android's unlock before a send.
  var passkeyFirst = false
  @State private var phrase = ""
  @State private var phraseAsked = false
  @State private var working = false
  @State private var error: String?
  @Environment(\.paper) private var paper

  private var parsed: ParsedPhrase { Pgp.parsePhrase(phrase) }

  private func unlock(byPhrase: Bool, _ action: @escaping @MainActor () async throws -> Void) {
    working = true
    error = nil
    Task {
      defer { working = false }
      do {
        try await action()
        onUnlocked(byPhrase)
      } catch {
        self.error = encryptionErrorText(error)
        if let passkey = error as? PasskeyError, passkey.problem != .canceled {
          phraseAsked = true
        }
      }
    }
  }

  var body: some View {
    let parsed = parsed
    EncryptionHeading("Unlock encrypted mail")
      .onChange(of: working) { _, now in onWorking(now) }
    EncryptionBody(intro)
    let hasPasskeys = !(model.encryption.record?.sealed.isEmpty ?? true)
    if hasPasskeys {
      PrimaryButton(label: "Use passkey", symbol: "person.badge.key", working: working) {
        unlock(byPhrase: false) { try await model.encryption.unlockWithPasskey() }
      }
    }
    if passkeyFirst && hasPasskeys && !phraseAsked {
      ErrorLine(error)
      Button("Use recovery phrase instead") { phraseAsked = true }
        .font(.subheadline.weight(.medium)).foregroundStyle(paper.accent)
        .frame(minHeight: 44).disabled(working)
    } else {
      phraseForm(parsed)
    }
  }

  @ViewBuilder private func phraseForm(_ parsed: ParsedPhrase) -> some View {
    let unknown = parsed.unknown.map { parsed.words[$0] }
    SectionLabel("Recovery phrase")
    PlainField(text: $phrase, label: "Recovery phrase", problem: !unknown.isEmpty, multiline: true)
    Group {
      if !unknown.isEmpty {
        Text("Not in the word list: \(unknown.joined(separator: ", "))")
          .foregroundStyle(paper.snooze)
      } else if parsed.words.count > Pgp.phraseWords {
        Text("The phrase has 8 words.").foregroundStyle(paper.snooze)
      } else {
        Text("\(parsed.words.count) of 8 words").foregroundStyle(paper.textSecondary)
      }
    }
    .font(.footnote)
    ErrorLine(error)
    Button {
      if let normalized = parsed.normalized {
        unlock(byPhrase: true) { try await model.encryption.unlockWithPhrase(normalized) }
      }
    } label: {
      HStack(spacing: 8) {
        if working {
          ProgressView().controlSize(.small)
          Text("Unlocking…")
        } else {
          Text(phraseLabel)
        }
      }
      .frame(maxWidth: .infinity)
    }
    .buttonStyle(.bordered)
    .controlSize(.large)
    .tint(paper.accent)
    .disabled(working || parsed.normalized == nil)
  }
}

/// the unlock prompt as a sheet, for the thread's locked messages and the composer's sends.
struct UnlockSheet: View {
  /// the session's mail.
  var model: MailModel
  /// the line under the heading.
  var intro: String
  /// what the phrase's button says.
  var phraseLabel: String
  /// called once unlocked.
  var onUnlocked: () -> Void
  @Environment(\.dismiss) private var dismiss
  @Environment(\.paper) private var paper

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 12) {
          UnlockForm(
            model: model, intro: intro, phraseLabel: phraseLabel,
            onUnlocked: { _ in
              dismiss()
              onUnlocked()
            }, passkeyFirst: true)
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .background(paper.page)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button(role: .close) { dismiss() }
        }
      }
    }
    .presentationDetents([.medium, .large])
  }
}
