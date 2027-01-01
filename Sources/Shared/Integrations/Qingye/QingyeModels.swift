import Foundation

struct QingyeRoom: Codable, Hashable, Sendable, Identifiable {
    var id: Int
    var name: String
    var sort: Int?
    var isOutdoor: Bool?
    var icon: String?
    var count: Int?
}

struct QingyePlant: Codable, Hashable, Sendable, Identifiable {
    var id: Int
    var name: String
    var species: String?
    var photo: String?
    var roomId: Int
    var room: QingyeRoom?
    var note: String?
    var location: String?
    var acquiredDate: Date?
    var lightReq: String?
    var attributes: String?
    var createdAt: Date?
    var updatedAt: Date?
}

struct QingyeTask: Codable, Hashable, Sendable, Identifiable {
    var id: Int
    var plantId: Int
    var plant: QingyePlant?
    var type: String
    var title: String
    var intervalDays: Int
    var baseIntervalDays: Int?
    var lastDoneAt: Date?
    var nextDue: Date
    var active: Bool
    var createdAt: Date?
    var updatedAt: Date?

    var typeSymbol: String {
        switch type {
        case "water": "drop"
        case "fertilize": "leaf"
        case "mist": "cloud.drizzle"
        case "repot": "arrow.up.right.square"
        case "prune": "scissors"
        case "clean": "sparkles"
        case "pesticide": "ant"
        default: "ellipsis.circle"
        }
    }
}

struct QingyeCareLog: Codable, Hashable, Sendable, Identifiable {
    var id: Int
    var plantId: Int
    var plant: QingyePlant?
    var type: String
    var title: String
    var at: Date
    var note: String?
    var source: String?
    var taskId: Int?
}

/// 青野设置（工作日 / 偏好 / 通知）。
struct QingyeSettings: Codable, Hashable, Sendable {
    var id: Int?
    var workdays: String?
    var prefs: String?
    var notifyURL: String?
    var digestHour: Int?

    enum CodingKeys: String, CodingKey {
        case id, workdays, prefs
        case notifyURL = "notifyURL"
        case digestHour = "digestHour"
    }

    /// 工作日取值 1=周一 … 7=周日。
    var workdaySet: Set<Int> {
        Set(
            (workdays ?? "1,2,3,4,5")
                .split(separator: ",")
                .compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        )
    }
}

struct QingyeSnapshot: Codable, Sendable {
    var rooms: [QingyeRoom]
    var plants: [QingyePlant]
    var tasks: [QingyeTask]
    var careLogs: [QingyeCareLog]
}

/// 新建植物的入参。字段与后端 plantBody 一一对应（roomId 用 0 表示未分房）。
struct QingyePlantDraft: Sendable {
    var name: String
    var species: String = ""
    var roomID: Int = 0
    var note: String = ""
    var location: String = ""
    var lightRequirement: String = ""
    var acquiredDate: String = ""
    /// 编辑时原样带回，服务端整行覆盖会清空未传的图片与属性。
    var photo: String = ""
    var attributes: String = ""
    /// 表单里新选的照片（JPEG）。保存后单独走上传接口。
    var photoData: Data?
}

/// 养护指南：植物库匹配到的说明。匹配不到时 found 为 false。
struct QingyeCareGuide: Codable, Hashable, Sendable {
    var found: Bool
    var libraryId: Int?
    var name: String?
    var alias: String?
    var guide: String?
    var link: String?
}

/// 一条养护日记（照片 + 说明）。
struct QingyeDiary: Codable, Hashable, Sendable, Identifiable {
    var id: Int
    var plantId: Int
    var plant: QingyePlant?
    /// 站内相对路径 `/uploads/...`。
    var image: String
    var caption: String?
    var takenAt: Date?
    var createdAt: Date?

    enum CodingKeys: String, CodingKey {
        case id, plant, image, caption
        case plantId = "plantId"
        case takenAt = "takenAt"
        case createdAt = "createdAt"
    }
}

