import Foundation

/// which labels fold a thread into a bundle as new mail arrives, for the apps and the server's
/// choice not to notify about bundled mail (`shared/src/arrival-bundles.ts`).
public enum ArrivalBundles {
  /// the label the apps pin a thread with (the inbox's pinned list is its own list of this label).
  public static let pinnedLabel = "STARRED"

  private static let bundledCategories: Set<String> = [
    "CATEGORY_PROMOTIONS", "CATEGORY_SOCIAL", "CATEGORY_UPDATES", "CATEGORY_FORUMS",
  ]

  /// returns the labels that could fold a thread into a bundle as new mail arrives.
  ///
  /// its user labels (`Label_` ids) and categories other than Primary, without those whose bundling
  /// is off. None for a pinned (starred) thread, which never sits in a bundle.
  public static func arrivalBundleLabels(_ threadLabels: [String], bundleOff: [String])
    -> [String]
  {
    if threadLabels.contains(pinnedLabel) {
      return []
    } else {
      return threadLabels.filter { label in
        (label.hasPrefix("Label_") || bundledCategories.contains(label))
          && !bundleOff.contains(label)
      }
    }
  }

  /// returns whether new mail in a thread with these labels counts as bundled, as the server
  /// judges it: it has any of its `arrivalBundleLabels`, however many inbox threads carry them.
  public static func bundledOnArrival(_ threadLabels: [String], bundleOff: [String]) -> Bool {
    !arrivalBundleLabels(threadLabels, bundleOff: bundleOff).isEmpty
  }

  /// returns whether a thread or todo coming back from its snooze counts as bundled: it isn't
  /// pinned and one of its labels is one that bundles (`bundleLabelIds`).
  public static func bundledOnWake(_ labelIds: [String], pinned: Bool, bundleLabelIds: [String])
    -> Bool
  {
    !pinned && labelIds.contains { id in bundleLabelIds.contains(id) }
  }
}
