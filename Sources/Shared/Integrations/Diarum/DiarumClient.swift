import Foundation
import ZhongmiaoCore

struct DiarumClient: Sendable {

    private let http: IntegrationHTTP

    init(baseURL: URL, jwt: String) {
        self.http = IntegrationHTTP(baseURL: baseURL, basePath: "/api/v1", token: jwt)
    }

    func diary(date: String) async throws -> DiarumDiary? {
        let data = try await http.data("/diaries/by-date/\(date)")
        do {
            let diary = try JSONDecoder().decode(DiarumDiary.self, from: data)
            return diary.exists == false ? nil : diary
        } catch {
            throw IntegrationAPIError.decoding("吾身当日日记：\(error.localizedDescription)")
        }
    }

    /// 按日期写入正文与元数据。服务端是 upsert，且未显式传入的字段保持原值；
    /// 元数据传 nil 表示「这次不改」，传空数组才是清空。
    func save(
        date: String,
        content: String,
        mood: Int? = nil,
        moodStates: [String]? = nil,
        scenarios: [String]? = nil,
        tags: [String]? = nil
    ) async throws -> DiarumDiary {
        var payload: [String: Any] = ["date": date, "content": content]
        if let mood { payload["mood"] = mood }
        if let moodStates { payload["mood_states"] = moodStates }
        if let scenarios { payload["scenarios"] = scenarios }
        if let tags { payload["tags"] = tags }
        let body = try JSONSerialization.data(withJSONObject: payload)
        let data = try await http.data("/diaries", method: "POST", body: body)
        do {
            return try JSONDecoder().decode(DiarumDiary.self, from: data)
        } catch {
            throw IntegrationAPIError.decoding("吾身保存日记：\(error.localizedDescription)")
        }
    }

    func recent(limit: Int = 5) async throws -> [DiarumDiary] {
        let data = try await http.data(
            "/diaries/recent",
            query: [URLQueryItem(name: "limit", value: String(limit))]
        )
        do {
            return try JSONDecoder().decode(DiarumRecentResponse.self, from: data).diaries
        } catch {
            throw IntegrationAPIError.decoding("吾身最近日记：\(error.localizedDescription)")
        }
    }

    func search(_ query: String) async throws -> [DiarumSearchHit] {
        let data = try await http.data(
            "/diaries/search",
            query: [URLQueryItem(name: "q", value: query)]
        )
        do {
            return try JSONDecoder().decode(DiarumSearchResponse.self, from: data).results
        } catch {
            throw IntegrationAPIError.decoding("吾身搜索：\(error.localizedDescription)")
        }
    }

    func stats() async throws -> DiarumStats {
        let data = try await http.data(
            "/diaries/stats",
            query: [URLQueryItem(name: "tz", value: TimeZone.current.identifier)]
        )
        do {
            return try JSONDecoder().decode(DiarumStats.self, from: data)
        } catch {
            throw IntegrationAPIError.decoding("吾身统计：\(error.localizedDescription)")
        }
    }

    // MARK: - 媒体

    func media(page: Int = 1, perPage: Int = 50) async throws -> DiarumMediaPage {
        let data = try await http.data(
            "/media",
            query: [
                URLQueryItem(name: "page", value: String(page)),
                URLQueryItem(name: "perPage", value: String(perPage))
            ]
        )
        do {
            return try JSONDecoder().decode(DiarumMediaPage.self, from: data)
        } catch {
            throw IntegrationAPIError.decoding("吾身媒体列表：\(error.localizedDescription)")
        }
    }

    /// 上传一张图片。返回的 `id/file` 用来拼正文里的 `<img src>`。
    func uploadMedia(_ data: Data) async throws -> DiarumMedia {
        let raw = try await http.multipart(
            "/media",
            fileField: "file",
            fileName: "photo.jpg",
            mimeType: "image/jpeg",
            fileData: data,
            timeout: 90
        )
        do {
            return try JSONDecoder().decode(DiarumMedia.self, from: raw)
        } catch {
            throw IntegrationAPIError.decoding("吾身上传媒体：\(error.localizedDescription)")
        }
    }

    /// 文件端点带 Bearer 取原图，避免把令牌放进图片 URL。
    func mediaData(id: String, file: String) async throws -> Data {
        try await http.data(
            "/files/media/\(id)/\(file)",
            timeout: 30
        )
    }

    func deleteMedia(id: String) async throws {
        try await http.send("/media/\(id)", method: "DELETE")
    }

    /// AI 润色。服务端未配置 AI 时返回 503。
    func polish(content: String, mode: String = "medium") async throws -> String {
        let body = try JSONSerialization.data(withJSONObject: ["content": content, "mode": mode])
        let data = try await http.data("/ai/polish", method: "POST", body: body, timeout: 90)
        struct Response: Decodable { var content: String }
        do {
            return try JSONDecoder().decode(Response.self, from: data).content
        } catch {
            throw IntegrationAPIError.decoding("吾身 AI 润色：\(error.localizedDescription)")
        }
    }
}
