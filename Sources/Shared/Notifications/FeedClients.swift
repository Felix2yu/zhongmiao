import Foundation
import ZhongmiaoCore

/// 从各个自建服务拉取通知的 HTTP 客户端集合。
///
/// 三条通道互补：
/// - **feed**：应用自己实现的 `GET /api/notifications?since=…`（首选，语义最准）。
/// - **chuanyan**：传言的中枢消息接口 `GET /api/v1/hub/topics/{topic}/messages`，
///   按 `since_time` 补拉，零改造即可接告警类事件。
/// - **relay**：自建推送中继的历史事件接口，用于 APNs 已推过但 App 没收到时的补发。
struct FeedClients: Sendable {

    /// 通用通知流单页条数；返回满页说明可能还有下一页。
    static let feedPageSize = 50
    /// 推送中继单页上限（与服务端 `eventPageSize` 一致）。
    static let relayPageSize = 100

    struct HTTPFailure: Error, Sendable, CustomStringConvertible {
        let status: Int
        let url: URL
        var description: String { "HTTP \(status)" }
    }

    private struct BatchReadBody: Encodable {
        let ids: [String]
        let action: String
    }

    private struct BatchCounts: Decodable {
        let updated: Int
        let failed: Int
    }

    var session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.waitsForConnectivity = false
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 30
        configuration.httpAdditionalHeaders = ["User-Agent": "Zhongmiao/0.1 (iOS)"]
        return URLSession(configuration: configuration)
    }()

    var retryPolicy = RetryPolicy(base: 1.5, maximum: 20, multiplier: 2, jitter: 0.25)

    // MARK: - 底层请求

    private func data(
        _ url: URL,
        headers: [String: String] = [:],
        method: String = "GET",
        body: Data? = nil,
        timeout: TimeInterval = 15
    ) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        guard (200..<300).contains(http.statusCode) else {
            throw HTTPFailure(status: http.statusCode, url: url)
        }
        return data
    }

    /// 执行请求并把 HTTP 状态码原样带回（不因 4xx/5xx 抛错）。
    ///
    /// 标记已读需要区分「服务端拒绝写入（401/403）」和「目标已不存在（404）」，
    /// 所以不能走上面的 `data(_:)` —— 它会把所有非 2xx 都变成异常。
    private func rawResponse(
        _ url: URL,
        headers: [String: String] = [:],
        method: String = "GET",
        body: Data? = nil,
        timeout: TimeInterval = 15
    ) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        return (data, http)
    }

    /// 有限次重试；失败后交给下一次同步，不阻塞其它服务。
    ///
    /// 只重试"再试一次可能成功"的错误：网络抖动、429、5xx。
    /// 4xx（尤其是 401/403）重试没有意义，只会让令牌填错时每轮同步白等几秒；
    /// 任务被系统取消时也立刻退出，不把后台时间片浪费在必然失败的请求上。
    func withRetry<T: Sendable>(
        attempts: Int = 3,
        _ operation: @Sendable () async throws -> T
    ) async throws -> T {
        var lastError: any Error?
        for attempt in 1...max(1, attempts) {
            try Task.checkCancellation()
            do {
                return try await operation()
            } catch {
                lastError = error
                guard Self.isRetryable(error), attempt < attempts else { throw error }
                let delay = retryPolicy.delay(forAttempt: attempt)
                try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            }
        }
        throw lastError ?? URLError(.unknown)
    }

    /// 错误是否值得重试。
    private static func isRetryable(_ error: any Error) -> Bool {
        if let failure = error as? HTTPFailure {
            return RetryPolicy.isRetryable(statusCode: failure.status)
        }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .cancelled, .badURL, .unsupportedURL, .userAuthenticationRequired,
                 .fileDoesNotExist, .noPermissionsToReadFile:
                return false
            default:
                // 超时、断网、DNS 失败、连接被重置等：换个时机可能就好了。
                return true
            }
        }
        return false
    }

    /// 拼接保留 base 路径前缀的接口地址（地址解析可能是子路径模式）。
    private func endpoint(base: URL, path: String, query: [URLQueryItem] = []) -> URL? {
        guard var components = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return nil }
        let basePath = components.path.hasSuffix("/")
            ? String(components.path.dropLast())
            : components.path
        let suffix = path.hasPrefix("/") ? path : "/" + path
        components.path = basePath + suffix
        components.queryItems = query.isEmpty ? nil : query
        return components.url
    }

    /// 传言的鉴权头。hub 接口与批量已读都要求携带应用令牌。
    private func chuanyanAuthHeaders(token: String?) -> [String: String] {
        let trimmed = token?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? [:] : ["Authorization": "Bearer \(trimmed)"]
    }

    // MARK: - 传言主题目录

    /// 令牌可见的主题。`GET /api/v1/hub/topics` 返回 `{"data":{"topics":[...]}}`。
    ///
    /// 这是「浏览服务器主题、一键订阅」的数据源：不依赖传言网页版。
    /// 接口需要带应用令牌（至少 subscribe 权限，且令牌的主题范围覆盖目标主题）。
    func fetchChuanyanTopics(base: URL, token: String? = nil) async throws -> [String] {
        struct TopicPage: Decodable {
            var topics: [ChuanyanTopicInfo]
        }
        guard let url = endpoint(base: base, path: "/api/v1/hub/topics") else {
            throw URLError(.badURL)
        }
        let payload = try await withRetry(attempts: 2) {
            try await data(url, headers: chuanyanAuthHeaders(token: token))
        }
        let body = try IntegrationEnvelope.unwrapCode(payload)
        let page: TopicPage
        do {
            page = try JSONDecoder().decode(TopicPage.self, from: body)
        } catch {
            throw IntegrationAPIError.decoding("传言主题：\(error.localizedDescription)")
        }
        var seen = Set<String>()
        return page.topics.compactMap { ChuanyanTopic.normalized($0.name) }
            .filter { seen.insert($0).inserted }
    }

    // MARK: - 传言

    /// 一次传言轮询的结果。
    struct ChuanyanPollResult: Sendable {
        /// 可投递的真实消息。
        var items: [NotificationItem] = []
        /// 服务端已标记已读的目标（消息 id 或序列 id）。
        var clearedTargets: [String] = []
        /// 本批消息的最新时间，用来推进游标。
        var newestAt: Date?
        /// 服务端响应自带的时间（`server_time`）；用它推进游标，避免本机时钟偏快跳过消息。
        var serverNow: Date?
    }

    /// 标记已读请求的结果。
    enum ChuanyanReadOutcome: Sendable, Equatable {
        /// 服务端已接受。
        case accepted
        /// 目标已不在服务端（404 / 全部 failed）：想达到的状态已经成立。
        case notFound
        /// 服务端拒绝写入（401/403）：缺令牌或没有该主题的权限，重试没有意义。
        case rejected(status: Int)
        /// 网络错误、429、5xx：可以稍后重试。
        case failed
    }

    /// 拉一轮传言主题：`GET /api/v1/hub/topics/{topic}/messages`。
    ///
    /// 按游标时间做 `since_time` 过滤，再用 `after`/`next` 翻页补齐窗口内的全部消息；
    /// 消息上的 `read` 标志用于把别处的已读状态同步到本地。
    func fetchChuanyan(
        base: URL,
        topic: String,
        serviceID: String,
        since: Date,
        token: String? = nil
    ) async throws -> ChuanyanPollResult {
        let trimmedTopic = topic.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTopic.isEmpty else { return ChuanyanPollResult() }

        let sinceTime = ChuanyanTime.sinceParameter(since)
        let pageSize = 200
        var result = ChuanyanPollResult()
        var newest: Date?
        var serverNow: Date?
        var cleared = Set<String>()
        var after = 0

        for _ in 0..<5 {
            guard let url = endpoint(
                base: base,
                path: "/api/v1/hub/topics/\(trimmedTopic)/messages",
                query: [
                    URLQueryItem(name: "since_time", value: sinceTime),
                    URLQueryItem(name: "after", value: String(after)),
                    URLQueryItem(name: "limit", value: String(pageSize))
                ]
            ) else { throw URLError(.badURL) }

            let payload = try await withRetry {
                try await data(url, headers: chuanyanAuthHeaders(token: token))
            }
            let body = try IntegrationEnvelope.unwrapCode(payload)
            let page: ChuanyanMessagePage
            do {
                page = try JSONDecoder().decode(ChuanyanMessagePage.self, from: body)
            } catch {
                throw IntegrationAPIError.decoding("传言消息：\(error.localizedDescription)")
            }

            if let serverTime = page.serverTime {
                serverNow = Date(timeIntervalSince1970: TimeInterval(serverTime))
            }
            for message in page.messages {
                if let time = message.time {
                    let date = Date(timeIntervalSince1970: TimeInterval(time))
                    if newest == nil || date > newest! { newest = date }
                }
                if message.isRead,
                   let target = ChuanyanActionID.targetID(sequenceID: message.sequenceID, messageID: message.id) {
                    cleared.insert(target)
                }
                if let item = message.notificationItem(serviceID: serviceID, fallbackURL: base) {
                    result.items.append(item)
                }
            }

            let next = page.next ?? 0
            if page.messages.count < pageSize || next <= after { break }
            after = next
        }

        result.clearedTargets = Array(cleared)
        result.newestAt = newest
        result.serverNow = serverNow
        return result
    }

    /// 告诉服务端「这些消息已读」：`POST /api/v1/messages/batch`，`{"ids":[...],"action":"read"}`。
    ///
    /// 服务端按主题范围逐条校验令牌权限；整批全被主题范围挡下时返回 403，
    /// 本地据此记下拒绝状态，不再用同一令牌反复重试。
    ///
    /// 本地已读状态已经落库，这里只是尽力而为：失败不影响本地，只会让服务端落后。
    func markChuanyanRead(
        base: URL,
        ids: [String],
        token: String? = nil
    ) async -> ChuanyanReadOutcome {
        let chunks = ChuanyanActionID.chunks(ids)
        guard !chunks.isEmpty else { return .accepted }
        guard let url = endpoint(base: base, path: "/api/v1/messages/batch") else { return .failed }

        var outcome: ChuanyanReadOutcome = .accepted
        for chunk in chunks {
            guard let body = try? JSONEncoder().encode(BatchReadBody(ids: chunk, action: "read")) else {
                return .failed
            }
            do {
                let (data, response) = try await rawResponse(
                    url,
                    headers: chuanyanAuthHeaders(token: token),
                    method: "POST",
                    body: body
                )
                switch response.statusCode {
                case 200..<300:
                    if let payload = try? IntegrationEnvelope.unwrapCode(data),
                       let counts = try? JSONDecoder().decode(BatchCounts.self, from: payload),
                       counts.updated == 0, counts.failed > 0 {
                        outcome = .notFound
                    }
                case 404:
                    return .notFound
                case 401, 403:
                    return .rejected(status: response.statusCode)
                default:
                    outcome = .failed
                }
            } catch {
                outcome = .failed
            }
        }
        return outcome
    }

    // MARK: - 通用 feed

    func fetchFeed(
        base: URL,
        path: String,
        serviceID: String,
        since: Date,
        limit: Int = FeedClients.feedPageSize
    ) async throws -> [NotificationItem] {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let endpoint: URL? = {
            if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") {
                return URL(string: trimmed)
            }
            return URL(string: trimmed.hasPrefix("/") ? trimmed : "/" + trimmed, relativeTo: base)?.absoluteURL
        }()
        guard let endpoint, var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false) else {
            throw URLError(.badURL)
        }
        var items = components.queryItems ?? []
        items.append(URLQueryItem(name: "since", value: FlexibleDate.iso8601.string(from: since)))
        items.append(URLQueryItem(name: "limit", value: String(limit)))
        components.queryItems = items
        guard let url = components.url else { throw URLError(.badURL) }

        let payload = try await withRetry { try await data(url) }
        let page = try FeedParser.decode(payload)
        // 缺少 createdAt 的条目用请求起点兜底，而不是"现在"：
        // 否则一条无时间事件就会把游标推到当前时间，后面的历史全被跳过。
        return FeedParser.items(from: page, serviceID: serviceID, baseURL: base, now: since)
    }

    // MARK: - 推送中继

    func fetchRelayEvents(
        relay: URL,
        secret: String,
        serviceID: String,
        since: Date,
        limit: Int = FeedClients.relayPageSize
    ) async throws -> [NotificationItem] {
        var components = URLComponents(url: relay.appendingPathComponent("v1/events"), resolvingAgainstBaseURL: false)
        components?.queryItems = [
            URLQueryItem(name: "service", value: serviceID),
            URLQueryItem(name: "since", value: FlexibleDate.iso8601.string(from: since)),
            URLQueryItem(name: "limit", value: String(limit))
        ]
        guard let url = components?.url else { throw URLError(.badURL) }

        let authHeaders: [String: String] = secret.isEmpty ? [:] : ["X-Zhongmiao-Token": secret]

        let payload = try await withRetry { try await data(url, headers: authHeaders) }
        let page = try FeedParser.decode(payload)
        return FeedParser.items(from: page, serviceID: serviceID, baseURL: nil, now: since)
    }

    /// 注册 APNs 设备令牌。
    func registerDevice(
        relay: URL,
        secret: String,
        token: String,
        platform: String,
        deviceName: String
    ) async throws {
        let body: [String: String] = [
            "token": token,
            "platform": platform,
            "deviceName": deviceName,
            "bundle": Bundle.main.bundleIdentifier ?? "im.yufei.zhongmiao"
        ]
        let payload = try JSONSerialization.data(withJSONObject: body)
        let authHeaders: [String: String] = secret.isEmpty ? [:] : ["X-Zhongmiao-Token": secret]
        _ = try await withRetry(attempts: 2) {
            try await data(relay.appendingPathComponent("v1/devices"), headers: authHeaders, method: "POST", body: payload)
        }
    }

    // MARK: - 体检

    func probe(_ url: URL) async -> ServiceHealth {
        let start = CFAbsoluteTimeGetCurrent()
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        request.cachePolicy = .reloadIgnoringLocalCacheData
        do {
            let (_, response) = try await session.data(for: request)
            let latency = Int((CFAbsoluteTimeGetCurrent() - start) * 1000)
            guard let http = response as? HTTPURLResponse else {
                return .unreachable(reason: "非 HTTP 响应")
            }
            return HealthClassifier.merging(
                HealthClassifier.classify(statusCode: http.statusCode),
                latencyMilliseconds: latency
            )
        } catch let error as URLError {
            return HealthClassifier.classify(errorCode: error.errorCode, description: error.localizedDescription)
        } catch {
            return .unreachable(reason: error.localizedDescription)
        }
    }
}
