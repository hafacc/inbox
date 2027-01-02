import Foundation

/// a link in one line of the composer's runs, offsets in UTF-16 units of the line's text.
public struct RunLink: Sendable, Hashable {
  /// where it starts.
  public let start: Int
  /// where it ends (exclusive).
  public let end: Int
  /// its words.
  public let text: String
  /// where it leads.
  public let href: String

  /// make a link.
  public init(start: Int, end: Int, text: String, href: String) {
    self.start = start
    self.end = end
    self.text = text
    self.href = href
  }
}

/// what the link dialog is for.
public enum LinkMode: String, Sendable, Hashable, Codable {
  /// an existing link.
  case edit
  /// the selected text, to make a link.
  case selection
  /// a new link at the caret.
  case insert
}

/// what the link dialog is for, where in the line, and the text and address it starts with.
public struct LinkRequest: Sendable, Hashable {
  /// what it is for.
  public let mode: LinkMode
  /// where it starts, in UTF-16 units.
  public let start: Int
  /// where it ends (exclusive), in UTF-16 units.
  public let end: Int
  /// the words it starts with.
  public let text: String
  /// the address it starts with; empty for a new link.
  public let href: String

  /// make a request.
  public init(mode: LinkMode, start: Int, end: Int, text: String, href: String) {
    self.mode = mode
    self.start = start
    self.end = end
    self.text = text
    self.href = href
  }
}

/// adding, editing and removing a link in one line of the composer's runs, as web's editor
/// commands do (`web/src/lib/compose/rich-doc.ts`, Android's `RichLinks.kt`).
public enum RichLinks {
  /// the links of `runs`, in order: neighboring runs with the same address are one link.
  public static func runLinks(_ runs: [RichRun]) -> [RunLink] {
    var links: [RunLink] = []
    var offset = 0
    for run in runs {
      let end = offset + run.text.utf16.count
      if let href = run.href {
        if let last = links.last, last.end == offset, last.href == href {
          links[links.count - 1] = RunLink(
            start: last.start, end: end, text: last.text + run.text, href: href)
        } else {
          links.append(RunLink(start: offset, end: end, text: run.text, href: href))
        }
      }
      offset = end
    }
    return links
  }

  /// the link of `runs` around `offset`, from just before its first letter to just after its
  /// last; nil if none.
  public static func runLinkAround(_ runs: [RichRun], offset: Int) -> RunLink? {
    let links = runLinks(runs)
    return links.first { link in offset >= link.start && offset < link.end }
      ?? links.first { link in offset == link.end }
  }

  /// what the link button opens the dialog for, with `start` to `end` selected in the line of
  /// `runs`.
  public static func linkRequest(_ runs: [RichRun], start: Int, end: Int) -> LinkRequest {
    if let link = runLinkAround(runs, offset: start) {
      return LinkRequest(
        mode: .edit, start: link.start, end: link.end, text: link.text, href: link.href)
    } else if end > start {
      let units = Array(runs.map(\.text).joined().utf16)
      return LinkRequest(
        mode: .selection, start: start, end: end,
        text: JavaScriptText.string(units[start..<end]), href: "")
    } else {
      return LinkRequest(mode: .insert, start: start, end: start, text: "", href: "")
    }
  }

  private static func withText(_ run: RichRun, _ text: String) -> RichRun {
    RichRun(text: text, marks: run.marks, href: run.href)
  }

  // `runs` cut at `at` of their text, so a run starts there.
  private static func splitAt(_ runs: [RichRun], _ at: Int) -> [RichRun] {
    var out: [RichRun] = []
    var offset = 0
    for run in runs {
      let units = Array(run.text.utf16)
      let end = offset + units.count
      if at > offset && at < end {
        out.append(withText(run, JavaScriptText.string(units[0..<(at - offset)])))
        out.append(withText(run, JavaScriptText.string(units[(at - offset)...])))
      } else {
        out.append(run)
      }
      offset = end
    }
    return out
  }

  // `runs` with each in `start` to `end` changed by `change`, and those before and after kept.
  private static func mapRange(
    _ runs: [RichRun], _ start: Int, _ end: Int, _ change: (RichRun) -> RichRun
  ) -> [RichRun] {
    var offset = 0
    return splitAt(splitAt(runs, start), end).map { run in
      let at = offset
      offset += run.text.utf16.count
      return at >= start && at < end ? change(run) : run
    }
  }

  /// the line of `runs` once the link dialog for `request` is saved with `text` and `typedHref`.
  ///
  /// the selected text linked, a new link put in at the caret, or the edited link's words replaced
  /// (with the styles its first letter had). A link to anything but an http, https or mailto
  /// address isn't saved: `runs` come back as they were.
  public static func saveLink(
    _ runs: [RichRun], request: LinkRequest, text: String, typedHref: String
  ) -> [RichRun] {
    guard let href = WebLinks.safeHref(typedHref) else { return runs }
    switch request.mode {
    case .selection:
      return RichText.normalizeRuns(
        mapRange(runs, request.start, request.end) { run in
          RichRun(text: run.text, marks: run.marks, href: href)
        })
    case .insert:
      let split = splitAt(runs, request.start)
      var offset = 0
      var at = split.count
      for (index, run) in split.enumerated() {
        if offset >= request.start {
          at = index
          break
        }
        offset += run.text.utf16.count
      }
      return RichText.normalizeRuns(
        Array(split[0..<at]) + [RichRun(text: text, href: href)] + Array(split[at...]))
    case .edit:
      guard let link = runLinkAround(runs, offset: request.start) else { return runs }
      var offset = 0
      var before: [RichRun] = []
      var after: [RichRun] = []
      var marks: [RichMark]? = nil
      for run in splitAt(splitAt(runs, link.start), link.end) {
        let at = offset
        offset += run.text.utf16.count
        if at < link.start {
          before.append(run)
        } else if at >= link.end {
          after.append(run)
        } else if marks == nil {
          marks = run.marks
        }
      }
      return RichText.normalizeRuns(
        before + [RichRun(text: text, marks: marks ?? [], href: href)] + after)
    }
  }

  /// the line of `runs` with `link` turned back into plain text, its words kept.
  public static func removeLink(_ runs: [RichRun], link: RunLink) -> [RichRun] {
    RichText.normalizeRuns(
      mapRange(runs, link.start, link.end) { run in RichRun(text: run.text, marks: run.marks) })
  }
}
