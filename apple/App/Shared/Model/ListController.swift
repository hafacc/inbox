import Foundation
import InboxCore
import Observation

/// what a list shows besides its sections: which bundles Gmail has more of and which are
/// fetching their next page.
struct ListSupply: Hashable {
  /// the list's sections.
  var sections: [MailSection]
  /// bundle labels Gmail has more inbox threads of than were fetched.
  var bundlesWithMore: Set<String> = []
  /// bundle labels whose next page is on its way.
  var bundlesLoading: Set<String> = []
}

/// one list's use, driven by InboxCore's `ListState` as Android's `ThreadList` is.
///
/// it holds the rows in order, the open bundle and its "Show N more", the open thread, selection
/// and the row the screen keeps in place. The screen gives it the list's sections (`supply`) before
/// each event.
@MainActor
@Observable
final class ListController {
  /// the list's state as last stepped.
  private(set) var state = ListState<ListItem, ListItem>() {
    didSet { onStep?() }
  }
  private var supplied: ListSupply?
  /// called after each step of the state.
  @ObservationIgnored var onStep: (() -> Void)?

  /// a list with nothing laid out yet.
  init() {}

  /// the state as `supply` lays it out, without keeping it: what the screen draws.
  func shown(_ supply: ListSupply) -> ListState<ListItem, ListItem> {
    supply == supplied ? state : state.step(.layout(Self.layout(supply)))
  }

  /// take `supply` as the list's layout when it changed.
  func supply(_ supply: ListSupply) {
    guard supply != supplied else { return }
    supplied = supply
    state = state.step(.layout(Self.layout(supply)))
  }

  /// apply `event` to the list as `supply` lays it out; returns the work it asks of the app.
  @discardableResult
  func send(_ event: ListEvent<ListItem, ListItem>, supply: ListSupply? = nil) -> ListEffect? {
    if let supply { self.supply(supply) }
    state = state.step(event)
    return state.effect
  }

  /// select exactly `keys` (those the list shows as rows), in that order.
  func select(_ keys: [String]) {
    var next = state.step(.clearSelection)
    for key in keys { next = next.step(.pick(key: key, range: false)) }
    state = next
  }

  // the sections as `ListState` takes them; a bundle's threads and todos keep their rows.
  private static func layout(_ supply: ListSupply) -> [LayoutSection<ListItem, ListItem>] {
    supply.sections.map { section in
      LayoutSection(
        key: section.id, title: section.title, doneAll: section.canDoneAll,
        entries: section.items.map { item in
          switch item {
          case .thread(let thread, _, _): .thread(LayoutThread(id: thread.id, data: item))
          case .todo(let todo, _): .todo(LayoutTodo(id: todo.id, data: item))
          case .bundle(let label, let items):
            .bundle(
              LayoutBundle(
                labelId: label.id, items: items.compactMap(layoutItem),
                more: supply.bundlesWithMore.contains(label.id),
                loading: supply.bundlesLoading.contains(label.id)))
          }
        })
    }
  }

  private static func layoutItem(_ item: ListItem) -> LayoutItem<ListItem, ListItem>? {
    switch item {
    case .thread(let thread, _, _): .thread(LayoutThread(id: thread.id, data: item))
    case .todo(let todo, _): .todo(LayoutTodo(id: todo.id, data: item))
    case .bundle: nil
    }
  }
}
