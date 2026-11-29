import BackgroundTasks
import UIKit

/// sends changes waiting for Gmail while the app isn't on screen, as Android's `FlushWorker`:
/// coming on screen sends them, leaving the screen asks iOS for a little time to finish, and a
/// change that has to wait (offline, a usage limit) asks for a background task that needs the
/// network.
///
/// iOS runs that task when it chooses (often only once the phone is idle), not as soon as the
/// network is back as Android's WorkManager does, so a change can wait until the app is next
/// opened.
@MainActor
final class ChangeFlush {
  /// the app's one instance.
  static let shared = ChangeFlush()
  /// the background task's identifier, listed in `Info-iOS.plist`.
  static let sendTask = "cc.hafa.inbox.sendChanges"
  // how long leaving the screen keeps sending.
  private static let leavingWait: Duration = .seconds(20)

  private weak var app: AppModel?
  private var watching: [NSObjectProtocol] = []

  /// registers the background task, at launch.
  ///
  /// out of time, the task ends at once as unfinished and is asked for again; what was sent
  /// stays sent.
  func registerTask() {
    BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.sendTask, using: .main) { task in
      let finish = TaskFinish(task)
      let work = Task { @MainActor in
        finish.complete(await ChangeFlush.shared.run())
      }
      task.expirationHandler = {
        work.cancel()
        finish.complete(false)
        Task { @MainActor in ChangeFlush.shared.schedule() }
      }
    }
  }

  /// follow `app`: send when it comes on screen, and finish sending as it leaves.
  func attach(_ app: AppModel) {
    self.app = app
    let center = NotificationCenter.default
    watching = [
      center.addObserver(
        forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
      ) { _ in
        Task { @MainActor in await ChangeFlush.shared.app?.mail?.sendQueued() }
      },
      center.addObserver(
        forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
      ) { _ in
        Task { @MainActor in await ChangeFlush.shared.leaving() }
      },
    ]
  }

  /// follow a session's mail: a change that has to wait asks for the background task.
  func follow(_ model: MailModel) {
    model.onPendingChanges = { [weak self] in self?.schedule() }
    model.sending.onScreen = { UIApplication.shared.applicationState == .active }
  }

  // keeps sending for a short while after the app leaves the screen.
  private func leaving() async {
    guard let model = app?.mail else { return }
    let application = UIApplication.shared
    let background = BackgroundTime()
    background.id = application.beginBackgroundTask { background.end() }
    _ = await model.sendQueued(within: Self.leavingWait)
    background.end()
  }

  // one background run; whether nothing is left. Signed out, there is nothing to send.
  private func run() async -> Bool {
    guard let model = app?.mail else { return true }
    await model.queueReady()
    let sent = await model.sendQueued()
    if !sent { schedule() }
    return sent
  }

  private func schedule() {
    let request = BGProcessingTaskRequest(identifier: Self.sendTask)
    request.requiresNetworkConnectivity = true
    try? BGTaskScheduler.shared.submit(request)
  }
}

/// a background task's end, told to iOS once: by the run, or by running out of time first.
final class TaskFinish: @unchecked Sendable {
  private let lock = NSLock()
  private var task: BGTask?

  /// the end of `task`.
  init(_ task: BGTask) {
    self.task = task
  }

  /// end the task as `success` said, unless it ended already.
  func complete(_ success: Bool) {
    let pending = lock.withLock {
      let pending = task
      task = nil
      return pending
    }
    pending?.setTaskCompleted(success: success)
  }
}

// the time iOS gave the app to finish after leaving the screen, ended once.
@MainActor
private final class BackgroundTime {
  var id = UIBackgroundTaskIdentifier.invalid

  func end() {
    guard id != .invalid else { return }
    UIApplication.shared.endBackgroundTask(id)
    id = .invalid
  }
}
