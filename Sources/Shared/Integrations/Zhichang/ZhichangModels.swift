import Foundation

struct ZhichangSnapshot: Codable, Sendable {
    var metrics: [ZhichangMetric]
    var summary: [ZhichangSummaryItem]
    var summaryDate: String
    var daily: [String: [ZhichangDailyPoint]]
    var sleep: [ZhichangSleepRow]
    var workouts: [ZhichangWorkoutRow]
    var sources: [ZhichangSource]
    var sync: ZhichangSyncStatus?
    var baseline: [ZhichangBaselineItem]?
    var coverage: [ZhichangCoverageItem]?
    var ecg: [ZhichangECGRecord]?
    var fetchedAt: Date = .now
}

// MARK: - 指标字典

struct ZhichangMetric: Codable, Identifiable, Hashable, Sendable {
    let metric: String
    let displayNameZH: String
    let kind: String
    let dayAgg: String
    let crossSourceAgg: String
    let unit: String
    let preferredUnit: String
    let chart: String
    let enabled: Bool
    let sortOrder: Int
    let updatedAt: String?

    var id: String { metric }

    enum CodingKeys: String, CodingKey {
        case metric, kind, unit, chart, enabled
        case displayNameZH = "display_name_zh"
        case dayAgg = "day_agg"
        case crossSourceAgg = "cross_source_agg"
        case preferredUnit = "preferred_unit"
        case sortOrder = "sort_order"
        case updatedAt = "updated_at"
    }

    var title: String {
        displayNameZH.isEmpty ? metric : displayNameZH
    }

    var resolvedUnit: String {
        preferredUnit.isEmpty ? unit : preferredUnit
    }

    /// 时序图形：bar 用柱状，其余（line/stacked 等）用折线。
    var usesBarChart: Bool {
        chart == "bar"
    }
}

// MARK: - 今日概览

struct ZhichangSummaryItem: Codable, Identifiable, Hashable, Sendable {
    let metric: String
    let displayName: String
    let unit: String
    let value: Double?
    let prevValue: Double?
    let delta: Double?
    let deltaPct: Double?
    let updatedAt: String?

    var id: String { metric }

    enum CodingKeys: String, CodingKey {
        case metric, unit, value, delta
        case displayName = "display_name"
        case prevValue = "prev_value"
        case deltaPct = "delta_pct"
        case updatedAt = "updated_at"
    }

    var title: String {
        displayName.isEmpty ? metric : displayName
    }
}

// MARK: - 日级序列

struct ZhichangDailyPoint: Codable, Hashable, Sendable {
    let date: String
    let metric: String
    let value: Double
    let sampleCount: Int
    let sourceCount: Int

    enum CodingKeys: String, CodingKey {
        case date, metric, value
        case sampleCount = "sample_count"
        case sourceCount = "source_count"
    }
}

// MARK: - 睡眠

struct ZhichangSleepRow: Codable, Identifiable, Hashable, Sendable {
    let localDate: String
    let source: String
    let sleepStart: String?
    let sleepEnd: String?
    let inBedStart: String?
    let inBedEnd: String?
    let totalSleepHr: Double?
    let asleepHr: Double?
    let coreHr: Double?
    let deepHr: Double?
    let remHr: Double?
    let awakeHr: Double?
    let inBedHr: Double?
    let tzOffsetMin: Int
    let awakeCount: Int?
    let wasoHr: Double?

    var id: String { "\(localDate)|\(source)" }

    enum CodingKeys: String, CodingKey {
        case source
        case localDate = "local_date"
        case sleepStart = "sleep_start"
        case sleepEnd = "sleep_end"
        case inBedStart = "in_bed_start"
        case inBedEnd = "in_bed_end"
        case totalSleepHr = "total_sleep_hr"
        case asleepHr = "asleep_hr"
        case coreHr = "core_hr"
        case deepHr = "deep_hr"
        case remHr = "rem_hr"
        case awakeHr = "awake_hr"
        case inBedHr = "in_bed_hr"
        case tzOffsetMin = "tz_offset_min"
        case awakeCount = "awake_count"
        case wasoHr = "waso_hr"
    }

