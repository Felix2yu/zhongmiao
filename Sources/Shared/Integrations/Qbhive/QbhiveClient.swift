import Foundation
import ZhongmiaoCore

struct QbhiveClient: Sendable {

    private let http: IntegrationHTTP

    init(baseURL: URL, token: String) {
        self.http = IntegrationHTTP(baseURL: baseURL, basePath: "/api", token: token)
    }

    func stats() async throws -> QbhiveStats {
        let data = try await http.data("/torrents/stats")
        return try decode(unwrapIfNeeded(data), path: "/torrents/stats")
    }

    func torrents(
        sort: String = "added_on",
        reverse: Bool = true,
        limit: Int = 50
    ) async throws -> [QbhiveTorrent] {
        let data = try await http.data(
            "/torrents",
            query: [
                URLQueryItem(name: "filter", value: "all"),
                URLQueryItem(name: "sort", value: sort),
                URLQueryItem(name: "reverse", value: reverse ? "true" : "false"),
                URLQueryItem(name: "limit", value: String(limit))
            ]
        )
        let payload = try unwrapIfNeeded(data)
        if let list = try? JSONDecoder().decode([QbhiveTorrent].self, from: payload) {
            return list
        }
        if let object = try? JSONDecoder().decode([String: [QbhiveTorrent]].self, from: payload) {
            return object["data"] ?? object["torrents"] ?? object.values.first ?? []
        }
        throw IntegrationAPIError.decoding("蜂巢种子列表")
    }

    /// 删除任务。`deleteFiles` 为 true 时同时删除磁盘文件。
    func deleteTorrent(hash: String, deleteFiles: Bool) async throws {
        let data = try await http.data(
            "/torrents/\(hash)",
            query: [URLQueryItem(name: "deleteFiles", value: deleteFiles ? "true" : "false")],
            method: "DELETE"
        )
        _ = try unwrapIfNeeded(data)
    }

    /// 读取全局 limiter 配置。
    func limiterConfig() async throws -> QbhiveLimiterConfig {
        let data = try await http.data("/config")
        do {
            let response = try JSONDecoder().decode(QbhiveConfigResponse.self, from: data)
            return response.data?.limiter ?? QbhiveLimiterConfig()
        } catch {
            throw IntegrationAPIError.decoding("蜂巢全局限速：\(error.localizedDescription)")
        }
    }

    /// 只提交 limiter 段；`?only=limiter` 让服务端保留其余配置原值。
    func saveLimiterConfig(_ config: QbhiveLimiterConfig) async throws {
        let body = try JSONEncoder().encode(["limiter": config])
        try await http.send(
            "/config",
            query: [URLQueryItem(name: "only", value: "limiter")],
            method: "POST",
            body: body,
            timeout: 30
        )
    }

    func feeds() async throws -> [QbhiveFeed] {
        let data = try await http.data("/rss/status")
        let payload = try unwrapIfNeeded(data)
        if let list = try? JSONDecoder().decode([QbhiveFeed].self, from: payload) {
            return list
        }
        if let object = try? JSONDecoder().decode([String: [QbhiveFeed]].self, from: payload) {
            return object["data"] ?? object.values.first ?? []
        }
        if payload == Data("null".utf8) { return [] }
        throw IntegrationAPIError.decoding("蜂巢 RSS 状态")
    }

    func perform(_ action: String, hash: String) async throws {
        let body = try JSONEncoder().encode(ActionBody(action: action))
        try await http.send("/torrents/\(hash)/action", method: "POST", body: body)
    }

    /// 单任务上传限速（KB/s，0 = 不限速）。蜂巢只开放了上传限速接口。
    func setUploadLimit(hash: String, kb: Int) async throws {
        let body = try JSONSerialization.data(withJSONObject: ["uploadLimit": kb])
        try await http.send("/torrents/\(hash)/limit", method: "POST", body: body)
    }

