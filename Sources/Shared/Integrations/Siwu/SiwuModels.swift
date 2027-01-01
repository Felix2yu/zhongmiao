import Foundation

struct SiwuSnapshot: Codable, Sendable {
    var stats: SiwuStats
    var sources: [SiwuSource]
    var runs: [SiwuRun]
    var notifications: [SiwuNotifyDelivery]?
    var fetchedAt: Date = .now
}

/// 一条通知投递记录（GET /api/notifications）。
struct SiwuNotifyDelivery: Codable, Identifiable, Hashable, Sendable {
    let id: Int64
    let sourceID: Int64
    let targetIDs: String
    let entryID: Int64
    let kind: String
    let status: String
    let title: String
    let error: String
    let createdAt: Int64

    enum CodingKeys: String, CodingKey {
        case id, kind, status, title, error
        case sourceID = "source_id"
        case targetIDs = "target_ids"
        case entryID = "entry_id"
        case createdAt = "created_at"
    }

    var createdDate: Date? {
        createdAt > 0 ? Date(timeIntervalSince1970: TimeInterval(createdAt)) : nil
    }

    var statusTitle: String {
        status == "ok" ? "已送达" : "失败"
    }

    var kindTitle: String {
        switch kind {
        case "new_entry": "新条目"
        case "content_changed": "内容更新"
        case "failure": "抓取失败"
        case "recovery": "恢复"
        case "silent_empty": "无更新"
        default: kind.isEmpty ? "通知" : kind
        }
    }
}

struct SiwuStats: Codable, Sendable {
    let sources: Int
    let enabled: Int
    let entries: Int
    let newToday: Int
    let errors24h: Int
    let emptyRuns24h: Int
    let lastRunAt: Int64
    let nextRunAt: Int64
    let targets: Int

    enum CodingKeys: String, CodingKey {
        case sources, enabled, entries, targets
        case newToday = "new_today"
        case errors24h = "errors_24h"
        case emptyRuns24h = "empty_runs_24h"
        case lastRunAt = "last_run_at"
        case nextRunAt = "next_run_at"
    }

    var lastRunDate: Date? {
        lastRunAt > 0 ? Date(timeIntervalSince1970: TimeInterval(lastRunAt)) : nil
    }

    var nextRunDate: Date? {
        nextRunAt > 0 ? Date(timeIntervalSince1970: TimeInterval(nextRunAt)) : nil
    }
}

struct SiwuPolicy: Codable, Hashable, Sendable {
    let intervalSec: Int
    let cron: String

    enum CodingKeys: String, CodingKey {
        case intervalSec = "interval_sec"
        case cron
    }
}

struct SiwuSource: Codable, Identifiable, Hashable, Sendable {
    let id: Int64
    let slug: String
    let name: String
    let kind: String
    let url: String
    let engine: String
    let enabled: Bool
    let entryCount: Int
    let feedRss: String
    let feedAtom: String
    let feedJson: String
    let createdAt: Int64
    let updatedAt: Int64
    let lastRunAt: Int64
    let nextRunAt: Int64
    let failures: Int
    let policy: SiwuPolicy?

    enum CodingKeys: String, CodingKey {
        case id, slug, name, kind, url, engine, enabled, policy
        case entryCount = "entry_count"
        case feedRss = "feed_rss"
        case feedAtom = "feed_atom"
        case feedJson = "feed_json"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case lastRunAt = "last_run_at"
        case nextRunAt = "next_run_at"
        case failures = "consecutive_failures"
    }

    var kindTitle: String {
        switch kind {
        case "html": "列表型"
        case "page": "页面型"
        case "json": "接口型"
        case "rss": "RSS"
        default: kind
        }
    }

    var kindSymbol: String {
        switch kind {
        case "html": "list.bullet.rectangle"
        case "page": "doc.text"
        case "json": "curlybraces"
        case "rss": "dot.radiowaves.left.and.right"
        default: "globe"
        }
    }

    var engineTitle: String {
        engine == "browser" ? "浏览器" : "HTTP"
    }

    var scheduleText: String {
        if let cron = policy?.cron, !cron.trimmingCharacters(in: .whitespaces).isEmpty {
            return "cron \(cron)"
        }
        if let interval = policy?.intervalSec, interval > 0 {
            return "每 \(IntegrationDuration.compact(interval))"
        }
        return "未设周期"
    }

    var lastRunDate: Date? {
        lastRunAt > 0 ? Date(timeIntervalSince1970: TimeInterval(lastRunAt)) : nil
    }

    var host: String {
        guard let host = URL(string: url)?.host, !host.isEmpty else { return url }
        return host
    }
}

struct SiwuEntry: Codable, Identifiable, Hashable, Sendable {
    let id: Int64
    let sourceID: Int64
    let title: String
    let link: String
    let summary: String
    let category: String
    let publishedAt: Int64
    let firstSeenAt: Int64

    enum CodingKeys: String, CodingKey {
        case id, title, link, summary, category
        case sourceID = "source_id"
        case publishedAt = "published_at"
        case firstSeenAt = "first_seen_at"
    }

    var publishedDate: Date? {
        publishedAt > 0 ? Date(timeIntervalSince1970: TimeInterval(publishedAt)) : nil
    }

    var linkHost: String {
        guard let host = URL(string: link)?.host, !host.isEmpty else { return "" }
        return host.replacingOccurrences(of: "www.", with: "")
    }
}

struct SiwuEntryPage: Codable, Sendable {
    let items: [SiwuEntry]
    let total: Int
}

struct SiwuRun: Codable, Identifiable, Hashable, Sendable {
    let id: Int64
    let sourceID: Int64
    let startedAt: Int64
    let finishedAt: Int64
    let status: String
    let trigger: String
    let itemsFound: Int
    let itemsNew: Int
    let itemsUpdated: Int
    let durationMS: Int64
    let error: String
    let warnings: [String]?

    enum CodingKeys: String, CodingKey {
        case id, status, trigger, error, warnings
        case sourceID = "source_id"
        case startedAt = "started_at"
        case finishedAt = "finished_at"
        case itemsFound = "items_found"
        case itemsNew = "items_new"
        case itemsUpdated = "items_updated"
        case durationMS = "duration_ms"
    }

    var startedDate: Date? {
        startedAt > 0 ? Date(timeIntervalSince1970: TimeInterval(startedAt)) : nil
    }

    var statusTitle: String {
        switch status {
        case "ok": "成功"
        case "empty": "无新增"
        case "error": "失败"
        case "running": "运行中"
        default: status
        }
    }

    var triggerTitle: String {
        switch trigger {
        case "manual": "手动"
        case "schedule": "定时"
        case "test": "测试"
        default: trigger
        }
    }
}

struct SiwuRunResult: Codable, Sendable {
    let run: SiwuRun?
    let items: Int?
    let updated: Int?
    let warnings: [String]?
    let error: String?
}

struct SiwuMe: Codable, Sendable {
    let authenticated: Bool
    let authRequired: Bool

    enum CodingKeys: String, CodingKey {
        case authenticated
        case authRequired = "auth_required"
    }
}