    var sleepStartDate: Date? { IntegrationDate.parse(sleepStart) }
    var sleepEndDate: Date? { IntegrationDate.parse(sleepEnd) }

    /// 「23:40 – 07:05」形式的起止时间。
    var timeRange: String? {
        guard let start = sleepStartDate, let end = sleepEndDate else { return nil }
        return "\(IntegrationDate.time(start)) – \(IntegrationDate.time(end))"
    }

    var stages: [(title: String, hours: Double)] {
        var items: [(String, Double)] = []
        if let coreHr { items.append(("核心", coreHr)) }
        if let deepHr { items.append(("深睡", deepHr)) }
        if let remHr { items.append(("REM", remHr)) }
        if let awakeHr { items.append(("清醒", awakeHr)) }
        return items.filter { $0.1 > 0 }
    }
}

// MARK: - 运动

struct ZhichangWorkoutRow: Codable, Identifiable, Hashable, Sendable {
    let id: Int64
    let localDate: String
    let name: String
    let source: String
    let start: String
    let end: String
    let durationMin: Double
    let totalEnergy: Double?
    let energyUnit: String
    let activeEnergy: Double?
    let activeEnergyUnit: String
    let totalDistance: Double?
    let distanceUnit: String
    let avgHR: Double?
    let maxHR: Double?
    let effortScore: Double?

    enum CodingKeys: String, CodingKey {
        case id, name, source, start, end
        case localDate = "local_date"
        case durationMin = "duration_min"
        case totalEnergy = "total_energy"
        case energyUnit = "energy_unit"
        case activeEnergy = "active_energy"
        case activeEnergyUnit = "active_energy_unit"
        case totalDistance = "total_distance"
        case distanceUnit = "distance_unit"
        case avgHR = "avg_hr"
        case maxHR = "max_hr"
        case effortScore = "effort_score"
    }

    var startDate: Date? { IntegrationDate.parse(start) }
}

// MARK: - 数据来源与同步

struct ZhichangSource: Codable, Identifiable, Hashable, Sendable {
    let source: String
    let deviceClass: String
    let preferred: Bool
    let firstSeen: String
    let lastSeen: String
    let samples: Int64

    var id: String { source }

    enum CodingKeys: String, CodingKey {
        case source, preferred, samples
        case deviceClass = "device_class"
        case firstSeen = "first_seen"
        case lastSeen = "last_seen"
    }
}

struct ZhichangRunBrief: Codable, Identifiable, Hashable, Sendable {
    let id: Int64
    let transport: String
    let automationID: String?
    let receivedAt: String
    let sampleCount: Int
    let inserted: Int
    let duplicates: Int
    let workouts: Int
    let sleep: Int
    let ecg: Int
    let status: String
    let error: String?

    enum CodingKeys: String, CodingKey {
        case id, transport, inserted, duplicates, workouts, sleep, ecg, status, error
        case automationID = "automation_id"
        case sampleCount = "sample_count"
        case receivedAt = "received_at"
    }

    var statusTitle: String {
        switch status {
        case "ok": "成功"
        case "error": "失败"
        case "partial": "部分"
        default: status.isEmpty ? "未知" : status
        }
    }
}

struct ZhichangWatermark: Codable, Hashable, Sendable {
    let automationID: String
    let metric: String
    let lastLocalDate: String

    enum CodingKeys: String, CodingKey {
        case automationID = "automation_id"
        case metric
        case lastLocalDate = "last_local_date"
    }
}

struct ZhichangSyncStatus: Codable, Sendable {
    let lastRun: ZhichangRunBrief?
    let recentRuns: [ZhichangRunBrief]
    let watermarks: [ZhichangWatermark]
    let missingDays: [String]
    let homeTimezone: String?

