import Foundation
import ZhongmiaoCore

struct LiuxiaRecord: Codable, Hashable, Sendable, Identifiable {
    var id: Int
    var city: String
    var date: String
    var time: String?
    var eventType: String
    var model: String
    var quality: Double?
    var aod: Double?

    enum CodingKeys: String, CodingKey {
        case id, city, date, time, model, quality, aod
        case eventType = "event_type"
    }

    var kind: LiuxiaEvent.Kind {
        eventType == "morning" ? .morning : .evening
    }

    var eventTitle: String { kind.title }

    var asEvent: LiuxiaEvent {
        LiuxiaEvent(
            city: city,
            date: date,
            time: time,
            kind: kind,
            quality: quality,
            aod: aod,
            model: model
        )
    }
}

struct LiuxiaToday: Codable, Hashable, Sendable {
    var today: String
    var tomorrow: String
    var data: [LiuxiaRecord]
}

struct LiuxiaDateRanking: Codable, Hashable, Sendable, Identifiable {
    var date: String
    var city: String
    var time: String?
    var eventType: String
    var model: String
    var quality: Double?
    var aod: Double?

    var id: String { "\(date)-\(city)-\(eventType)-\(model)" }

    enum CodingKeys: String, CodingKey {
        case date, city, time, model, quality, aod
        case eventType = "event_type"
    }

    var asEvent: LiuxiaEvent {
        LiuxiaEvent(
            city: city,
            date: date,
            time: time,
            kind: eventType == "morning" ? .morning : .evening,
            quality: quality,
            aod: aod,
            model: model
        )
    }
}

struct LiuxiaRankings: Codable, Sendable {
    var bestDates: [LiuxiaDateRanking]

    enum CodingKeys: String, CodingKey {
        case bestDates = "best_dates"
    }
}

struct LiuxiaSnapshot: Codable, Sendable {
    var today: LiuxiaToday?
    var cities: [String]
    /// 未来一周的高质量场次（服务端按质量取前 N 条）。
    var rankings: LiuxiaRankings?

    /// 服务端给的「今天」。缓存跨天后要重取，否则今明会被标错。
    var cachedDay: String? { today?.today }
}

// MARK: - 历史归档与城市对比

struct LiuxiaArchiveRecord: Codable, Identifiable, Sendable {
    var id: Int64
    var city: String?
    var date: String?
    var time: String?
    var eventType: String?
    var model: String?
    var aod: Double?
    var score: Double?
    var level: Int?
    var grade: String?
    var probability: Double?
    var clarity: String?

    enum CodingKeys: String, CodingKey {
        case id
        case city
        case date
        case time
        case eventType = "event_type"
        case model
        case aod
        case score
        case level
        case grade
        case probability
        case clarity
    }

    var eventTitle: String {
        eventType == "morning" ? "朝霞" : (eventType == "evening" ? "晚霞" : (eventType ?? "—"))
    }
}

struct LiuxiaModelStats: Codable, Identifiable, Sendable {
    var model: String
    var eventType: String?
    var count: Int?
    var minAOD: Double?
    var maxAOD: Double?
    var avgAOD: Double?
    var avgScore: Double?

    var id: String { "\(model)-\(eventType ?? "")" }

    enum CodingKeys: String, CodingKey {
        case model
        case eventType = "event_type"
        case count
        case minAOD = "min_aod"
        case maxAOD = "max_aod"
        case avgAOD = "avg_aod"
        case avgScore = "avg_score"
    }
}

struct LiuxiaMonthlyStats: Codable, Identifiable, Sendable {
    var month: String
    var count: Int?
    var avgAOD: Double?
    var avgScore: Double?

    var id: String { month }

    enum CodingKeys: String, CodingKey {
        case month
        case count
        case avgAOD = "avg_aod"
        case avgScore = "avg_score"
    }
}

struct LiuxiaStatistics: Codable, Sendable {
    var totalRecords: Int?
    var models: [LiuxiaModelStats]?
    var monthly: [LiuxiaMonthlyStats]?

    enum CodingKeys: String, CodingKey {
        case totalRecords = "total_records"
        case models
        case monthly
    }
}

struct LiuxiaCityComparison: Codable, Identifiable, Sendable {
    var city: String
    var avgAOD: Double?
    var avgScore: Double?
    var count: Int?

    var id: String { city }

    enum CodingKeys: String, CodingKey {
        case city
        case avgAOD = "avg_aod"
        case avgScore = "avg_score"
        case count
    }
}
