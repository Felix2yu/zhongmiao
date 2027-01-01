import Foundation
import ZhongmiaoCore

/// 观复 `/api/v1` 客户端。响应统一是 `{"code":0,"data":...}`。
struct GuanfuClient: Sendable {

    private let http: IntegrationHTTP

    init(baseURL: URL) {
        self.http = IntegrationHTTP(baseURL: baseURL, basePath: "/api/v1")
    }

    func events(
        from: String? = nil,
        to: String? = nil,
        source: String? = nil,
        query: String? = nil,
        limit: Int = 200
    ) async throws -> [GuanfuEvent] {
        var items: [URLQueryItem] = [
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "order", value: "desc"),
        ]
        if let from { items.append(URLQueryItem(name: "from", value: from)) }
        if let to { items.append(URLQueryItem(name: "to", value: to)) }
        if let source, !source.isEmpty { items.append(URLQueryItem(name: "source", value: source)) }
        if let query, !query.isEmpty { items.append(URLQueryItem(name: "q", value: query)) }
        let data = try await http.data("/events", query: items)
        let payload = try IntegrationEnvelope.unwrapCode(data)
        do {
            return try JSONDecoder().decode([GuanfuEvent].self, from: payload)
        } catch {
            throw IntegrationAPIError.decoding("观复事件：\(error.localizedDescription)")
        }
    }

    func overview(from: String, to: String) async throws -> GuanfuOverview {
        let data = try await http.data(
            "/overview",
            query: [
                URLQueryItem(name: "from", value: from),
                URLQueryItem(name: "to", value: to),
            ]
        )
        let payload = try IntegrationEnvelope.unwrapCode(data)
        do {
            return try JSONDecoder().decode(GuanfuOverview.self, from: payload)
        } catch {
            throw IntegrationAPIError.decoding("观复总览：\(error.localizedDescription)")
        }
    }

    func sources() async throws -> [GuanfuSource] {
        let data = try await http.data("/sources")
        let payload = try IntegrationEnvelope.unwrapCode(data)
        do {
            return try JSONDecoder().decode([GuanfuSource].self, from: payload)
        } catch {
            throw IntegrationAPIError.decoding("观复数据源：\(error.localizedDescription)")
        }
    }

    func range() async throws -> GuanfuRange {
        let data = try await http.data("/range")
        let payload = try IntegrationEnvelope.unwrapCode(data)
        do {
            return try JSONDecoder().decode(GuanfuRange.self, from: payload)
        } catch {
            throw IntegrationAPIError.decoding("观复日期范围：\(error.localizedDescription)")
        }
    }

    /// 手动触发同步；`source` 传 `all` 表示全部启用源。
    /// 逐次同步历史（GET /api/v1/sync-history）。
    func syncHistory(limit: Int = 20) async throws -> [GuanfuSyncRun] {
        let data = try await http.data(
            "/sync-history",
            query: [URLQueryItem(name: "limit", value: String(limit))]
        )
        let payload = try IntegrationEnvelope.unwrapCode(data)
        do {
            return try JSONDecoder().decode([GuanfuSyncRun].self, from: payload)
        } catch {
            throw IntegrationAPIError.decoding("观复同步历史：\(error.localizedDescription)")
        }
    }

    func sync(source: String) async throws {
        let data = try await http.data("/sync/\(source)", method: "POST")
        // 成功响应是 `{"code":0,"message":"已触发同步: x"}`；失败由 HTTP 状态与 message 体现。
        _ = try? IntegrationEnvelope.unwrapCode(data)
    }
}
