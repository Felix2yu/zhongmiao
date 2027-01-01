import Foundation
import ZhongmiaoCore

/// 司寤 `/api` 客户端。配置了 SIWU_PASSWORD 时用会话 Cookie 鉴权。
struct SiwuClient: Sendable {

    private let http: IntegrationHTTP

    init(baseURL: URL, cookie: String?) {
        self.http = IntegrationHTTP(baseURL: baseURL, basePath: "/api", cookie: cookie)
    }

    func stats() async throws -> SiwuStats {
        let data = try await http.data("/stats")
        do {
            return try JSONDecoder().decode(SiwuStats.self, from: data)
        } catch {
            throw IntegrationAPIError.decoding("司寤统计：\(error.localizedDescription)")
        }
    }

    func sources() async throws -> [SiwuSource] {
        let data = try await http.data("/sources")
        do {
            return try JSONDecoder().decode([SiwuSource].self, from: data)
        } catch {
            throw IntegrationAPIError.decoding("司寤监控源：\(error.localizedDescription)")
        }
    }

    /// 通知投递记录（GET /api/notifications）。
    func notifications(limit: Int = 20) async throws -> [SiwuNotifyDelivery] {
        let data = try await http.data(
            "/notifications",
            query: [URLQueryItem(name: "limit", value: String(limit))]
        )
        do {
            return try JSONDecoder().decode([SiwuNotifyDelivery].self, from: data)
        } catch {
            throw IntegrationAPIError.decoding("司寤投递记录：\(error.localizedDescription)")
        }
    }

    func runs(limit: Int = 15) async throws -> [SiwuRun] {
        let data = try await http.data(
            "/runs",
            query: [URLQueryItem(name: "limit", value: String(limit))]
        )
        do {
            return try JSONDecoder().decode([SiwuRun].self, from: data)
        } catch {
            throw IntegrationAPIError.decoding("司寤运行记录：\(error.localizedDescription)")
        }
    }

    func entries(sourceID: Int64, limit: Int = 50, offset: Int = 0) async throws -> SiwuEntryPage {
        let data = try await http.data(
            "/sources/\(sourceID)/entries",
            query: [
                URLQueryItem(name: "limit", value: String(limit)),
                URLQueryItem(name: "offset", value: String(offset)),
            ]
        )
        do {
            return try JSONDecoder().decode(SiwuEntryPage.self, from: data)
        } catch {
            throw IntegrationAPIError.decoding("司寤条目：\(error.localizedDescription)")
        }
    }

    /// 手动运行一个源；服务端最长处理 90 秒，超时放宽到 100 秒。
    func runSource(id: Int64) async throws -> SiwuRunResult {
        let data = try await http.data("/sources/\(id)/run", method: "POST", timeout: 100)
        do {
            return try JSONDecoder().decode(SiwuRunResult.self, from: data)
        } catch {
            throw IntegrationAPIError.decoding("司寤运行结果：\(error.localizedDescription)")
        }
    }

    func deleteEntry(id: Int64) async throws {
        try await http.send("/entries/\(id)", method: "DELETE")
    }

    func me() async throws -> SiwuMe {
        let data = try await http.data("/me")
        do {
            return try JSONDecoder().decode(SiwuMe.self, from: data)
        } catch {
            throw IntegrationAPIError.decoding("司寤登录状态：\(error.localizedDescription)")
        }
    }
}
