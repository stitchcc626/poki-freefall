import BackgroundTasks
import Foundation

/// Background Processing (UIBackgroundModes "processing"): a BGProcessingTask iOS may run while
/// the iPhone is idle, for maintenance that needs no screen. Info.plist declares the mode and the
/// identifier "$(POKI_BUNDLE_ID).processing" next to the refresh task. Like BackgroundRefresh, the
/// identifier is read from Info.plist: a signer that renames the bundle id renames this entry too,
/// and a build without the entry registers nothing instead of ending at launch.
@MainActor
enum CapabilityBackgroundProcessing {
    /// The identifier ending in ".processing" in Info.plist; nil when this build does not declare it.
    static let id: String? = (Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String])?
        .first { $0.hasSuffix(".processing") }

    private static var registered = false

    static var isDeclared: Bool { id != nil }
    static var isRegistered: Bool { registered }

    /// Called once while the app starts, before it has finished launching: in PokiApp.init, right
    /// after BackgroundRefresh.register(...). `onRun` does the maintenance work and returns whether
    /// it finished before the task expired.
    static func register(onRun: @escaping @MainActor () async -> Bool) {
        guard let id, !registered else { return }
        registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: id, using: .main) { task in
            Task { @MainActor in
                // Ask for the next run first, as BackgroundTasks expects, then do the work.
                schedule()
                let work = Task { @MainActor in
                    let finished = await onRun()
                    task.setTaskCompleted(success: finished && !Task.isCancelled)
                }
                task.expirationHandler = {
                    work.cancel()
                }
            }
        }
    }

    /// Asks iOS for a run, no sooner than `earliest` seconds from now. iOS picks the actual time
    /// and may skip the request while the iPhone is busy or low on battery.
    static func schedule(earliest: TimeInterval = 15 * 60) {
        guard let id, registered else { return }
        let request = BGProcessingTaskRequest(identifier: id)
        request.requiresNetworkConnectivity = false
        request.requiresExternalPower = false
        request.earliestBeginDate = Date(timeIntervalSinceNow: earliest)
        try? BGTaskScheduler.shared.submit(request)
    }

    static func cancel() {
        guard let id else { return }
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: id)
    }
}
