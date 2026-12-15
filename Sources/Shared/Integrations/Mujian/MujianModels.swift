import Foundation
import ZhongmiaoCore

struct MujianDashboard: Codable, Hashable, Sendable {
    var totalRecords: Int?
    var totalCost: Double?
    var avgRating: Double?
    var totalCities: Int?
    var byCategory: [MujianNameCount]?
    var byCity: [MujianNameCount]?
    var byMonth: [MujianNameCount]?
    var topRated: [MujianRecord]?
    var recentRecords: [MujianRecord]?

    enum CodingKeys: String, CodingKey {
        case totalRecords = "total_records"
        case totalCost = "total_cost"
        case avgRating = "avg_rating"
        case totalCities = "total_cities"
        case byCategory = "by_category"
        case byCity = "by_city"
        case byMonth = "by_month"
        case topRated = "top_rated"
        case recentRecords = "recent_records"
    }
}

/// 看板里的「名字 + 数量」条目。
///
/// 服务端三种统计用的键不一样：`by_category` / `by_city` 是 `name`，
/// `by_month` 是 `month`（形如 `2026-10`）。这里做兼容解码，缺字段不至于让整份看板解码失败。
struct MujianNameCount: Codable, Hashable, Sendable, Identifiable {
    var name: String
    var count: Int

    var id: String { name }

    enum CodingKeys: String, CodingKey {
        case name, month, label, count
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        count = (try? container.decode(Int.self, forKey: .count)) ?? 0
        let candidates = [
            try? container.decode(String.self, forKey: .name),
            try? container.decode(String.self, forKey: .month),
            try? container.decode(String.self, forKey: .label)
        ]
        name = candidates.compactMap { $0 }.first { !$0.isEmpty } ?? "未分类"
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(name, forKey: .name)
        try container.encode(count, forKey: .count)
    }
}

/// 一场演出。字段与后端 `models.Record` 对齐，只取原生界面用得到的部分。
struct MujianRecord: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var name: String
    var city: String?
    var address: String?
    /// unix 秒；0 表示服务端也没记时间。
    var date: Int64?
    var dateText: String?
    var seat: String?
    var duration: Int?
    var rating: Int?
    var categoryNames: [String]?
    var artistNames: [String]?
    var remark: String?
    var watched: Bool?
    var activeStatus: Int?
    var price: Double?
    var cover: String?
    var coverFile: String?
    var coverThumb: String?

    enum CodingKeys: String, CodingKey {
        case id, name, city, address, date, dateText, seat, duration, rating
        case categoryNames, remark, watched, price
        case artistNames = "artist_names"
        case activeStatus = "active_status"
        case cover, coverFile, coverThumb
    }

    var startsAt: Date? {
        guard let date, date > 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(date))
    }

    /// 可展示的封面地址。列表接口给的是存储 key，需要补 `/uploads/` 前缀；
    /// `cover` 还可能是外部 URL、data URI 或无扩展名的旧 uuid，都要能识别并跳过。
    func coverURL(baseURL: URL?) -> URL? {
        for candidate in [coverThumb, coverFile, cover] {
            guard let raw = candidate?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !raw.isEmpty, !raw.hasPrefix("data:") else { continue }
            if raw.hasPrefix("http://") || raw.hasPrefix("https://") || raw.hasPrefix("/uploads/") {
                return MujianCoverURL.resolve(raw, baseURL: baseURL)
            }
            if raw.hasPrefix("/") || !raw.contains(".") { continue }
            return MujianCoverURL.resolve("/uploads/" + raw, baseURL: baseURL)
        }
        return nil
    }

    var categoryLabel: String {
        let names = (categoryNames ?? []).filter { !$0.isEmpty }
        return names.isEmpty ? "未分类" : names.joined(separator: " / ")
    }

    var venueLabel: String {
        [city, address].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

extension MujianRecord {

    /// 用「未来演出」缓存拼一份离线摘要。
    ///
    /// `upcoming` 快照只带列表渲染需要的字段（名称、时间、场馆、座位、封面），
    /// 评分、演员、备注、照片等仍要联网取详情。离线点开时先用它兜底，
    /// 让「点一下没反应」变成「能看见已知的那部分」。
    init(show: Show) {
        self.init(
            id: show.id,
            name: show.name,
            city: nil,
            address: show.venue,
            date: Int64(show.startsAt.timeIntervalSince1970),
            dateText: nil,
            seat: show.seat,
            duration: show.endsAt.map { Int($0.timeIntervalSince(show.startsAt) / 60) },
            rating: nil,
            categoryNames: nil,
            artistNames: nil,
            remark: nil,
            watched: nil,
            activeStatus: nil,
            price: nil,
            cover: show.coverURL?.absoluteString,
            coverFile: nil,
            coverThumb: nil
        )
    }
}

struct MujianRecordList: Codable, Sendable {
    var records: [MujianRecord]
    var total: Int?

    enum CodingKeys: String, CodingKey {
        case records, total
    }
}

struct MujianCategory: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var name: String
}

