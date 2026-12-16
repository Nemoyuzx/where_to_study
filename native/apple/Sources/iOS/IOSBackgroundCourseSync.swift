#if os(iOS)
import BackgroundTasks
import Foundation

@MainActor
final class IOSBackgroundCourseSyncCoordinator {
    static let shared = IOSBackgroundCourseSyncCoordinator()

    private weak var scheduler: CourseSyncScheduler?
    private var registered = false

    func registerBackgroundTask() {
        guard !registered else { return }
        registered = true
        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: CourseSyncBackgroundTask.identifier,
            using: nil
        ) { task in
            guard let refreshTask = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            Task { @MainActor in
                await IOSBackgroundCourseSyncCoordinator.shared.handleAppRefresh(refreshTask)
            }
        }
    }

    func attach(scheduler: CourseSyncScheduler) {
        self.scheduler = scheduler
    }

    func scheduleRefresh(earliestBeginDate: Date?) {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: CourseSyncBackgroundTask.identifier)
        guard let earliestBeginDate else { return }
        let request = BGAppRefreshTaskRequest(identifier: CourseSyncBackgroundTask.identifier)
        request.earliestBeginDate = earliestBeginDate
        try? BGTaskScheduler.shared.submit(request)
    }

    private func handleAppRefresh(_ task: BGAppRefreshTask) async {
        guard let scheduler else {
            // Fall back to a direct Teaching Cloud refresh if the UI root has not attached yet.
            let config = CourseAutoSyncSettings.loadConfiguration(defaults: .standard)
            guard config.backgroundAutoRefreshEnabled,
                  !CourseAutoSyncSettings.isTeachingCloudAuthPaused(defaults: .standard)
            else {
                task.setTaskCompleted(success: true)
                return
            }
            let fallbackInterval = TimeInterval(config.backgroundRefreshIntervalMinutes * 60)
            scheduleRefresh(earliestBeginDate: Date().addingTimeInterval(fallbackInterval))
            let work = Task { () -> Bool in
                do {
                    let result = try await UCloudAssignmentClient.shared.fetchAssignmentResult(force: true)
                    guard !Task.isCancelled, !result.partial && !result.retainingPrevious else { return false }
                    if result.fromCache { return true }
                    let fetchedAt = QMplusSnapshotPolicy.utcDate(result.fetchedAt) ?? .now
                    CourseAutoSyncSettings.setTeachingCloudAuthPaused(false, defaults: .standard)
                    CourseAutoSyncSettings.saveLastSuccessfulSyncAt(fetchedAt, for: .teachingCloud, defaults: .standard)
                    return true
                } catch is CancellationError {
                    return false
                } catch {
                    guard !Task.isCancelled else { return false }
                    switch CourseSyncPolicy.classifyTeachingCloudError(error) {
                    case .authExpired:
                        CourseAutoSyncSettings.setTeachingCloudAuthPause(requiresMFA: false, defaults: .standard)
                    case .requiresMFA:
                        CourseAutoSyncSettings.setTeachingCloudAuthPause(requiresMFA: true, defaults: .standard)
                        CourseSyncSystemNotifier.postMFARequired(source: .teachingCloud, defaults: .standard)
                    case .synced, .cacheHit, .skipped, .networkError:
                        break
                    }
                    return false
                }
            }
            task.expirationHandler = { work.cancel() }
            let success = await work.value
            task.setTaskCompleted(success: success)
            return
        }

        // Schedule the next BGAppRefreshTask up front using the scheduler's current policy.
        let nextInterval = CourseSyncPolicy.effectiveInterval(
            configuration: scheduler.configuration,
            isForeground: false,
            hasNearDeadline: scheduler.hasNearDeadlineAcceleration
        )
        if let nextInterval {
            scheduleRefresh(earliestBeginDate: Date().addingTimeInterval(nextInterval))
        }

        let work = Task { @MainActor () -> Bool in
            await scheduler.triggerSync(.iosBackgroundAppRefresh)
        }
        task.expirationHandler = { work.cancel() }
        let success = await work.value
        if let updatedNext = scheduler.nextScheduledSyncAt {
            scheduleRefresh(earliestBeginDate: updatedNext)
        }
        task.setTaskCompleted(success: success)
    }
}
#endif
