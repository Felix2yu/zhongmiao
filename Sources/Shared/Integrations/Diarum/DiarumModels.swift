import Foundation

struct DiarumDiary: Codable, Hashable, Sendable, Identifiable {
    var id: String?
    var date: String
    var content: String?
    var mood: Int?
    /// 情绪细分（“开心/平静…”），服务端键为 `mood_states`。
    var moodStates: [String]?
    /// 生活场景（“工作/家人…”）。
    var scenarios: [String]?
    var tags: [String]?
    var exists: Bool?
    /// 服务端最后修改时间。编辑时用它判断「这一天在别处改过没有」。
    var updated: String?

    enum CodingKeys: String, CodingKey {
        case id, date, content, mood, scenarios, tags, exists, updated
        case moodStates = "mood_states"
    }

    var identity: String { id ?? date }
    var hasContent: Bool {
        !(content ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

struct DiarumStats: Codable, Hashable, Sendable {
    var total: Int?
    var streak: Int?
}

/// `GET /diaries/exists` 返回的某一天：只用来画月历，不含正文。
struct DiarumMonthEntry: Codable, Hashable, Sendable, Identifiable {
    var date: String
    var mood: Int?
    var weather: String?
    var city: String?
    var tempMin: Int?
    var tempMax: Int?
    var hasContent: Bool?

    var id: String { date }

    enum CodingKeys: String, CodingKey {
        case date, mood, weather, city
        case tempMin = "temp_min"
        case tempMax = "temp_max"
        case hasContent = "has_content"
    }
}

struct DiarumExistsResponse: Codable, Sendable {
    var dates: [String]?
    var entries: [DiarumMonthEntry]?
}

struct DiarumRecentResponse: Codable, Sendable {
    var diaries: [DiarumDiary]
}

/// 搜索结果只带摘要，不带全文，点开再按日期取正文。
struct DiarumSearchHit: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var date: String
    var snippet: String?
    var mood: Int?
    var tags: [String]?

    var identity: String { id }
}

struct DiarumSearchResponse: Codable, Sendable {
    var results: [DiarumSearchHit]
    var total: Int?
}

struct DiarumOnThisDayResponse: Codable, Sendable {
    var date: String?
    var total: Int?
    var diaries: [DiarumDiary]?
}

struct DiarumSnapshot: Codable, Sendable {
    var today: DiarumDiary?
    var recent: [DiarumDiary]
    var stats: DiarumStats?
}

/// 吾身的媒体文件。`diary` 是引用它的日记 id 列表。
struct DiarumMedia: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var file: String
    var name: String?
    var alt: String?
    var diary: [String]?
    var created: String?
}

struct DiarumMediaPage: Codable, Sendable {
    var page: Int?
    var perPage: Int?
    var totalItems: Int?
    var totalPages: Int?
    var items: [DiarumMedia]
}
