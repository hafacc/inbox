import Foundation
import Testing

@testable import InboxCore

@Test func settingsReadDefaultsForWhatIsMissingOrMalformed() {
  let settings = AccountSettings(fields: [
    "theme": .string("neon"), "varySendMaxMinutes": .number(90), "showTodos": .bool(false),
    "images": .string("always"),
  ])
  #expect(settings.theme == "green")
  #expect(settings.varySendMaxMinutes == 30)
  #expect(settings.showTodos == false)
  #expect(settings.images == .always)
  #expect(settings.varySendTimes)
  #expect(!settings.quietBundles)
  #expect(!settings.sendMarksDone)
}

@Test func sendMarksDoneReadsAndWrites() {
  let settings = AccountSettings(fields: ["sendMarksDone": .bool(true)])
  #expect(settings.sendMarksDone)
  #expect(settings.fields["sendMarksDone"] == .bool(true))
  #expect(AccountSettings(fields: ["sendMarksDone": .string("on")]).sendMarksDone == false)
}

@Test func imageSendersKeepOnlyTrueEntries() {
  let settings = AccountSettings(fields: [
    "imageSenders": .object(["a@example.com": .bool(true), "b@example.com": .bool(false)])
  ])
  #expect(settings.imageSenders == ["a@example.com"])
}

@Test func snoozeDropsAMalformedTime() {
  let doc = ThreadSnoozeDoc(fields: [
    "snoozeUntil": .string("tomorrow"), "snoozeWatermark": .string("9"),
  ])
  #expect(doc.snoozeUntil == nil)
  #expect(doc.snoozeWatermark == "9")
}

@Test func outboxNeedsADraftAndATime() {
  #expect(OutboxDoc(id: "o", fields: ["draftId": .string("d")]) == nil)
  let send = OutboxDoc(
    id: "o",
    fields: [
      "draftId": .string("d"), "sendAt": .number(10), "status": .string("failed"),
      "error": .object(["message": .string("Refused")]),
    ])
  #expect(send?.status == .failed)
  #expect(send?.errorMessage == "Refused")
}
