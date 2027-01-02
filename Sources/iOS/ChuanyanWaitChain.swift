#if os(iOS)
import Foundation

/// 充电时的后台长轮询链（仅后台、仅充电）。
///
/// 用后台 `URLSession` 发有界长轮询 `GET /api/v1/hub/topics/{topic}/wait`：
/// 服务端有新消息立刻返回，否则最多挂 25 秒。请求完成时即使 App 已被挂起，
/// 系统也会把它唤醒几秒，`AppModel` 借这几秒跑一轮 `syncAndWait` 并投递本地通知，
/// 然后立刻发起下一跳。这是没有 APNs 时唯一能主动唤醒后台 App 的通道，
/// 因此只在充电时启用（拔电即停），避免待机耗电。
@MainActor
final class ChuanyanWaitChain: NSObject, URLSessionDataDelegate {

    static let shared = ChuanyanWaitChain()
    static let sessionIdentifier = "im.yufei.zhongmiao.hubwait"
    /// 单跳等待秒数；与服务端默认 timeout 一致（服务端上限 30）。
    nonisolated static let serverTimeout = 25

    struct Plan: Sendable, Hashable {
        var baseURL: URL
        var topic: String
        var token: String
        var serviceID: String
        var sinceTime: Int
        var timeout: Int = ChuanyanWaitChain.serverTimeout

        /// 同一「地址 + 主题」同时只保留一条在途请求。
        var key: String { baseURL.absoluteString + "|" + topic }
    }

    enum Outcome: Sendable {
        /// 2xx：有新消息，或等待超时返回空结果——两种情况都该补拉一轮再续跳。
        case ok(status: Int)
        /// 服务端不支持或拒绝（401/403/404/405）：停链，重试没有意义。
        case unsupported(status: Int)
        case failure(String)
        case cancelled
    }

    private var session: URLSession?
    private var onFinish: (@MainActor (Plan, Outcome) -> Void)?
    /// taskIdentifier → 计划；只在主线程读写（代理队列是 `OperationQueue.main`）。
    private var plansByTask: [Int: Plan] = [:]
    /// key → taskIdentifier，防止同一主题并发提交多跳。
    private var inFlightKeys: [String: Int] = [:]
    /// `handleEventsForBackgroundURLSession` 传入、待 `urlSessionDidFinishEvents` 时调用。
    private var backgroundCompletion: (() -> Void)?

    func setOnFinish(_ handler: (@MainActor (Plan, Outcome) -> Void)?) {
        onFinish = handler
    }

    /// 提交一跳长轮询；同一 key 已有在途请求时忽略。
    func submit(_ plan: Plan) {
        guard onFinish != nil else { return }
        guard inFlightKeys[plan.key] == nil else { return }
        guard let request = makeRequest(plan) else {
            onFinish?(plan, .failure("地址无效"))
            return
        }
        let task = ensureSession().dataTask(with: request)
        plansByTask[task.taskIdentifier] = plan
        inFlightKeys[plan.key] = task.taskIdentifier
        task.resume()
    }

    /// 取消全部在途请求并丢弃结果（回前台、拔电、关开关时调用）。
    func cancelAll() {
        plansByTask.removeAll()
        inFlightKeys.removeAll()
        session?.getAllTasks { tasks in
            for task in tasks {
                task.cancel()
            }
        }
    }

    /// 由 AppDelegate 在 `application(_:handleEventsForBackgroundURLSession:completionHandler:)`
    /// 里调用：重新挂上会话并把系统的完成回调存下来，等 `urlSessionDidFinishEvents` 再调用。
    func handleBackgroundEvents(completionHandler: @escaping () -> Void) {
        _ = ensureSession()
        backgroundCompletion = completionHandler
    }

    // MARK: - 会话与请求

    private func ensureSession() -> URLSession {
        if let session {
            return session
        }
        let configuration = URLSessionConfiguration.background(withIdentifier: Self.sessionIdentifier)
        // 用户主动开启的充电场景，交给系统按默认优先级调度即可，不等 Wi-Fi 或空闲。
        configuration.isDiscretionary = false
        configuration.sessionSendsLaunchEvents = true
        configuration.waitsForConnectivity = false
        // 服务端最多挂 30 秒；请求超时留足余量，资源超时兜住整体。
        configuration.timeoutIntervalForRequest = 40
        configuration.timeoutIntervalForResource = 90
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpAdditionalHeaders = ["User-Agent": "Zhongmiao/0.1 (wait)"]
        let created = URLSession(configuration: configuration, delegate: self, delegateQueue: OperationQueue.main)
        session = created
        return created
    }

    private func makeRequest(_ plan: Plan) -> URLRequest? {
        guard var components = URLComponents(url: plan.baseURL, resolvingAgainstBaseURL: false) else {
            return nil
        }
        let basePath = components.path.hasSuffix("/")
            ? String(components.path.dropLast())
            : components.path
        components.path = basePath + "/api/v1/hub/topics/\(plan.topic)/wait"
        components.queryItems = [
            URLQueryItem(name: "since_time", value: String(plan.sinceTime)),
            URLQueryItem(name: "timeout", value: String(plan.timeout))
        ]
        guard let url = components.url else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = TimeInterval(plan.timeout + 15)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        let token = plan.token.trimmingCharacters(in: .whitespacesAndNewlines)
        if !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        return request
    }

    // MARK: - URLSessionDataDelegate

    nonisolated func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: (any Error)?
    ) {
        let identifier = task.taskIdentifier
        let status = (task.response as? HTTPURLResponse)?.statusCode
        let cancelled = (error as? URLError)?.code == .cancelled
        let message = error?.localizedDescription
        // 代理队列是 OperationQueue.main，回调一定在主线程。
        MainActor.assumeIsolated {
            self.finish(identifier: identifier, status: status, cancelled: cancelled, message: message)
        }
    }

    nonisolated func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        MainActor.assumeIsolated {
            self.finishBackgroundEvents()
        }
    }

    private func finish(identifier: Int, status: Int?, cancelled: Bool, message: String?) {
        guard let plan = plansByTask.removeValue(forKey: identifier) else { return }
        if inFlightKeys[plan.key] == identifier {
            inFlightKeys.removeValue(forKey: plan.key)
        }
        let outcome: Outcome
        if cancelled {
            outcome = .cancelled
        } else if let status, (200..<300).contains(status) {
            outcome = .ok(status: status)
        } else if let status, [401, 403, 404, 405].contains(status) {
            outcome = .unsupported(status: status)
        } else if let status {
            outcome = .failure("HTTP \(status)")
        } else {
            outcome = .failure(message ?? "网络错误")
        }
        onFinish?(plan, outcome)
    }

    private func finishBackgroundEvents() {
        guard let backgroundCompletion else { return }
        self.backgroundCompletion = nil
        backgroundCompletion()
    }
}
#endif