    enum CodingKeys: String, CodingKey {
        case lastRun = "last_run"
        case recentRuns = "recent_runs"
        case watermarks
        case missingDays = "missing_days"
        case homeTimezone = "home_timezone"
    }
}

// MARK: - 数值格式化

enum ZhichangFormat {

    private static let decimal: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 1
        formatter.minimumFractionDigits = 0
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter
    }()

    static func unit(_ raw: String) -> String {
        switch raw {
        case "count": ""
        case "hr": "小时"
        case "kcal": "千卡"
        case "min": "分钟"
        case "degC": "°C"
        case "breaths/min": "次/分"
        case "km/hr": "km/h"
        default: raw
        }
    }

    static func number(_ value: Double) -> String {
        if value == value.rounded() {
            let formatter = NumberFormatter()
            formatter.numberStyle = .decimal
            formatter.maximumFractionDigits = 0
            formatter.locale = Locale(identifier: "en_US_POSIX")
            return formatter.string(from: NSNumber(value: value)) ?? String(Int(value))
        }
        return decimal.string(from: NSNumber(value: value)) ?? String(format: "%.1f", value)
    }

    static func value(_ value: Double?, unit rawUnit: String) -> String {
        guard let value else { return "—" }
        let text = number(value)
        let suffix = unit(rawUnit)
        return suffix.isEmpty ? text : "\(text) \(suffix)"
    }

    /// 「较昨日 +1,234（+2.1%）」；没有昨日数据时返回 nil。
    static func delta(_ item: ZhichangSummaryItem) -> String? {
        guard let delta = item.delta, delta != 0 else { return nil }
        let sign = delta > 0 ? "+" : ""
        let amount = "\(sign)\(number(delta))"
        if let pct = item.deltaPct {
            let pctSign = pct > 0 ? "+" : ""
            return "较昨日 \(amount)（\(pctSign)\(String(format: "%.1f", pct))%）"
        }
        return "较昨日 \(amount)"
    }

    /// 小时数 → 「7 小时 12 分」。
    static func hours(_ hours: Double?) -> String {
        guard let hours, hours > 0 else { return "—" }
        let minutes = Int((hours * 60).rounded())
        if minutes < 60 { return "\(minutes) 分钟" }
        let h = minutes / 60
        let m = minutes % 60
        return m == 0 ? "\(h) 小时" : "\(h) 小时 \(m) 分"
    }

    static func shortHours(_ hours: Double?) -> String? {
        guard let hours, hours > 0 else { return nil }
        let minutes = Int((hours * 60).rounded())
        return hours >= 1 ? String(format: "%.1fh", hours) : "\(minutes)min"
    }
}

// MARK: - 指标基线（最新值 vs 常态）

struct ZhichangBaselineItem: Codable, Identifiable, Hashable, Sendable {
    let metric: String
    let date: String
    let value: Double?
    let prevValue: Double?
    let baseline: Double?
    let deviationPct: Double?
    let sampleDays: Int
    let windowDays: Int

    var id: String { metric }

    enum CodingKeys: String, CodingKey {
        case metric, date, value, baseline
        case prevValue = "prev_value"
        case deviationPct = "deviation_pct"
        case sampleDays = "sample_days"
        case windowDays = "window_days"
    }

    /// 最新值相对常态的偏离方向：>0 高于常态，<0 低于常态，nil 无法比较。
    var deviationDirection: Int? {
        guard let deviationPct, deviationPct != 0 else { return nil }
        return deviationPct > 0 ? 1 : -1
    }
}

struct ZhichangBaselineResponse: Codable, Sendable {
    let date: String
    let window: Int
    let items: [ZhichangBaselineItem]
}

// MARK: - 数据覆盖

struct ZhichangCoverageItem: Codable, Identifiable, Hashable, Sendable {
    let metric: String
    let days: Int
    let lastDate: String
    let daysSince: Int

    var id: String { metric }

    enum CodingKeys: String, CodingKey {
        case metric, days
        case lastDate = "last_date"
        case daysSince = "days_since"
    }
}

