import Foundation

struct ShenshiTask: Codable, Hashable, Sendable, Identifiable {
    var id: Int64
    var title: String
    var notes: String?
    var status: String?
    var priority: Int?
    var dueDate: String?
    var dueTime: String?
    var remindAt: String?
    var listName: String?
    var completedAt: String?
    var subtaskDone: Int?
    var subtaskOpen: Int?

    enum CodingKeys: String, CodingKey {
        case id, title, notes, status, priority
        case dueDate = "dueDate"
        case dueTime = "dueTime"
        case remindAt = "remindAt"
        case listName = "listName"
        case completedAt = "completedAt"
        case subtaskDone = "subtaskDone"
        case subtaskOpen = "subtaskOpen"
    }

    var isDone: Bool { status == "done" }

    /// 离线完成时的乐观副本：翻转 status 并补/清 completedAt。
    func withDone(_ completed: Bool) -> ShenshiTask {
        var copy = self
        copy.status = completed ? "done" : "open"
        copy.completedAt = completed ? ShenshiDate.dayString(from: Date()) : nil
        return copy
    }
}

struct ShenshiTasksResponse: Codable, Sendable {
    var tasks: [ShenshiTask]
    var count: Int?
}

/// 单条任务的完整详情。`/api/tasks/{id}` 会把子任务、关联、标签一并装配回来。
struct ShenshiTaskDetail: Codable, Hashable, Sendable, Identifiable {
    var id: Int64
    var title: String
    var notes: String?
    var status: String?
    var priority: Int?
    var dueDate: String?
    var dueTime: String?
    var listName: String?
    var url: String?
    var progress: Int?
    var subtasks: [ShenshiSubtask]?
    var links: [ShenshiTaskLink]?
    var tags: [ShenshiTag]?
    var createdAt: String?
    var updatedAt: String?
    var completedAt: String?

    enum CodingKeys: String, CodingKey {
        case id, title, notes, status, priority, url, progress
        case dueDate = "dueDate"
        case dueTime = "dueTime"
        case listName = "listName"
        case subtasks, links, tags
        case createdAt = "createdAt"
        case updatedAt = "updatedAt"
        case completedAt = "completedAt"
    }

    var isDone: Bool { status == "done" }
}

struct ShenshiSubtask: Codable, Hashable, Sendable, Identifiable {
    var id: Int64
    var taskId: Int64?
    var parentId: Int64?
    var title: String
    var dueDate: String?
    var done: Bool
    var children: [ShenshiSubtask]?

    enum CodingKeys: String, CodingKey {
        case id, title, done, children
        case taskId = "taskId"
        case parentId = "parentId"
        case dueDate = "dueDate"
    }

    /// 展开成「深度 + 节点」的线性序列，列表里用缩进表达层级。
    func flattened(depth: Int = 0) -> [(depth: Int, node: ShenshiSubtask)] {
        var out: [(Int, ShenshiSubtask)] = [(depth, self)]
        for child in children ?? [] {
            out.append(contentsOf: child.flattened(depth: depth + 1))
        }
        return out
    }
}

struct ShenshiTaskLink: Codable, Hashable, Sendable, Identifiable {
    var id: Int64
    var taskId: Int64?
    var linkedTaskId: Int64?
    var kind: String?
    var title: String?
    var status: String?
    var listName: String?

    enum CodingKeys: String, CodingKey {
        case id, kind, title, status
        case taskId = "taskId"
        case linkedTaskId = "linkedTaskId"
        case listName = "listName"
    }

    /// related 是互相关联，blocked_by 表示当前任务被对方阻塞。
    var kindTitle: String {
        kind == "blocked_by" ? "被阻塞" : "关联"
    }
}

struct ShenshiTag: Codable, Hashable, Sendable, Identifiable {
    var id: Int64
    var name: String
    var color: String?
}

struct ShenshiHabit: Codable, Hashable, Sendable, Identifiable {
    var id: Int64
    var name: String
    var icon: String?
    var cadence: String?
    var weekdays: String?
    var target: Int?
    var archived: Bool?
}

struct ShenshiHabitStat: Codable, Hashable, Sendable {
    var habitId: Int64
    var streak: Int?
    var today: Int?
    var rate: Double?
    var due: Int?

    enum CodingKeys: String, CodingKey {
        case habitId, streak, today, rate, due
    }
}

struct ShenshiHabitBoard: Codable, Sendable {
    var habits: [ShenshiHabit]
    var stats: [ShenshiHabitStat]?
}

struct ShenshiReminderHit: Codable, Hashable, Sendable {
    var task: ShenshiTask
    var ackId: Int64
    var fireAt: String
    var dueLabel: String?
    var overdue: Bool?

    enum CodingKeys: String, CodingKey {
        case task, fireAt, dueLabel, overdue
        case ackId = "ackId"
    }
}

struct ShenshiRemindersResponse: Codable, Sendable {
    var reminders: [ShenshiReminderHit]
}

struct ShenshiStats: Codable, Hashable, Sendable {
    var totalOpen: Int?
    var dueToday: Int?
    var overdue: Int?
    var doneToday: Int?
    var streakDays: Int?
    var completion: Double?
    var focusMinutes: Int?
    var trend: [ShenshiTrendPoint]?

