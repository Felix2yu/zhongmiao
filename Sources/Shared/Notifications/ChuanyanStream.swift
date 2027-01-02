import Foundation

/// 一条实时订阅目标：同一地址、同一令牌下的若干主题合并成一条 SSE 连接。
struct ChuanyanStreamTarget: Sendable, Hashable {
    var baseURL: URL
    var topic: String
    var token: String
}

/// 传言 SSE 客户端（前台 / 常驻进程用）。
///
/// 只做一件事：保持一到多条 SSE 连接，收到任何非 open 帧（新消息、已读、删除、
/// 回放截断提示）就回调 `onActivity`，由 `AppModel` 节流后触发一次现有的 `syncNow`。
/// 消息正文、去重、游标、已读同步全部仍走 `syncNow` 那条链路，不在这里另开一套；
/// 所以流断线、重连甚至服务端不支持聚合订阅时，最坏也只是退化为原来的轮询节奏。
@MainActor
final class ChuanyanStreamCoordinator {

    private struct Group: Sendable {
        var baseURL: URL
        var token: String
        var topics: [String]
    }

    private enum StreamError: Error {
        case httpStatus(Int)
    }

    private let session: URLSession
    private var tasks: [Task<Void, Never>] = []
    private var groups: [Group] = []
    private var currentTargets: [ChuanyanStreamTarget] = []
    private var isRunning = false
    /// 服务端是否支持聚合订阅 `/api/v1/hub/events`；旧服务端返回 404/405、或组内有
    /// 令牌够不着的主题返回 403 时，回退到逐主题流（只有越权主题失败，其余照常实时）。
    private var aggregateSupported = true
    private var openConnections = Set<String>()
    private var onActivity: (@MainActor () -> Void)?
    private var onStateChange: (@MainActor (Bool) -> Void)?

    init() {
        let configuration = URLSessionConfiguration.default
        // 服务端每 30 秒发一次 keepalive 注释；70 秒没有任何字节就当作死连接重连。
        configuration.timeoutIntervalForRequest = 70
        configuration.timeoutIntervalForResource = 7 * 24 * 3600
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpAdditionalHeaders = ["User-Agent": "Zhongmiao/0.1 (SSE)"]
        self.session = URLSession(configuration: configuration)
    }

    /// 启动（或按需重启）实时流。目标集合与令牌都没变且未要求强制重连时是空操作。
    func start(
        targets: [ChuanyanStreamTarget],
        force: Bool = false,
        onActivity: @escaping @MainActor () -> Void,
        onStateChange: @escaping @MainActor (Bool) -> Void
    ) {
        self.onActivity = onActivity
        self.onStateChange = onStateChange

        let sorted = targets.sorted { lhs, rhs in
            if lhs.baseURL.absoluteString != rhs.baseURL.absoluteString {
                return lhs.baseURL.absoluteString < rhs.baseURL.absoluteString
            }
            if lhs.topic != rhs.topic { return lhs.topic < rhs.topic }
            return lhs.token < rhs.token
        }
        if isRunning && !force && currentTargets == sorted { return }

        cancelConnections()
        currentTargets = sorted
        groups = Self.makeGroups(from: sorted)
        guard !groups.isEmpty else {
            isRunning = false
            refreshConnectionState(force: true)
            return
        }
        isRunning = true
        spawnConnections()
    }

    /// 停止全部连接（进后台、关闭实时能力时调用）。
    func stop() {
        cancelConnections()
        isRunning = false
        currentTargets = []
        groups = []
        refreshConnectionState(force: true)
        onActivity = nil
        onStateChange = nil
    }

    // MARK: - 连接管理

    private func spawnConnections() {
        cancelConnections()
        guard isRunning else { return }
        for (groupIndex, group) in groups.enumerated() {
            if aggregateSupported {
                let id = "aggregate-\(groupIndex)"
                let topics = group.topics
                tasks.append(
                    Task { [weak self] in
                        await self?.run(group: group, topics: topics, connectionID: id, aggregate: true)
                    }
                )
                continue
            }
            for (topicIndex, topic) in group.topics.enumerated() {
                let id = "topic-\(groupIndex)-\(topicIndex)"
                tasks.append(
                    Task { [weak self] in
                        await self?.run(group: group, topics: [topic], connectionID: id, aggregate: false)
                    }
                )
            }
        }
    }

    private func cancelConnections() {
        for task in tasks {
            task.cancel()
        }
        tasks.removeAll()
        if !openConnections.isEmpty {
            openConnections.removeAll()
            refreshConnectionState(force: true)
        }
    }