struct ZhichangCoverageResponse: Codable, Sendable {
    let from: String
    let to: String
    let windowDays: Int
    let rows: [ZhichangCoverageItem]

    enum CodingKeys: String, CodingKey {
        case from, to, rows
        case windowDays = "window_days"
    }
}

// MARK: - 心电记录

struct ZhichangECGRecord: Codable, Identifiable, Hashable, Sendable {
    let id: Int64
    let localDate: String
    let start: String
    let end: String
    let durationSec: Double
    let classification: String
    let averageHeartRate: Double?
    let voltageCount: Int
    let source: String

    enum CodingKeys: String, CodingKey {
        case id, start, end, source
        case localDate = "local_date"
        case durationSec = "duration_sec"
        case classification = "classification"
        case averageHeartRate = "average_heart_rate"
        case voltageCount = "voltage_count"
    }

    var startDate: Date? { IntegrationDate.parse(start) }

    var durationText: String {
        let minutes = Int(durationSec / 60)
        let seconds = Int(durationSec) % 60
        return minutes > 0 ? "\(minutes) 分 \(seconds) 秒" : "\(seconds) 秒"
    }
}

struct ZhichangECGResponse: Codable, Sendable {
    let from: String
    let to: String
    let records: [ZhichangECGRecord]
}

// MARK: - 单晚睡眠分期

struct ZhichangStageSeg: Codable, Hashable, Sendable {
    let start: String
    let end: String
    let stage: String
    let localMin: Int
    let durationMin: Double

    enum CodingKeys: String, CodingKey {
        case start, end, stage
        case localMin = "local_min"
        case durationMin = "duration_min"
    }

    var stageTitle: String {
        switch stage {
        case "awake": "清醒"
        case "rem": "REM"
        case "core": "核心睡眠"
        case "deep": "深睡"
        case "asleep": "睡眠"
        case "inbed": "在床"
        default: "其他"
        }
    }
}

struct ZhichangSleepStagesResponse: Codable, Sendable {
    let localDate: String
    let source: String
    let hasSession: Bool
    let sleepStart: String?
    let sleepEnd: String?
    let segments: [ZhichangStageSeg]
    let totals: [String: Double]?

    enum CodingKeys: String, CodingKey {
        case localDate = "local_date"
        case source
        case hasSession = "has_session"
        case sleepStart = "sleep_start"
        case sleepEnd = "sleep_end"
        case segments
        case totals
    }
}

// MARK: - 夜间生理指标

struct ZhichangNightMetricRow: Codable, Identifiable, Hashable, Sendable {
    let localDate: String
    let metric: String
    let source: String
    let avg: Double
    let min: Double
    let max: Double
    let sampleCount: Int

    var id: String { "\(localDate)|\(metric)" }

    enum CodingKeys: String, CodingKey {
        case localDate = "local_date"
        case metric, source, avg, min, max
        case sampleCount = "sample_count"
    }
}

struct ZhichangNightMetricsResponse: Codable, Sendable {
    let from: String
    let to: String
    let rows: [ZhichangNightMetricRow]
}

// MARK: - 运动心率曲线

struct ZhichangWorkoutSeries: Codable, Sendable {
    let workoutID: Int64
    let start: String
    let hrSecs: [Int]?
    let hrBPM: [Double]?
    let hasRoute: Bool
    let routePoints: Int

    enum CodingKeys: String, CodingKey {
        case start
        case workoutID = "workout_id"
        case hrSecs = "hr_secs"
        case hrBPM = "hr_bpm"
        case hasRoute = "has_route"
        case routePoints = "route_points"
    }

    /// 心率采样点（经过秒数，心率值）。
    var heartRatePoints: [(minute: Double, bpm: Double)] {
        guard let secs = hrSecs, let bpms = hrBPM, secs.count == bpms.count else { return [] }
        return zip(secs, bpms).map { (minute: Double($0) / 60.0, bpm: $1) }
    }
}