    enum CodingKeys: String, CodingKey {
        case totalOpen, dueToday, overdue, doneToday, streakDays, completion
        case focusMinutes, trend
    }
}

/// 单日趋势点（慎始 /stats 的 trend 字段）。
struct ShenshiTrendPoint: Codable, Hashable, Sendable {
    var date: String
    var created: Int?
    var done: Int?
    var focus: Int?

    enum CodingKeys: String, CodingKey {
        case date, created, done, focus
    }
}

/// 一次专注记录（/api/focus）。
struct ShenshiFocusSession: Codable, Hashable, Sendable, Identifiable {
    var id: Int64
    var taskId: Int64?
    var taskTitle: String?
    var minutes: Int
    var startedAt: String?
    var endedAt: String?

    enum CodingKeys: String, CodingKey {
        case id, minutes
        case taskId
        case taskTitle
        case startedAt
        case endedAt
    }

    var startDate: Date? { ShenshiDate.parse(startedAt) }
}

/// 一条操作历史（/api/history/activities）。
struct ShenshiActivity: Codable, Hashable, Sendable, Identifiable {
    var id: Int64
    var kind: String
    var taskId: Int64?
    var title: String
    var detail: String?
    var source: String?
    var createdAt: String?

    enum CodingKeys: String, CodingKey {
        case id, kind, title, detail, source
        case taskId
        case createdAt
    }

    var createdDate: Date? { ShenshiDate.parse(createdAt) }

    var kindTitle: String {
        switch kind {
        case "create": "新建"
        case "update": "编辑"
        case "complete": "完成"
        case "reopen": "重开"
        case "delete": "删除"
        case "archive": "归档"
        case "unarchive": "恢复"
        case "star": "加星"
        case "unstar": "去星"
        default: kind.isEmpty ? "变更" : kind
        }
    }
}

/// 分组。可以嵌套，`lists` 是直属清单。
struct ShenshiFolder: Codable, Hashable, Sendable, Identifiable {
    var id: Int64
    var parentId: Int64?
    var name: String
    var color: String?
    var icon: String?
    var sortOrder: Int?
    var collapsed: Bool?
    var archived: Bool?
    var lists: [ShenshiList]?
    var children: [ShenshiFolder]?

    enum CodingKeys: String, CodingKey {
        case id, name, color, icon, collapsed, archived, lists, children
        case parentId = "parentId"
        case sortOrder = "sortOrder"
    }
}

/// 清单：任务的直接归属容器。
struct ShenshiList: Codable, Hashable, Sendable, Identifiable {
    var id: Int64
    var folderId: Int64?
    var name: String
    var color: String?
    var icon: String?
    var sortOrder: Int?
    var archived: Bool?
    var starred: Bool?
    var taskCount: Int?

    enum CodingKeys: String, CodingKey {
        case id, name, color, icon, archived, starred
        case folderId = "folderId"
        case sortOrder = "sortOrder"
        case taskCount = "taskCount"
    }
}

/// 标签列表项（比任务详情里的标签多一个未完成计数）。
struct ShenshiTagSummary: Codable, Hashable, Sendable, Identifiable {
    var id: Int64
    var name: String
    var color: String?
    var taskCount: Int?

    enum CodingKeys: String, CodingKey {
        case id, name, color
        case taskCount = "taskCount"
    }
}

struct ShenshiFoldersResponse: Codable, Sendable {
    var folders: [ShenshiFolder]
}

struct ShenshiListsResponse: Codable, Sendable {
    var lists: [ShenshiList]
}

struct ShenshiTagsResponse: Codable, Sendable {
    var tags: [ShenshiTagSummary]
}

/// 每日复盘。
struct ShenshiReview: Codable, Hashable, Sendable, Identifiable {
    var reviewID: Int64?
    var date: String
    var mood: String?
    var wins: String?
    var blockers: String?
    var tomorrow: String?
    var updatedAt: String?

    var id: String { date }

    enum CodingKeys: String, CodingKey {
        case date, mood, wins, blockers, tomorrow
        case reviewID = "id"
        case updatedAt = "updatedAt"
    }
}

struct ShenshiReviewsResponse: Codable, Sendable {
    var reviews: [ShenshiReview]
}

struct ShenshiSnapshot: Codable, Sendable {
    var today: [ShenshiTask]
    var overdue: [ShenshiTask]
    var habits: [ShenshiHabit]
    var habitStats: [ShenshiHabitStat]
    var reminders: [ShenshiReminderHit]
    var stats: ShenshiStats?
    var focus: [ShenshiFocusSession]?
    var activities: [ShenshiActivity]?
}

enum ShenshiDate {

    nonisolated(unsafe) static let fractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    nonisolated(unsafe) static let plain: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    static func parse(_ raw: String?) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        return fractional.date(from: raw) ?? plain.date(from: raw)
    }

    static func dayString(from date: Date) -> String {
        dayFormatter.string(from: date)
    }

    static func day(from raw: String?) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        return dayFormatter.date(from: raw)
    }

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()
}