/// 记录关联的票根/现场照。`fileName` 是存储 key（`covers/xxx.webp`）。
struct MujianPhoto: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var recordId: String?
    var fileName: String
    var sort: Int?
}

struct MujianPhotoList: Codable, Sendable {
    var photos: [MujianPhoto]
}

struct MujianUploadResult: Codable, Sendable {
    var key: String
    var thumb: String?
    var created: Bool?
}

struct MujianDrama: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var name: String
    var categoryNames: [String]?
    var recordCount: Int?
}

struct MujianArtist: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var name: String
    var recordCount: Int?
}

struct MujianVenue: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var name: String
    var city: String?
    var lat: Double?
    var lng: Double?
    var recordCount: Int?

    enum CodingKeys: String, CodingKey {
        case id, name, city, lat, lng
        case recordCount = "record_count"
    }
}

/// 日历里的某一场演出。
struct MujianCalendarEvent: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var name: String
    /// unix 秒。
    var date: Int64?
    var city: String?
    var address: String?
    var coverFile: String?
    var coverThumb: String?
    var rating: Int?
    var activeStatus: Int?
    var categoryName: String?
    var categoryNames: [String]?
    var totalCost: Double?
    var costCurrency: String?

    var startsAt: Date? {
        guard let date, date > 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(date))
    }

    var categoryLabel: String {
        let names = (categoryNames ?? []).filter { !$0.isEmpty }
        if !names.isEmpty { return names.joined(separator: " / ") }
        return categoryName ?? "未分类"
    }
}

/// 年度观演报告。只取原生展示需要的字段。
struct MujianYearlyReport: Codable, Hashable, Sendable {

    struct KPI: Codable, Hashable, Sendable {
        var totalRecords: Int?
        var totalCost: Double?
        var avgRating: Double?
        var totalCities: Int?
        var totalHours: Double?
        var newArtists: Int?
        var newDramas: Int?

        enum CodingKeys: String, CodingKey {
            case totalRecords = "total_records"
            case totalCost = "total_cost"
            case avgRating = "avg_rating"
            case totalCities = "total_cities"
            case totalHours = "total_hours"
            case newArtists = "new_artists"
            case newDramas = "new_dramas"
        }
    }

    struct MonthlyPoint: Codable, Hashable, Sendable, Identifiable {
        var period: String
        var count: Int?
        var cost: Double?
        var avgRating: Double?

        var id: String { period }

        enum CodingKeys: String, CodingKey {
            case period, count, cost
            case avgRating = "avg_rating"
        }
    }

    struct Distribution: Codable, Hashable, Sendable, Identifiable {
        var name: String
        var count: Int?
        var pct: Double?

        var id: String { name }
    }

    struct Rank: Codable, Hashable, Sendable, Identifiable {
        var id: String
        var name: String
        var count: Int?
    }

    struct Weekday: Codable, Hashable, Sendable, Identifiable {
        var weekday: Int
        var name: String
        var count: Int?

        var id: Int { weekday }
    }

    var year: Int?
    var availableYears: [Int]?
    var overview: KPI?
    var monthly: [MonthlyPoint]?
    var categoryDist: [Distribution]?
    var cityDist: [Distribution]?
    var ratingDist: [Distribution]?
    var weekdayDist: [Weekday]?
    var topArtists: [Rank]?
    var topDramas: [Rank]?
    var topVenues: [Rank]?

    enum CodingKeys: String, CodingKey {
        case year, overview, monthly
        case availableYears = "available_years"
        case categoryDist = "category_dist"
        case cityDist = "city_dist"
        case ratingDist = "rating_dist"
        case weekdayDist = "weekday_dist"
        case topArtists = "top_artists"
        case topDramas = "top_dramas"
        case topVenues = "top_venues"
    }
}

struct MujianSnapshot: Codable, Sendable {
    var dashboard: MujianDashboard?
    var upcoming: [Show]
}
