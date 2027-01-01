import Foundation

struct GuanfuSnapshot: Codable, Sendable {
    var overview: GuanfuOverview?
    var events: [GuanfuEvent]
    var sources: [GuanfuSource]
    var syncHistory: [GuanfuSyncRun]?
    var fetchedAt: Date = .now
}

/// 一次源同步的历史记录（GET /api/v1/sync-history）。
struct GuanfuSyncRun: Codable, Identifiable, Hashable, Sendable {
    let id: Int64
    let source: String
    let startedAt: Int64
    let finishedAt: Int64
    let status: String
    let count: Int
    let error: String
    let trigger: String

    enum CodingKeys: String, CodingKey {
        case id, source, status, count, error, trigger
        case startedAt = "started_at"
        case finishedAt = "finished_at"
    }

    var startDate: Date? {
        startedAt > 0 ? Date(timeIntervalSince1970: TimeInterval(startedAt)) : nil
    }

    var durationSec: Int {
        guard finishedAt > startedAt else { return 0 }
        return Int(finishedAt - startedAt)
    }

    var statusTitle: String {
        status == "ok" ? "成功" : (status == "error" ? "失败" : status)
    }

    var triggerTitle: String {
        trigger == "manual" ? "手动" : "定时"
    }
}

struct GuanfuOverview: Codable, Sendable {
    let from: String
    let to: String
    let totalCount: Int
    let totals: [String: GuanfuMoneyTotals]
    let days: [GuanfuStatRow]
    let sources: [GuanfuStatRow]

    enum CodingKeys: String, CodingKey {
        case from, to, totals, days, sources
        case totalCount = "total_count"
    }

    /// 主币种：优先人民币，否则取出现次数最多的币种。
    var primaryCurrency: String? {
        if totals["CNY"] != nil { return "CNY" }
        return totals.keys.sorted().first
    }

    var primaryTotals: GuanfuMoneyTotals? {
        guard let currency = primaryCurrency else { return nil }
        return totals[currency]
    }
}

struct GuanfuMoneyTotals: Codable, Hashable, Sendable {
    let incomeCents: Int64
    let expenseCents: Int64
    let transferCents: Int64

    enum CodingKeys: String, CodingKey {
        case incomeCents = "income_cents"
        case expenseCents = "expense_cents"
        case transferCents = "transfer_cents"
    }
}

struct GuanfuStatRow: Codable, Identifiable, Hashable, Sendable {
    let key: String
    let count: Int
    let totals: [String: GuanfuMoneyTotals]

    var id: String { key }

    var primaryTotals: GuanfuMoneyTotals? {
        totals["CNY"] ?? totals.sorted { $0.key < $1.key }.first?.value
    }
}

struct GuanfuEvent: Codable, Identifiable, Hashable, Sendable {
    let id: Int64
    let source: String
    let externalID: String
    let eventType: String
    let occurredAt: Int64
    let localDate: String
    let localTime: String?
    let title: String
    let summary: String?
    let amountCents: Int64?
    let currency: String?
    let locationName: String?
    let sourceURL: String?
    let latitude: Double?
    let longitude: Double?

    enum CodingKeys: String, CodingKey {
        case id, source, title, summary, currency, latitude, longitude
        case externalID = "external_id"
        case eventType = "event_type"
        case occurredAt = "occurred_at"
        case localDate = "local_date"
        case localTime = "local_time"
        case amountCents = "amount_cents"
        case locationName = "location_name"
        case sourceURL = "source_url"
    }

    var date: Date? { Date(timeIntervalSince1970: TimeInterval(occurredAt)) }

    var hasAmount: Bool {
        guard let amountCents else { return false }
        return amountCents != 0
    }

    var sourceTitle: String { GuanfuSourceName.display(source) }
}

struct GuanfuSource: Codable, Identifiable, Hashable, Sendable {
    let name: String
    let enabled: Bool
    let intervalSecs: Int
    let lastSyncAt: Int64
    let lastError: String
    let lastCount: Int
    let baseURL: String
    let auth: String
    let credentialSet: Bool
    let configured: Bool
    let syncing: Bool

    var id: String { name }

    enum CodingKeys: String, CodingKey {
        case name, enabled, auth, configured, syncing
        case intervalSecs = "interval_secs"
        case lastSyncAt = "last_sync_at"
        case lastError = "last_error"
        case lastCount = "last_count"
        case baseURL = "base_url"
        case credentialSet = "credential_set"
    }

    var displayName: String { GuanfuSourceName.display(name) }

    var lastSyncDate: Date? {
        lastSyncAt > 0 ? Date(timeIntervalSince1970: TimeInterval(lastSyncAt)) : nil
    }

    var stateTitle: String {
        if syncing { return "同步中" }
        if !configured { return "未配置" }
        if !enabled { return "已停用" }
        if !lastError.isEmpty { return "上次失败" }
        return "正常"
    }

    var intervalText: String {
        intervalSecs > 0 ? "每 \(IntegrationDuration.compact(intervalSecs))" : "未设周期"
    }
}

struct GuanfuRange: Codable, Sendable {
    let min: String
    let max: String
}

enum GuanfuSourceName {
    private static let names: [String: String] = [
        "huozhi": "货殖",
        "mujian": "幕间",
        "qingye": "青野",
        "qiansi": "牵丝",
        "shenshi": "慎始",
        "diarum": "吾身",
        "bili-history": "留影",
        "bilibili": "留影",
        "zhichang": "知常",
        "liuxia": "流霞",
        "dawarich": "足迹",
        "immich": "相册",
        "feixi": "飞檄",
        "siwu": "司寤",
        "chuanyan": "传言",
    ]

    static func display(_ raw: String) -> String {
        names[raw] ?? raw
    }
}

enum GuanfuMoney {
    /// 把分格式化为带符号的金额文本。人民币用 ¥，其他币种带币种代码。
    static func format(cents: Int64, currency: String?) -> String {
        let rawCode = currency ?? ""
        let code = (rawCode.isEmpty ? "CNY" : rawCode).uppercased()
        let value = Double(cents) / 100
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = value == value.rounded() ? 0 : 2
        formatter.maximumFractionDigits = 2
        let number = formatter.string(from: NSNumber(value: abs(value))) ?? String(format: "%.2f", abs(value))
        let sign = value < 0 ? "-" : ""
        return code == "CNY" ? "\(sign)¥\(number)" : "\(sign)\(code) \(number)"
    }

    static func format(totals: GuanfuMoneyTotals, currency: String?) -> (income: String, expense: String) {
        (
            format(cents: totals.incomeCents, currency: currency),
            format(cents: totals.expenseCents, currency: currency)
        )
    }
}
