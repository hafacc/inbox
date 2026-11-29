import Foundation

/// the labels to add and remove to mark a thread important or not; both empty when it already is.
public struct ImportantChange: Sendable, Hashable, Codable {
  /// label ids added.
  public let add: [String]
  /// label ids removed.
  public let remove: [String]

  /// makes a change from the labels it adds and removes.
  public init(add: [String], remove: [String]) {
    self.add = add
    self.remove = remove
  }
}

/// a list entry as focus mode sees it.
public enum FocusEntry: Sendable, Hashable {
  /// a thread on its own row, with its id and labels.
  case thread(id: String, labelIds: [String])
  /// a todo, with whether it is pinned.
  case todo(pinned: Bool)
  /// a bundle, with the threads it holds.
  case bundle(threadIds: [String])
}

/// sections with focus mode applied, and how many entries it hid.
public struct FocusResult<Section> {
  /// the sections still showing something.
  public let sections: [Section]
  /// rows hidden for not being pinned: threads, todos and bundles, one each.
  public let hidden: Int
}

extension FocusResult: Sendable where Section: Sendable {}
extension FocusResult: Equatable where Section: Equatable {}

/// focus mode and the important mark (`shared/src/focus.ts`).
public enum Focus {
  /// gmail's system label for threads it ranks important.
  public static let importantLabel = "IMPORTANT"
  /// the Gmail query naming pinned threads, added to the view's own query in focus mode.
  public static let query = "is:starred"

  /// returns whether a thread carrying `labelIds` is important.
  public static func isImportant(_ labelIds: [String]) -> Bool {
    labelIds.contains(importantLabel)
  }

  /// returns the label change that marks a thread important (`important` true) or not important.
  public static func importantChange(_ labelIds: [String], important: Bool) -> ImportantChange {
    if isImportant(labelIds) == important {
      return ImportantChange(add: [], remove: [])
    } else if important {
      return ImportantChange(add: [importantLabel], remove: [])
    } else {
      return ImportantChange(add: [], remove: [importantLabel])
    }
  }

  /// applies focus mode to a list's sections.
  ///
  /// Only pinned threads (Gmail's star) and pinned todos show, plus the open thread, alone or in
  /// its bundle, so unpinning it doesn't close it, and the focused thread while `heldPins` holds it
  /// pinned, so unpinning it doesn't hide it until focus leaves. Pinned threads never sit in
  /// bundles, so bundles are hidden. Sections left with nothing are dropped.
  public static func focusSections<Section, Entry>(
    _ sections: [Section], entries: WritableKeyPath<Section, [Entry]>,
    entryOf: (Entry) -> FocusEntry, openId: String?, heldPins: [String: Bool] = [:]
  ) -> FocusResult<Section> {
    var hidden = 0
    var kept: [Section] = []
    for section in sections {
      let shownEntries = section[keyPath: entries].filter { entry in
        if shown(entryOf(entry), openId: openId, heldPins: heldPins) {
          return true
        } else {
          hidden += 1
          return false
        }
      }
      if !shownEntries.isEmpty {
        var copy = section
        copy[keyPath: entries] = shownEntries
        kept.append(copy)
      }
    }
    return FocusResult(sections: kept, hidden: hidden)
  }

  /// returns the Gmail query focus mode lists the inbox with: the view's own and pinned threads.
  public static func focusQuery(_ viewQuery: String) -> String {
    let own = JavaScriptText.trim(viewQuery)
    return own.isEmpty ? query : "\(own) \(query)"
  }

  // whether focus mode shows an entry: pinned, or holding the open thread so unpinning it doesn't
  // close it.
  private static func shown(_ entry: FocusEntry, openId: String?, heldPins: [String: Bool])
    -> Bool
  {
    switch entry {
    case .thread(let id, let labelIds):
      return id == openId || labelIds.contains(Bundles.pinnedLabel) || heldPins[id] == true
    case .todo(let pinned):
      return pinned
    case .bundle(let threadIds):
      return openId.map { open in threadIds.contains(open) } ?? false
    }
  }
}
