import Foundation

struct QbhiveStats: Codable, Hashable, Sendable {
    var dlSpeed: Double?
    var upSpeed: Double?
    var dlSpeedLimit: Double?
    var upSpeedLimit: Double?
    var activeCount: Int?
    var downloadingCount: Int?
    var seedingCount: Int?
    var stalledCount: Int?
    var erroredCount: Int?
    var stoppedUP: Int?
    var stoppedDL: Int?
}

struct QbhiveTorrent: Codable, Hashable, Sendable, Identifiable {
    var hash: String
    var name: String
    var state: String?
    var progress: Double?
    var size: Int64?
    var downloaded: Int64?
    var uploaded: Int64?
    var upspeed: Double?
    var dlspeed: Double?
    var category: String?
    var tags: String?
    var addedOn: Int64?
    var completionOn: Int64?
    var ratio: Double?
    var numSeeds: Int?
    var numLeechs: Int?
    var savePath: String?
    var contentPath: String?
    var lastActivity: Int64?
    var tracker: String?

    var id: String { hash }

    enum CodingKeys: String, CodingKey {
        case hash, name, state, progress, size, downloaded, uploaded, upspeed, dlspeed, category, tags, ratio, tracker
        case addedOn = "added_on"
        case completionOn = "completion_on"
        case numSeeds = "num_seeds"
        case numLeechs = "num_leechs"
        case savePath = "save_path"
        case contentPath = "content_path"
        case lastActivity = "last_activity"
    }

    /// 用任务自身字段拼一条磁力链接，方便分享或重新添加。
    var magnet: String? {
        guard !hash.isEmpty else { return nil }
        var text = "magnet:?xt=urn:btih:\(hash)"
        text += "&dn=\(Self.escapeMagnet(name))"
        if let tracker, !tracker.isEmpty {
            text += "&tr=\(Self.escapeMagnet(tracker))"
        }
        return text
    }

    /// 只保留非保留字符，避免名称里的 & 或 # 把磁力链接截断。
    private static func escapeMagnet(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    var isDownloading: Bool {
        guard let state = state?.lowercased() else { return false }
        return state.contains("dl") || state.contains("download") || state.contains("metadl") || state.contains("stalleddl")
    }

    var isSeeding: Bool {
        guard let state = state?.lowercased() else { return false }
        return state.contains("up") || state.contains("seed")
    }

    var isErrored: Bool {
        state?.lowercased().contains("error") == true
    }

    var isStopped: Bool {
        state?.lowercased().contains("paused") == true || state?.lowercased().contains("stopped") == true
    }
}

struct QbhiveFeed: Codable, Hashable, Sendable, Identifiable {
    var feedId: String?
    var feedName: String?
    var enabled: Bool?
    var lastFetchAt: String?
    var itemCount: Int?
    var matched: Int?
    var downloaded: Int?
    var failed: Int?
    var lastError: String?

    var id: String { feedId ?? feedName ?? lastFetchAt ?? "feed" }
}

/// 限速规则（全局 limiter 的一段）。
struct QbhiveLimitRule: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var name: String
    var enabled: Bool?
    var match: String?
    var uploadLimit: Int?
    var ratioTarget: Double?
    var minUploaded: Int64?

    enum CodingKeys: String, CodingKey {
        case id, name, enabled, match
        case uploadLimit = "uploadLimit"
        case ratioTarget = "ratioTarget"
        case minUploaded = "minUploaded"
    }
}

/// 蜂巢的全局 limiter 配置。
struct QbhiveLimiterConfig: Codable, Hashable, Sendable {
    var enabled: Bool?
    var interval: Int?
    var rules: [QbhiveLimitRule]?
}

/// `GET /api/config` 的外层结构，只解出 limiter。
struct QbhiveConfigResponse: Codable, Sendable {
    struct Payload: Codable, Sendable {
        var limiter: QbhiveLimiterConfig?
        var rss: QbhiveRSSConfig?
    }

    var success: Bool?
    var data: Payload?
}

struct QbhiveSnapshot: Codable, Sendable {
    var stats: QbhiveStats?
    var torrents: [QbhiveTorrent]
    var feeds: [QbhiveFeed]
}

// MARK: - 文件管理与 RSS 规则

struct QbhiveRSSRule: Codable, Hashable, Sendable, Identifiable {
    var id: String?
    var name: String?
    var enabled: Bool?
    var mode: String?
    var include: String?
    var exclude: String?
    var savePath: String?
    var category: String?
    var tags: String?
    var uploadLimit: Int?
    var stopped: Bool?

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case enabled
        case mode
        case include
        case exclude
        case savePath
        case category
        case tags
        case uploadLimit
        case stopped
    }

    var identity: String { id ?? name ?? UUID().uuidString }
}

struct QbhiveRSSFeedConfig: Codable, Hashable, Sendable, Identifiable {
    var id: String?
    var name: String?
    var url: String?
    var enabled: Bool?
    var rules: [QbhiveRSSRule]?

    var identity: String { id ?? name ?? url ?? "feed" }
}

struct QbhiveRSSConfig: Codable, Hashable, Sendable {
    var enabled: Bool?
    var interval: Int?
    var feeds: [QbhiveRSSFeedConfig]?
}

struct QbhiveFileAuditEntry: Codable, Identifiable, Sendable {
    var id: String
    var ts: Int64?
    var hash: String?
    var torrent: String?
    var old: String?
    var new: String?
    var via: String?
    var status: String?
}

struct QbhiveFileAuditPage: Codable, Sendable {
    var entries: [QbhiveFileAuditEntry]?
    var total: Int?
}

struct QbhiveRenameItem: Codable, Identifiable, Sendable {
    var old: String
    var new: String

    var id: String { old }
}

struct QbhiveBatchRenamePlan: Codable, Sendable {
    var plan: [QbhiveRenameItem]?
    var total: Int?
}
