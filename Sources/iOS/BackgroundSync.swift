#if os(iOS)
import BackgroundTasks
import Foundation

/// 后台刷新：把"拉取 → 去重 → 投递"搬到系统给的后台时间片里。
///
/// 注意这是**尽力而为**的机制：系统会根据使用频率、电量、低数据模式调整调度，
/// 所以它只作为 APNs 之外的补充，真正的保底是"下次前台/重连时全量补发"。
///
/// 两个标识拆开调度：通知同步优先拿时间片，演出刷新另排一条，互不挤占。
enum BackgroundSync {

    static let refreshIdentifier = "im.yufei.zhongmiao.refresh"
    static let showsIdentifier = "im.yufei.zhongmiao.refresh.shows"

    /// 后台时间片通常只有二三十秒；到点主动取消未完成的网络请求，
    /// 让 `NotificationEngine` 把已经拿到的结果合并、落库并收尾。
    private static let softDeadline: Duration = .seconds(20)

    /// BGTask 不是 Sendable，用一个受控包装跨隔离域传递。
    private final class TaskHandle: @unchecked Sendable {
        private let task: BGAppRefreshTask

        init(_ task: BGAppRefreshTask) {
            self.task = task
        }

        func complete(success: Bool) {
            task.setTaskCompleted(success: success)
        }
    }

    /// 必须在 application(_:didFinishLaunchingWithOptions:) 返回前调用。
    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: refreshIdentifier, using: nil) { task in
            guard let refresh = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            handleSync(refresh)
        }
        BGTaskScheduler.shared.register(forTaskWithIdentifier: showsIdentifier, using: nil) { task in
            guard let shows = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            handleShows(shows)
        }
    }

    /// 通知同步：最早 15 分钟后再跑（只是最早时间，实际由系统决定）。
    static func scheduleSync(after seconds: TimeInterval = 15 * 60) {
        submit(refreshIdentifier, after: seconds)
    }

    /// 演出刷新：与通知同步分开排队，不再抢通知同步的时间片。
    static func scheduleShows(after seconds: TimeInterval = 30 * 60) {
        submit(showsIdentifier, after: seconds)
    }

    private static func submit(_ identifier: String, after seconds: TimeInterval) {
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: max(60, seconds))
        BGTaskScheduler.shared.submitTaskRequest(request) { _ in
            // 模拟器与未授权的环境会失败，属于预期行为，不打扰用户。
        }
    }

    private static func handleSync(_ task: BGAppRefreshTask) {
        // 先排下一次，避免被系统降频后彻底不再调度。
        scheduleSync()

        let handle = TaskHandle(task)
        let work = Task { @MainActor in
            await AppModel.shared.performBackgroundSync()
        }
        // 系统到期或到达软截止都取消工作：引擎取消后仍会把已拿到的结果合并并落库。
        let deadline = Task {
            try? await Task.sleep(for: softDeadline)
            work.cancel()
        }
        task.expirationHandler = { work.cancel() }

        Task { @MainActor in
            await work.value
            deadline.cancel()
            handle.complete(success: true)
        }
    }

    private static func handleShows(_ task: BGAppRefreshTask) {
        scheduleShows()

        let handle = TaskHandle(task)
        let work = Task { @MainActor in
            await AppModel.shared.refreshShows()
        }
        let deadline = Task {
            try? await Task.sleep(for: softDeadline)
            work.cancel()
        }
        task.expirationHandler = { work.cancel() }

        Task { @MainActor in
            await work.value
            deadline.cancel()
            handle.complete(success: true)
        }
    }
}
#endif
