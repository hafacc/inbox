import BackgroundTasks
import UIKit
import os

/// keeps the saved copy of mail in step while the app is closed, as Android's `SavedMailWorker`:
/// a background refresh about every hour syncs it (its first fill only on a network that isn't
/// metered), and coming on screen syncs it too.
@MainActor
final class SavedMailRefresh {
  /// the app's one instance.
  static let shared = SavedMailRefresh()
  /// the background refresh's identifier, listed in `Info-iOS.plist`.
  static let refreshTask = "cc.hafa.inbox.savedMailSync"
  private static let every: TimeInterval = 60 * 60

  private weak var app: AppModel?
  private var watching: NSObjectProtocol?

  /// register the background refresh, at launch.
  func registerRefresh() {
    BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.refreshTask, using: .main) {
      task in
      // ended once: by the sync, or at once when the time runs out, whatever is still running.
      let ended = OSAllocatedUnfairLock(initialState: false)
      let end = { (success: Bool) in
        if ended.withLock({ done in
          defer { done = true }
          return !done
        }) {
          task.setTaskCompleted(success: success)
        }
      }
      let work = Task { @MainActor in
        end(await SavedMailRefresh.shared.run())
      }
      task.expirationHandler = {
        work.cancel()
        end(false)
      }
    }
  }

  /// follow `app`: sync when it comes on screen, and keep the hourly refresh asked for while
  /// signed in.
  func attach(_ app: AppModel) {
    self.app = app
    watching = NotificationCenter.default.addObserver(
      forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
    ) { _ in
      Task { @MainActor in
        guard let model = SavedMailRefresh.shared.model else { return }
        SavedMailRefresh.shared.schedule()
        await model.syncSavedMail()
      }
    }
    if model != nil { schedule() }
  }

  private var model: MailModel? {
    if let model = app?.mail, model.backend is GoogleBackend {
      return model
    } else {
      return nil
    }
  }

  // one refresh's sync; whether it came back whole. Signed out, it ends the refreshes.
  private func run() async -> Bool {
    guard let model else { return true }
    schedule()
    return await model.settleSavedMail()
  }

  private func schedule() {
    let request = BGAppRefreshTaskRequest(identifier: Self.refreshTask)
    request.earliestBeginDate = Date(timeIntervalSinceNow: Self.every)
    try? BGTaskScheduler.shared.submit(request)
  }
}
