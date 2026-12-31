// back as the apps follow it: it closes the layer opened last, then returns to the view shown
// before, and at the first view with nothing open it leaves the app. Ported from
// shared/src/back-stack.ts; runs shared/testdata/back-stack-fixtures.json.

/// a layer over a view that Back closes before it leaves the view: `menu` is the side menu, a
/// menu, a sheet or one of its steps, or a dialog; `todo` a todo being edited.
public enum BackLayer: String, Sendable, Hashable, Codable, CaseIterable {
  /// a menu, sheet or dialog.
  case menu
  /// the open thread.
  case thread
  /// a todo being edited.
  case todo
  /// the selection.
  case selection
  /// the open bundle.
  case bundle
  /// search.
  case search
}

/// something that changes what Back goes back through.
public enum BackEvent: Sendable, Hashable {
  /// a layer opened; one already open keeps its place.
  case open(BackLayer)
  /// a layer closed by other means than Back (its X, Escape, an action that ends it).
  case close(BackLayer)
  /// the app shows another view, by key; the app closes the layers the move ends itself.
  case view(String)
  /// the user pressed Back.
  case back
}

/// what Back does: close a layer, show the view before, or leave the app.
public enum BackEffect: Sendable, Hashable {
  /// close a layer.
  case close(BackLayer)
  /// show a view.
  case view(String)
  /// leave the app.
  case leave
}

/// how the views move from the current one to the next, given the view shown before.
public enum ViewStep: String, Sendable, Hashable, Codable {
  /// no move.
  case none
  /// back to the view before.
  case back
  /// the current view replaced.
  case replace
  /// a new view on top.
  case push
}

/// what Back goes back through.
public struct BackStack: Sendable, Hashable {
  /// view keys in the order shown, the current one last.
  public let views: [String]
  /// the open layers in the order they opened, the top one last.
  public let layers: [BackLayer]

  // views of this kind replace one another rather than stacking: searches.
  private static let replacingKind = "search"

  /// a back stack.
  public init(views: [String], layers: [BackLayer]) {
    self.views = views
    self.layers = layers
  }

  /// what Back goes back through when the app starts on a view.
  public static func start(_ view: String) -> BackStack {
    BackStack(views: [view], layers: [])
  }

  private static func kindOf(_ view: String) -> Substring {
    view.split(separator: ":", omittingEmptySubsequences: false).first ?? Substring(view)
  }

  /// how the views follow a move to `next`: back to the view before (`previous`) when it is that
  /// one, a rewrite of the current one from one search to another, else a new one on top.
  public static func viewStep(previous: String?, current: String, next: String) -> ViewStep {
    if current == next {
      return .none
    } else if previous == next {
      return .back
    } else if kindOf(current) == replacingKind && kindOf(next) == replacingKind {
      return .replace
    } else {
      return .push
    }
  }

  /// the views after a move to `next` (see `viewStep`).
  public static func viewsAfter(_ views: [String], next: String) -> [String] {
    guard let current = views.last else { return [next] }
    let previous = views.count >= 2 ? views[views.count - 2] : nil
    switch viewStep(previous: previous, current: current, next: next) {
    case .none: return views
    case .back: return Array(views.dropLast())
    case .replace: return views.dropLast() + [next]
    case .push: return views + [next]
    }
  }

  /// the stack after `event`, and for Back what it does (nil for any other event).
  public func step(_ event: BackEvent) -> (stack: BackStack, effect: BackEffect?) {
    switch event {
    case .open(let layer):
      if layers.contains(layer) {
        return (self, nil)
      } else {
        return (BackStack(views: views, layers: layers + [layer]), nil)
      }
    case .close(let layer):
      return (BackStack(views: views, layers: layers.filter { open in open != layer }), nil)
    case .view(let view):
      return (BackStack(views: Self.viewsAfter(views, next: view), layers: layers), nil)
    case .back:
      if let top = layers.last {
        return (BackStack(views: views, layers: Array(layers.dropLast())), .close(top))
      } else if views.count >= 2 {
        return (
          BackStack(views: Array(views.dropLast()), layers: layers), .view(views[views.count - 2])
        )
      } else {
        return (self, .leave)
      }
    }
  }
}