struct QingyeDiaryPage: Codable, Sendable {
    var list: [QingyeDiary]
    var total: Int?
    var page: Int?
    var pageSize: Int?
}

// MARK: - 天气与养护策略

/// 当前天气。后端 `WeatherNow` 没有 json tag，序列化后字段名首字母大写。
struct QingyeWeatherNow: Codable, Hashable, Sendable {
    var temp: Double?
    var condition: String?
    var icon: String?
    var obsTime: Date?

    enum CodingKeys: String, CodingKey {
        case temp = "Temp"
        case condition = "Condition"
        case icon = "Icon"
        case obsTime = "ObsTime"
    }
}

/// 天气智能养护策略配置（存于服务端 UserSetting.Prefs）。
struct QingyeWeatherConfig: Codable, Hashable, Sendable {
    var city: String?
    var lat: Double?
    var lon: Double?
    var coldTemp: Double?
    var hotTemp: Double?
    var waterAdj: Int?
    var fertAdj: Int?
    var rainDelayH: Int?
    var enabled: Bool?
    var pollMinutes: Int?
}

/// 一条天气触发的策略调整记录。
struct QingyeWeatherLog: Codable, Hashable, Sendable, Identifiable {
    var id: Int
    var at: Date?
    var temp: Double?
    var condition: String?
    /// cold / hot / rain / refresh。
    var kind: String?
    var taskId: Int?
    var plantId: Int?
    var detail: String?

    var kindTitle: String {
        switch kind {
        case "cold": return "低温"
        case "hot": return "高温"
        case "rain": return "降雨"
        case "refresh": return "轮询"
        default: return "调整"
        }
    }

    var kindSymbol: String {
        switch kind {
        case "cold": return "thermometer.snowflake"
        case "hot": return "thermometer.sun"
        case "rain": return "cloud.rain"
        default: return "arrow.triangle.2.circlepath"
        }
    }
}

/// `GET /weather/current` 的响应。
struct QingyeWeatherResponse: Codable, Hashable, Sendable {
    var config: QingyeWeatherConfig?
    var current: QingyeWeatherNow?
    var available: Bool?
}

enum QingyeDate {

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let raw = try container.decode(String.self)
            if let date = fractionalFormatter.date(from: raw) ?? plainFormatter.date(from: raw) {
                return date
            }
            if let date = dateOnlyFormatter.date(from: raw) {
                return date
            }
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "无法解析青野时间：\(raw)"
            )
        }
        return decoder
    }()

    static func string(from date: Date) -> String {
        fractionalFormatter.string(from: date)
    }

    nonisolated(unsafe) private static let fractionalFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = .current
        return formatter
    }()

    nonisolated(unsafe) private static let plainFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = .current
        return formatter
    }()

    private static let dateOnlyFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()
}

// MARK: - CSV 导入与植物库在线导入

struct QingyeImportRow: Codable, Identifiable, Sendable {
    var line: Int
    var status: String
    var reason: String?

    var id: Int { line }
    var isImportable: Bool { status != "error" }
    var statusTitle: String {
        switch status {
        case "ok": "可导入"
        case "warning": "有警告"
        default: "错误"
        }
    }
}

struct QingyeImportPreview: Codable, Sendable {
    var kind: String?
    var rows: [QingyeImportRow]
    var valid: Int?
    var invalid: Int?
    var summary: String?
}

struct QingyeImportResult: Codable, Sendable {
    var kind: String?
    var created: Int?
    var skipped: Int?
    var plantIds: [Int]?
    var taskIds: [Int]?
    var message: String?

    enum CodingKeys: String, CodingKey {
        case kind
        case created
        case skipped
        case plantIds = "plantIds"
        case taskIds = "taskIds"
        case message
    }
}

struct QingyeLibraryImportResult: Codable, Sendable {
    var id: Int?
    var name: String?
    var message: String?
}
