import Foundation
import ZhongmiaoCore

/// 传言的消费端客户端（中枢接口：`/api/v1/hub/*` 与批量已读）。
///
/// 接口契约见传言仓库 `docs/protocol.md`：响应统一包在 `{"data": ...}` 里，
/// 失败返回 `{"error": {"code": "...", "message": "..."}}`。
struct ChuanyanClient: Sendable {

    private let http: IntegrationHTTP

    private struct TopicPage: Decodable {
        var topics: [ChuanyanTopicInfo]
    }

    private struct SearchPage: Decodable {
        var messages: [ChuanyanMessage]
    }

    private struct DeliveryPage: Decodable {
        var deliveries: [ChuanyanDelivery]
    }

    private struct RulePage: Decodable {
        var rules: [ChuanyanRule]
    }

    private struct BatchReadBody: Encodable {
        let ids: [String]
        let action: String
    }


    init(baseURL: URL, token: String?) {
        self.http = IntegrationHTTP(baseURL: baseURL, basePath: "/api/v1", token: token)
    }

    /// 令牌主题范围内的主题名列表。
    func topics() async throws -> [String] {
        let data = try await http.data("/hub/topics")
        let payload = try IntegrationEnvelope.unwrapCode(data)
        do {
            let page = try JSONDecoder().decode(TopicPage.self, from: payload)
            var seen = Set<String>()
            return page.topics.compactMap { ChuanyanTopic.normalized($0.name) }
                .filter { seen.insert($0).inserted }
        } catch {
            throw IntegrationAPIError.decoding("传言主题：\(error.localizedDescription)")
        }
    }

    /// 最近 7 天的消息（自动翻页，最多 10 页）。
    func messages(topic: String) async throws -> [ChuanyanMessage] {
        let since = ChuanyanTime.sinceParameter(Date().addingTimeInterval(-7 * 24 * 60 * 60))
        var collected: [ChuanyanMessage] = []
        var after = 0
        for _ in 0..<10 {
            let data = try await http.data(
                "/hub/topics/\(topic)/messages",
                query: [
                    URLQueryItem(name: "since_time", value: since),
                    URLQueryItem(name: "after", value: String(after)),
                    URLQueryItem(name: "limit", value: "200"),
                ]
            )
            let payload = try IntegrationEnvelope.unwrapCode(data)
            let page: ChuanyanMessagePage
            do {
                page = try JSONDecoder().decode(ChuanyanMessagePage.self, from: payload)
            } catch {
                throw IntegrationAPIError.decoding("传言消息：\(error.localizedDescription)")
            }
            collected.append(contentsOf: page.messages)
            let next = page.next ?? 0
            if page.messages.count < 200 || next <= after { break }
            after = next
        }
        return collected.filter(\.isDeliverable)
    }

    func search(query: String) async throws -> [ChuanyanMessage] {
        let data = try await http.data(
            "/hub/messages",
            query: [
                URLQueryItem(name: "q", value: query),
                URLQueryItem(name: "limit", value: "50"),
            ]
        )
        let payload = try IntegrationEnvelope.unwrapCode(data)
        do {
            return try JSONDecoder().decode(SearchPage.self, from: payload).messages.filter(\.isDeliverable)
        } catch {
            throw IntegrationAPIError.decoding("传言搜索：\(error.localizedDescription)")
        }
    }

    /// 中枢统计概览（`GET /api/v1/overview`）。
    func overview() async throws -> ChuanyanOverview {
        let data = try await http.data("/overview")
        let payload = try IntegrationEnvelope.unwrapCode(data)
        do {
            return try JSONDecoder().decode(ChuanyanOverview.self, from: payload)
        } catch {
            throw IntegrationAPIError.decoding("传言概览：\(error.localizedDescription)")
        }
    }

    /// 投递记录（`GET /api/v1/deliveries`）。
    func deliveries(limit: Int = 20) async throws -> [ChuanyanDelivery] {
        let data = try await http.data(
            "/deliveries",
            query: [URLQueryItem(name: "limit", value: String(limit))]
        )
        let payload = try IntegrationEnvelope.unwrapCode(data)
        do {
            return try JSONDecoder().decode(DeliveryPage.self, from: payload).deliveries
        } catch {
            throw IntegrationAPIError.decoding("传言投递记录：\(error.localizedDescription)")
        }
    }