    private func fallBackToPerTopic() {
        guard aggregateSupported else { return }
        aggregateSupported = false
        spawnConnections()
    }

    private func refreshConnectionState(force: Bool = false) {
        let connected = !openConnections.isEmpty
        guard force || connected != isConnected else { return }
        isConnected = connected
        onStateChange?(connected)
    }

    private var isConnected = false

    /// 单条连接的生命周期：建连 → 读 SSE → 断线指数退避重连，直到任务被取消。
    private func run(group: Group, topics: [String], connectionID: String, aggregate: Bool) async {
        var attempt = 0
        while !Task.isCancelled {
            do {
                let request = try makeRequest(group: group, topics: topics, aggregate: aggregate)
                let (bytes, response) = try await session.bytes(for: request)
                guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
                if aggregate, http.statusCode == 404 || http.statusCode == 405 || http.statusCode == 403 {
                    // 404/405：服务端还没有聚合订阅接口；403：这一组里至少一个主题不在令牌范围内，
                    // 退到逐主题流后只有越权的那条失败，其余主题照常实时。
                    fallBackToPerTopic()
                    return
                }
                guard (200..<300).contains(http.statusCode) else {
                    throw StreamError.httpStatus(http.statusCode)
                }
                for try await line in bytes.lines {
                    try Task.checkCancellation()
                    guard line.hasPrefix("data:") else { continue }
                    let payload = line.dropFirst("data:".count).trimmingCharacters(in: .whitespaces)
                    guard !payload.isEmpty else { continue }
                    if Self.isOpenPayload(payload) {
                        if openConnections.insert(connectionID).inserted {
                            attempt = 0
                            refreshConnectionState()
                            // 刚建立连接时补一次：覆盖“上一轮同步结束到这条流生效”之间的缝隙。
                            onActivity?()
                        }
                        continue
                    }
                    onActivity?()
                }
            } catch is CancellationError {
                break
            } catch {
                if Task.isCancelled { break }
            }
            if openConnections.remove(connectionID) != nil {
                refreshConnectionState()
            }
            guard !Task.isCancelled else { break }
            attempt = min(attempt + 1, 6)
            let delay = min(30, 1 << (attempt - 1))
            try? await Task.sleep(for: .seconds(delay))
        }
        if openConnections.remove(connectionID) != nil {
            refreshConnectionState()
        }
    }

    // MARK: - 请求与协议

    private func makeRequest(group: Group, topics: [String], aggregate: Bool) throws -> URLRequest {
        guard var components = URLComponents(url: group.baseURL, resolvingAgainstBaseURL: false) else {
            throw URLError(.badURL)
        }
        let basePath: String
        if components.path.hasSuffix("/") {
            basePath = String(components.path.dropLast())
        } else {
            basePath = components.path
        }
        if aggregate {
            components.path = basePath + "/api/v1/hub/events"
            components.queryItems = [URLQueryItem(name: "topics", value: topics.joined(separator: ","))]
        } else {
            let topic = topics.first ?? ""
            guard !topic.isEmpty else { throw URLError(.badURL) }
            components.path = basePath + "/api/v1/hub/topics/\(topic)/events"
            components.queryItems = nil
        }
        guard let url = components.url else { throw URLError(.badURL) }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        let token = group.token.trimmingCharacters(in: .whitespacesAndNewlines)
        if !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        return request
    }

    /// 传输帧的 `data` 是不是 `event: open` 那一帧（带 `protocol` 字段）。
    ///
    /// 控制事件与真实消息的 `data` 里都没有 `protocol`；`replay_limited` 也是非 open，
    /// 会被当成一次活动触发同步，正好让 `syncNow` 用分页把回放缺口补齐。
    private static func isOpenPayload(_ payload: String) -> Bool {
        guard let data = payload.data(using: .utf8) else { return false }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        if object["protocol"] != nil { return true }
        return (object["event"] as? String) == "open"
    }

    /// 按“地址 + 令牌”分组：同一组的主题共用一条聚合流，不同令牌/地址各连各的。
    private static func makeGroups(from targets: [ChuanyanStreamTarget]) -> [Group] {
        var order: [String] = []
        var buckets: [String: Group] = [:]
        for target in targets {
            let topic = target.topic.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !topic.isEmpty else { continue }
            let key = target.baseURL.absoluteString + "|" + target.token
            if buckets[key] == nil {
                order.append(key)
                buckets[key] = Group(baseURL: target.baseURL, token: target.token, topics: [])
            }
            if buckets[key]?.topics.contains(topic) == false {
                buckets[key]?.topics.append(topic)
            }
        }
        return order.compactMap { buckets[$0] }
    }
}
