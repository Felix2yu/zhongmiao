import Foundation

/// 飞檄原生页的快照：一次取回全部检查项。
struct FeixiSnapshot: Codable, Sendable {
    var checks: [FeixiCheck]
    var fetchedAt: Date = .now
}

/// 服务端 `/api/v3/checks/` 的单条检查项（CheckDict 的子集）。
struct FeixiCheck: Codable, Identifiable, Hashable, Sendable {

    let uuid: String
    let name: String
    let slug: String
    let tags: String
    let desc: String
    let status: String
    let grace: Int
    let nPings: Int64
    let lastPing: String?
    let nextPing: String?
    let flapping: Bool?
    let failureCount: Int?
    let failureTolerance: Int?
    let lastDuration: Int?
    let timeout: Int?
    let schedule: String?
    let tz: String?
    let channels: String
    let pingUrl: String
    let badgeUrl: String
    let manualResume: Bool?
    let started: Bool?

    var id: String { uuid }

    enum CodingKeys: String, CodingKey {
        case uuid, name, slug, tags, desc, status, grace, channels, timeout, schedule, tz
        case nPings = "n_pings"
        case lastPing = "last_ping"
        case nextPing = "next_ping"
        case flapping
        case failureCount = "failure_count"
        case failureTolerance = "failure_tolerance"
        case lastDuration = "last_duration"
        case pingUrl = "ping_url"
        case badgeUrl = "badge_url"
        case manualResume = "manual_resume"
        case started
    }

    var tagsList: [String] {
        tags.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    var channelList: [String] {
        channels.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    var statusTitle: String {
        switch status {
        case "up": "正常"
        case "grace": "宽限期"
        case "down": "异常"
        case "paused": "已暂停"
        case "new": "待首次心跳"
        case "started": "运行中"
        default: status
        }
    }

    var statusSymbol: String {
        switch status {
        case "up": "checkmark.circle.fill"
        case "grace": "clock.badge.exclamationmark"
        case "down": "xmark.octagon.fill"
        case "paused": "pause.circle.fill"
        case "new": "sparkle"
        case "started": "arrow.triangle.2.circlepath"
        default: "questionmark.circle"
        }
    }

    var isHealthy: Bool { status == "up" }
    var isFailing: Bool { status == "down" || status == "grace" }
    var isPaused: Bool { status == "paused" }

    var lastPingDate: Date? { IntegrationDate.parse(lastPing) }
    var nextPingDate: Date? { IntegrationDate.parse(nextPing) }

    var scheduleDescription: String {
        if let schedule, !schedule.isEmpty {
            let zone = (tz ?? "").isEmpty ? "" : " · \(tz ?? "")"
            return "\(schedule)\(zone)"
        }
        if let timeout {
            return "每 \(IntegrationDuration.compact(timeout)) 超时"
        }
        return "—"
    }
}

struct FeixiPing: Codable, Identifiable, Hashable, Sendable {
    let type: String
    let date: String
    let n: Int64
    let duration: Double?
    let exitStatus: Int?
    let method: String?
    let bodyUrl: String?

    var id: Int64 { n }

    enum CodingKeys: String, CodingKey {
        case type, date, n, duration, method
        case exitStatus = "exit_status"
        case bodyUrl = "body_url"
    }

    var typeTitle: String {
        switch type {
        case "success": "成功"
        case "failure": "失败"
        case "start": "开始"
        case "log": "日志"
        default: type
        }
    }
}

struct FeixiFlip: Codable, Identifiable, Hashable, Sendable {
    let timestamp: String
    let up: Int
    let oldStatus: String
    let newStatus: String
    let reason: String?

    var id: String { "\(timestamp)-\(oldStatus)-\(newStatus)" }

    enum CodingKeys: String, CodingKey {
        case timestamp, up, reason
        case oldStatus = "old_status"
        case newStatus = "new_status"
    }

    var date: Date? { IntegrationDate.parse(timestamp) }

    var isUp: Bool { up == 1 }

    var reasonTitle: String? {
        switch reason {
        case "timeout": "超时"
        case "fail": "心跳失败"
        case nil, "": nil
        default: reason
        }
    }
}

struct FeixiCheckList: Codable, Sendable {
    let checks: [FeixiCheck]
}

struct FeixiPingList: Codable, Sendable {
    let pings: [FeixiPing]
}

struct FeixiFlipList: Codable, Sendable {
    let flips: [FeixiFlip]
}