    /// 转发规则列表（`GET /api/v1/rules`，只读展示）。
    func rules() async throws -> [ChuanyanRule] {
        let data = try await http.data("/rules")
        let payload = try IntegrationEnvelope.unwrapCode(data)
        do {
            return try JSONDecoder().decode(RulePage.self, from: payload).rules
        } catch {
            throw IntegrationAPIError.decoding("传言规则：\(error.localizedDescription)")
        }
    }

    /// 批量标记已读：`POST /api/v1/messages/batch`，单次最多 200 个 id。
    func markRead(ids: [String]) async throws {
        let valid = ChuanyanActionID.chunks(ids).flatMap { $0 }
        guard !valid.isEmpty else { return }
        var pending = valid
        while !pending.isEmpty {
            let chunk = Array(pending.prefix(ChuanyanActionID.maxIDsPerRequest))
            pending.removeFirst(chunk.count)
            let body = try JSONEncoder().encode(BatchReadBody(ids: chunk, action: "read"))
            _ = try await http.data("/messages/batch", method: "POST", body: body)
        }
    }

    func delete(topic: String, id: String) async throws {
        try await http.send("/hub/topics/\(topic)/messages/\(id)", method: "DELETE")
    }

    /// 发布一条消息：`POST /api/v1/hub/topics/{topic}/messages`。
    /// 发布一条消息：`POST /api/v1/hub/topics/{topic}/messages`。
    func publish(_ draft: ChuanyanPublishDraft) async throws {
        let body = try JSONEncoder().encode(
            PublishBody(
                kind: draft.kind,
                title: draft.title,
                message: draft.message,
                priority: draft.priority,
                tags: draft.tags.isEmpty ? nil : draft.tags,
                click: draft.click,
                idempotencyKey: draft.idempotencyKey
            )
        )
        _ = try await http.data(
            "/hub/topics/\(draft.topic)/messages",
            method: "POST",
            body: body
        )
    }

    private struct PublishBody: Encodable {
        var kind: String?
        var title: String
        var message: String
        var priority: Int?
        var tags: [String]?
        var click: String?
        var idempotencyKey: String?

        enum CodingKeys: String, CodingKey {
            case kind
            case title
            case message
            case priority
            case tags
            case click
            case idempotencyKey = "idempotency_key"
        }
    }

    /// 列出令牌（需管理员权限）。
    func tokens() async throws -> [ChuanyanTokenMeta] {
        let data = try await http.data("/tokens")
        let payload = try IntegrationEnvelope.unwrapCode(data)
        do {
            let response = try JSONDecoder().decode(TokenListResponse.self, from: payload)
            return response.tokens
        } catch {
            throw IntegrationAPIError.decoding("传言令牌列表：\(error.localizedDescription)")
        }
    }

    /// 新建令牌；明文 token 只在创建响应里返回一次。
    func createToken(
        name: String,
        permissions: [String],
        topicPatterns: [String]
    ) async throws -> ChuanyanCreatedToken {
        let body = try JSONEncoder().encode(CreateTokenBody(
            name: name,
            permissions: permissions,
            topicPatterns: topicPatterns
        ))
        let data = try await http.data("/tokens", method: "POST", body: body)
        let payload = try IntegrationEnvelope.unwrapCode(data)
        do {
            return try JSONDecoder().decode(ChuanyanCreatedToken.self, from: payload)
        } catch {
            throw IntegrationAPIError.decoding("传言创建令牌：\(error.localizedDescription)")
        }
    }

    func revokeToken(id: Int64) async throws {
        _ = try await http.data("/tokens/\(id)", method: "DELETE")
    }

    private struct TokenListResponse: Decodable {
        var tokens: [ChuanyanTokenMeta]
    }

    private struct CreateTokenBody: Encodable {
        var name: String
        var permissions: [String]
        var topicPatterns: [String]

        enum CodingKeys: String, CodingKey {
            case name
            case permissions
            case topicPatterns = "topic_patterns"
        }
    }
}
