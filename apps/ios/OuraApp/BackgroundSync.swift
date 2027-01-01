import BackgroundTasks
import Foundation

/// Asks iOS to wake the app for a sync. iOS picks the moment, based on battery, signal
/// and how often the app is used; the times here are only the earliest it may happen.
enum BackgroundSync {
    static let refreshID = "com.example.ouradacity.refresh", longID = "com.example.ouradacity.sync"

    static func register() {
        for id in [refreshID, longID] {
            BGTaskScheduler.shared.register(forTaskWithIdentifier: id, using: .main) { task in
                schedule()
                let work = Task { @MainActor in
                    let ok = await RingSync.shared.syncInBackground()
                    await HealthReader.shared.refresh()
                    if ok { await CoachFeed.recompute() } else { await Reminders.refresh() }
                    dlog("background", "\(id) ok=\(ok)")
                    task.setTaskCompleted(success: ok)
                }
                task.expirationHandler = {
                    Task { @MainActor in RingSync.shared.pause() }
                    _ = work
                }
            }
        }
    }

    static func schedule() {
        guard Keychain.loadKey() != nil else { return }
        let refresh = BGAppRefreshTaskRequest(identifier: refreshID)
        refresh.earliestBeginDate = Date(timeIntervalSinceNow: 2 * 3600)
        let long = BGProcessingTaskRequest(identifier: longID)
        long.earliestBeginDate = Date(timeIntervalSinceNow: 4 * 3600)
        for r in [refresh, long] as [BGTaskRequest] {
            do { try BGTaskScheduler.shared.submit(r) } catch { dlog("background", "schedule \(r.identifier): \(error)") }
        }
    }
}
