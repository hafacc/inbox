import Foundation
import Testing

@testable import InboxCore

/// epoch ms for an ISO instant such as `2026-11-04T06:30:00Z`.
func epochMs(_ iso: String) -> Int64? {
  ISO8601DateFormatter().date(from: iso).map { date in
    Int64((date.timeIntervalSince1970 * 1000).rounded())
  }
}

@Suite struct SearchFixtureTests {
  let cases: JSONValue

  init() throws {
    cases = try fixture("search-fixtures.json")
  }

  @Test func help() throws {
    let help = try #require(cases["help"])
    let operators = try #require(help["operators"]?.arrayValue)
    #expect(operators.count == Search.operators.count)
    for (entry, searchOperator) in zip(operators, Search.operators) {
      #expect(entry["operator"]?.stringValue == searchOperator.rawValue)
      #expect(entry["detail"]?.stringValue == Search.operatorDetail(searchOperator))
      #expect(entry["example"]?.stringValue == Search.operatorExample(searchOperator))
    }
    #expect(
      help["common"]?.arrayValue?.compactMap(\.stringValue)
        == Search.commonOperators.map(\.rawValue))
    let own = try #require(help["own"]?.arrayValue)
    #expect(own.compactMap { entry in entry["term"]?.stringValue } == Search.ownTerms.map(\.term))
    #expect(
      own.compactMap { entry in entry["detail"]?.stringValue } == Search.ownTerms.map(\.detail))
  }

  @Test func parse() throws {
    for testCase in try fixtureCases(cases, "parse") {
      let text = try #require(testCase["text"]?.stringValue)
      let parsed = Search.parseQuery(
        text, cursor: testCase["cursor"]?.intValue, tags: testCase["tags"]?.boolValue ?? false)
      let expected = try #require(testCase["expect"]).decode(ParsedQuery.self)
      #expect(parsed == expected, caseName(testCase))
    }
  }

  @Test func format() throws {
    for testCase in try fixtureCases(cases, "format") {
      let chip = try #require(testCase["chip"]).decode(SearchChip.self)
      #expect(Search.formatChip(chip) == testCase["expect"]?.stringValue)
    }
  }

  @Test func query() throws {
    for testCase in try fixtureCases(cases, "query") {
      let chips = try #require(testCase["chips"]).decode([SearchChip].self)
      let free = try #require(testCase["free"]?.stringValue)
      #expect(Search.queryText(chips, free: free) == testCase["expect"]?.stringValue)
    }
  }

  @Test func gmailQuery() throws {
    for testCase in try fixtureCases(cases, "gmailQuery") {
      let chips = try #require(testCase["chips"]).decode([SearchChip].self)
      let free = try #require(testCase["free"]?.stringValue)
      #expect(Search.gmailQueryText(chips, free: free) == testCase["expect"]?.stringValue)
    }
  }

  @Test func completions() throws {
    for testCase in try fixtureCases(cases, "completions") {
      let context = try #require(testCase["context"]).decode(SearchCompletionContext.self)
      let options = SearchCompletionOptions(
        now: try #require(testCase["now"]?.stringValue.flatMap(epochMs)),
        timeZone: try #require(
          testCase["timeZone"]?.stringValue.flatMap { name in TimeZone(identifier: name) }),
        labels: try testCase["labels"]?.decode([String].self) ?? [],
        contacts: try testCase["contacts"]?.decode([Mailbox].self) ?? [])
      let expected = try #require(testCase["expect"]).decode([SearchCandidate].self)
      #expect(Search.completions(context, options: options) == expected, caseName(testCase))
    }
  }

  @Test func apply() throws {
    for testCase in try fixtureCases(cases, "apply") {
      let edit = Search.applyCompletion(
        try #require(testCase["text"]?.stringValue),
        context: try #require(testCase["context"]).decode(SearchCompletionContext.self),
        candidate: try #require(testCase["candidate"]).decode(SearchCandidate.self))
      #expect(
        edit == (try #require(testCase["expect"]).decode(SearchEdit.self)), caseName(testCase))
    }
  }

  @Test func unchip() throws {
    for testCase in try fixtureCases(cases, "unchip") {
      let unchipped = Search.unchip(
        try #require(testCase["chips"]).decode([SearchChip].self),
        index: try #require(testCase["index"]?.intValue),
        free: try #require(testCase["free"]?.stringValue))
      #expect(unchipped == (try #require(testCase["expect"]).decode(UnchippedQuery.self)))
    }
  }

  @Test func local() throws {
    for testCase in try fixtureCases(cases, "local") {
      let chip = try #require(testCase["chip"]).decode(SearchChip.self)
      #expect(Search.isLocalChip(chip) == testCase["expect"]?.boolValue, "\(chip)")
    }
  }

  @Test func awaitsValue() throws {
    for testCase in try fixtureCases(cases, "awaitsValue") {
      let parsed = Search.parseQuery(
        try #require(testCase["text"]?.stringValue), cursor: testCase["cursor"]?.intValue)
      #expect(
        Search.awaitsValue(parsed.context) == testCase["expect"]?.boolValue, caseName(testCase))
    }
  }

  @Test func withoutOperator() throws {
    for testCase in try fixtureCases(cases, "withoutOperator") {
      let parsed = Search.parseQuery(
        try #require(testCase["text"]?.stringValue), cursor: testCase["cursor"]?.intValue)
      let context = try #require(parsed.context, caseName(testCase))
      #expect(
        Search.withoutOperator(parsed.free, context: context) == testCase["expect"]?.stringValue,
        caseName(testCase))
    }
  }
}
