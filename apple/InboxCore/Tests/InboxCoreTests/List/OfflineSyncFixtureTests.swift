import Foundation
import Testing

@testable import InboxCore

@Suite struct OfflineSyncFixtureTests {
  let cases: JSONValue

  init() throws {
    cases = try fixture("offline-sync-fixtures.json")
  }

  @Test func mode() {
    for testCase in cases["mode"]?.arrayValue ?? [] {
      let mode = OfflineSync.syncMode(
        historyId: testCase["historyId"]?.stringValue,
        filled: testCase["filled"]?.boolValue ?? false)
      #expect(mode.rawValue == testCase["expect"]?.stringValue, caseName(testCase))
    }
  }

  @Test func history() throws {
    for testCase in cases["history"]?.arrayValue ?? [] {
      let read = try #require(HistoryRead(rawValue: testCase["read"]?.stringValue ?? ""))
      #expect(
        OfflineSync.afterHistory(read).rawValue == testCase["expect"]?.stringValue,
        caseName(testCase))
    }
  }

  @Test func after() throws {
    for testCase in cases["after"]?.arrayValue ?? [] {
      let before = try #require(testCase["before"]).decode(SyncState.self)
      let run = try #require(testCase["run"]).decode(SyncRun.self)
      let want = try #require(testCase["expect"]).decode(SyncState.self)
      #expect(OfflineSync.syncAfter(before, run: run) == want, caseName(testCase))
    }
  }

  @Test func dropsUnlisted() throws {
    for testCase in cases["dropsUnlisted"]?.arrayValue ?? [] {
      let mode = try #require(SyncMode(rawValue: testCase["run"]?["mode"]?.stringValue ?? ""))
      let drops = OfflineSync.dropsUnlisted(
        mode: mode, listed: testCase["run"]?["listed"]?.boolValue ?? false)
      #expect(drops == testCase["expect"]?.boolValue, caseName(testCase))
    }
  }

  @Test func settled() throws {
    let settled = try #require(cases["settled"]?.arrayValue)
    #expect(!settled.isEmpty)
    for testCase in settled {
      let before = try #require(testCase["before"]).decode(SyncState.self)
      let run = try #require(testCase["run"]).decode(SyncRun.self)
      let want = try #require(testCase["expect"]).decode(SyncState.self)
      #expect(OfflineSync.settledState(before, run: run) == want, caseName(testCase))
    }
  }

  @Test func replacesSaved() throws {
    let replaces = try #require(cases["replacesSaved"]?.arrayValue)
    #expect(!replaces.isEmpty)
    for testCase in replaces {
      let read = try #require(testCase["read"]?.stringValue)
      #expect(
        OfflineSync.replacesSaved(testCase["saved"]?.stringValue, read: read)
          == testCase["expect"]?.boolValue, caseName(testCase))
    }
  }

  @Test func savedListLabels() throws {
    let lists = try #require(cases["savedListLabels"]?.arrayValue)
    #expect(!lists.isEmpty)
    for testCase in lists {
      let labelIds = try #require(testCase["labelIds"]?.arrayValue).compactMap(\.stringValue)
      let want = testCase["expect"]?.arrayValue?.compactMap(\.stringValue)
      let labels = OfflineSync.savedListLabels(
        labelIds: labelIds, query: testCase["query"]?.stringValue,
        includeSpamTrash: testCase["includeSpamTrash"]?.boolValue ?? false)
      #expect(labels == want, caseName(testCase))
    }
  }
}