    /// 读取单任务当前上传限速（KB/s，0 = 不限速）。
    func uploadLimit(hash: String) async throws -> Int {
        let data = try await http.data("/torrents/\(hash)/limit")
        let payload = try unwrapIfNeeded(data)
        struct Limit: Decodable { let uploadLimit: Int? }
        do {
            return try JSONDecoder().decode(Limit.self, from: payload).uploadLimit ?? 0
        } catch {
            throw IntegrationAPIError.decoding("蜂巢限速：\(error.localizedDescription)")
        }
    }

    /// 通过 magnet / http(s) 链接新增任务，可换行分隔多个。
    func addTorrent(
        urls: String,
        savePath: String,
        category: String,
        tags: String,
        stopped: Bool
    ) async throws {
        let body = try JSONSerialization.data(withJSONObject: [
            "urls": urls,
            "save_path": savePath,
            "category": category,
            "tags": tags,
            "stopped": stopped
        ])
        try await http.send("/torrents/add", method: "POST", body: body, timeout: 60)
    }

    private struct ActionBody: Encodable {
        let action: String
    }

    // MARK: - 文件管理与 RSS 规则

    func rssConfig() async throws -> QbhiveRSSConfig {
        let data = try await http.data("/config")
        do {
            let response = try JSONDecoder().decode(QbhiveConfigResponse.self, from: data)
            return response.data?.rss ?? QbhiveRSSConfig()
        } catch {
            throw IntegrationAPIError.decoding("蜂巢 RSS 配置：\(error.localizedDescription)")
        }
    }

    /// 只提交 rss 段，避免覆盖其他并发修改的配置。
    func saveRSSConfig(_ config: QbhiveRSSConfig) async throws {
        let body = try JSONEncoder().encode(["rss": config])
        try await http.send(
            "/config",
            query: [URLQueryItem(name: "only", value: "rss")],
            method: "POST",
            body: body,
            timeout: 30
        )
    }

    func forceRSS() async throws {
        try await http.send("/rss/force", method: "POST", timeout: 60)
    }

    func resetRSS(feedID: String?) async throws {
        let body = try JSONEncoder().encode(["feedId": feedID ?? ""])
        try await http.send("/rss/reset", method: "POST", body: body, timeout: 60)
    }

    func fileAudit(offset: Int = 0, limit: Int = 50) async throws -> QbhiveFileAuditPage {
        let data = try await http.data(
            "/filemgr/audit",
            query: [
                URLQueryItem(name: "offset", value: String(offset)),
                URLQueryItem(name: "limit", value: String(limit))
            ],
            timeout: 30
        )
        return try decode(unwrapIfNeeded(data), path: "/filemgr/audit")
    }

    func batchRenamePreview(hash: String, template: String) async throws -> QbhiveBatchRenamePlan {
        let body = try JSONEncoder().encode(["hash": hash, "template": template])
        let data = try await http.data("/filemgr/batch/preview", method: "POST", body: body, timeout: 60)
        return try decode(unwrapIfNeeded(data), path: "/filemgr/batch/preview")
    }

    @discardableResult
    func batchRenameApply(hash: String, template: String) async throws -> Int {
        let body = try JSONEncoder().encode(["hash": hash, "template": template])
        let data = try await http.data("/filemgr/batch/apply", method: "POST", body: body, timeout: 60)
        let envelope: QbhiveApplyResponse = try decode(unwrapIfNeeded(data), path: "/filemgr/batch/apply")
        return envelope.applied ?? 0
    }

    func fileAuditRollback(id: String) async throws {
        let body = try JSONEncoder().encode(["id": id])
        _ = try await http.data("/filemgr/audit/rollback", method: "POST", body: body, timeout: 60)
    }

    private struct QbhiveApplyResponse: Codable {
        var applied: Int?
    }

    private func unwrapIfNeeded(_ data: Data) throws -> Data {
        guard let object = IntegrationEnvelope.object(from: data) else {
            throw IntegrationAPIError.notJSON
        }
        if object["success"] != nil || object["code"] != nil {
            return try IntegrationEnvelope.unwrapCode(data)
        }
        return data
    }

    private func decode<T: Decodable>(_ data: Data, path: String) throws -> T {
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw IntegrationAPIError.decoding("蜂巢 \(path)：\(error.localizedDescription)")
        }
    }
}
