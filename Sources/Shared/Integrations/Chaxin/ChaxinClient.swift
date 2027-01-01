import Foundation
import ZhongmiaoCore

struct ChaxinClient: Sendable {

    private let http: IntegrationHTTP

    /// 加仓库要联机问一次 GitHub，立即检查后端最多跑 3 分钟——都用长超时的会话，
    /// 默认会话的资源上限只有 30 秒会被截断。
    private static let longSession: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.waitsForConnectivity = false
        configuration.timeoutIntervalForRequest = 200
        configuration.timeoutIntervalForResource = 210
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpShouldSetCookies = false
        configuration.httpAdditionalHeaders = ["User-Agent": "Zhongmiao/0.1"]
        return URLSession(configuration: configuration)
    }()

    init(baseURL: URL) {
        self.http = IntegrationHTTP(
            baseURL: baseURL,
            basePath: "/api",
            session: Self.longSession
        )
    }

    func repos() async throws -> [ChaxinRepo] {
        let data = try await http.data("/repos")
        do {
            return try JSONDecoder().decode([ChaxinRepo].self, from: data)
        } catch {
            throw IntegrationAPIError.decoding("察新仓库：\(error.localizedDescription)")
        }
    }

    func notifications(limit: Int = 20, status: String? = nil) async throws -> [ChaxinNotification] {
        var query = [URLQueryItem(name: "limit", value: String(limit))]
        if let status, !status.isEmpty {
            query.append(URLQueryItem(name: "status", value: status))
        }
        let data = try await http.data("/notifications", query: query)
        do {
            return try JSONDecoder().decode([ChaxinNotification].self, from: data)
        } catch {
            throw IntegrationAPIError.decoding("察新通知：\(error.localizedDescription)")
        }
    }

    /// 添加一个要监控的仓库。后端会联机向 GitHub 查一次，格式必须是 owner/repo。
    func addRepo(fullName: String) async throws -> ChaxinAddedRepo {
        let body = try JSONEncoder().encode(["full_name": fullName])
        let data = try await http.data("/repos", method: "POST", body: body, timeout: 60)
        do {
            return try JSONDecoder().decode(ChaxinAddedRepo.self, from: data)
        } catch {
            throw IntegrationAPIError.decoding("察新添加仓库：\(error.localizedDescription)")
        }
    }

    /// 立刻跑一轮检查。后端最多跑 3 分钟。
    func runMonitor() async throws {
        try await http.send("/monitor/run", method: "POST", timeout: 200)
    }

    /// 开关单个仓库的监控。
    func setMonitored(id: Int64, monitored: Bool) async throws {
        let body = try JSONEncoder().encode(["monitored": monitored])
        try await http.send("/repos/\(id)", method: "PATCH", body: body, timeout: 30)
    }

    /// 删除仓库。有 GitHub Token 时后端会先在 GitHub 取消 star，失败会报 502。
    func deleteRepo(id: Int64) async throws {
        try await http.send("/repos/\(id)", method: "DELETE", timeout: 30)
    }

    /// 安全设置：只返回 Token 是否已配置与末四位，不回显原文。
    func publicSettings() async throws -> ChaxinPublicSettings {
        let data = try await http.data("/settings/public")
        do {
            return try JSONDecoder().decode(ChaxinPublicSettings.self, from: data)
        } catch {
            throw IntegrationAPIError.decoding("察新设置：\(error.localizedDescription)")
        }
    }

    /// 只更新 GitHub Token。空字符串表示清除。
    func setGitHubToken(_ token: String) async throws -> ChaxinTokenResult {
        let body = try JSONEncoder().encode(["github_token": token])
        let data = try await http.data("/settings/github-token", method: "PUT", body: body, timeout: 30)
        do {
            return try JSONDecoder().decode(ChaxinTokenResult.self, from: data)
        } catch {
            throw IntegrationAPIError.decoding("察新保存 Token：\(error.localizedDescription)")
        }
    }

    /// 重发一条发送失败的通知。
    func retryNotification(id: Int64) async throws {
        try await http.send("/notifications/\(id)/retry", method: "POST", timeout: 60)
    }

    /// 导出设置与仓库列表的 JSON 备份。
    func backupData() async throws -> Data {
        try await http.data("/backup", timeout: 60)
    }

    /// 从备份 JSON 恢复设置与仓库列表（会覆盖现有数据）。
    func restoreBackup(_ data: Data) async throws {
        try await http.send("/restore", method: "POST", body: data, timeout: 120)
    }
}
