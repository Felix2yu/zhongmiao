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

    func search(_ query: String, scenario: String? = nil) async throws -> [DiarumSearchHit] {
        var items = [URLQueryItem(name: "q", value: query)]
        if let scenario, !scenario.isEmpty {
            items.append(URLQueryItem(name: "scenario", value: scenario))
        }
        let data = try await http.data("/diaries/search", query: items)
        do {
            return try JSONDecoder().decode(DiarumSearchResponse.self, from: data).results
        } catch {
            throw IntegrationAPIError.decoding("吾身搜索：\(error.localizedDescription)")
        }
    }

    /// 往年今日：同月同日的所有日记。
    func onThisDay(date: String) async throws -> [DiarumDiary] {
        let data = try await http.data(
            "/diaries/on-this-day",
            query: [URLQueryItem(name: "date", value: date)]
        )
        do {
            return try JSONDecoder().decode(DiarumOnThisDayResponse.self, from: data).diaries ?? []
        } catch {
            throw IntegrationAPIError.decoding("吾身往年今日：\(error.localizedDescription)")
        }
    }

    /// 随机穿越。没有可抽取的日记时返回 nil。
    func randomDiary(excludeDate: String? = nil) async throws -> DiarumDiary? {
        var items: [URLQueryItem] = []
        if let excludeDate, !excludeDate.isEmpty {
            items.append(URLQueryItem(name: "exclude_date", value: excludeDate))
        }
        let data = try await http.data("/diaries/random", query: items)
        do {
            let diary = try JSONDecoder().decode(DiarumDiary.self, from: data)
            return diary.exists == false ? nil : diary
        } catch {
            throw IntegrationAPIError.decoding("吾身随机日记：\(error.localizedDescription)")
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

    /// 某段日期里哪些天写过日记。月历一次拉一整月，不逐日请求。
    func monthEntries(from: Date, to: Date) async throws -> [DiarumMonthEntry] {
        let data = try await http.data(
            "/diaries/exists",
            query: [
                URLQueryItem(name: "start", value: QiansiLocalDate.dayString(from)),
                URLQueryItem(name: "end", value: QiansiLocalDate.dayString(to))
            ]
        )
        do {
            return try JSONDecoder().decode(DiarumExistsResponse.self, from: data).entries ?? []
        } catch {
            throw IntegrationAPIError.decoding("吾身月历：\(error.localizedDescription)")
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

    func trashedMedia(page: Int = 1, perPage: Int = 50) async throws -> DiarumMediaPage {
        let data = try await http.data(
            "/media/trash",
            query: [
                URLQueryItem(name: "page", value: String(page)),
                URLQueryItem(name: "perPage", value: String(perPage))
            ]
        )
        do {
            return try JSONDecoder().decode(DiarumMediaPage.self, from: data)
        } catch {
            throw IntegrationAPIError.decoding("吾身媒体回收站：\(error.localizedDescription)")
        }
    }

    func restoreMedia(id: String) async throws -> DiarumMedia {
        let data = try await http.data("/media/\(id)/restore", method: "POST")
        do {
            return try JSONDecoder().decode(DiarumMedia.self, from: data)
        } catch {
            throw IntegrationAPIError.decoding("吾身恢复媒体：\(error.localizedDescription)")
        }
    }

    func permanentlyDeleteMedia(id: String) async throws {
        try await http.send("/media/\(id)/permanent", method: "DELETE")
    }

    /// 清空回收站，返回彻底删除的数量。
    func emptyTrash() async throws -> Int {
        let data = try await http.data("/media/trash", method: "DELETE")
        struct Response: Decodable { var deleted: Int }
        return (try? JSONDecoder().decode(Response.self, from: data).deleted) ?? 0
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
