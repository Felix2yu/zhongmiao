import Foundation

struct QiansiPerson: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var name: String
    var familyName: String?
    var givenName: String?
    var nickname: String?
    var gender: String?
    var birthday: String?
    var birthdayIsLunar: Bool?
    var phone: String?
    var wechat: String?
    var location: String?
    var notes: String?
    var grade: Int?
    var archived: Bool?
    var intimacy: Int?
    var birthdayAnniversaryID: String?
    var stats: QiansiPersonStats?

    enum CodingKeys: String, CodingKey {
        case id, name, nickname, gender, birthday, phone, wechat, location, notes, grade, archived, intimacy, stats
        case familyName = "family_name"
        case givenName = "given_name"
        case birthdayIsLunar = "birthday_is_lunar"
        case birthdayAnniversaryID = "birthday_anniversary_id"
    }
}

struct QiansiPersonStats: Codable, Hashable, Sendable {
    var lastContact: String?
    var meetingCount: Int?
    var avgMeetingGapDays: Int?
    var netFen: Int?

    enum CodingKeys: String, CodingKey {
        case lastContact = "last_contact"
        case meetingCount = "meeting_count"
        case avgMeetingGapDays = "avg_meeting_gap_days"
        case netFen = "net_fen"
    }
}

struct QiansiAnniversary: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var personId: String?
    var title: String
    var date: String
    var isLunar: Bool?
    var repeatYearly: Bool?
    var remindDays: String?
    var createdAt: String?
    var personName: String?
    var nextDate: String?
    var daysUntil: Int?

    enum CodingKeys: String, CodingKey {
        case id, title, date
        case personId = "person_id"
        case isLunar = "is_lunar"
        case repeatYearly = "repeat_yearly"
        case remindDays = "remind_days"
        case createdAt = "created_at"
        case personName = "person_name"
        case nextDate = "next_date"
        case daysUntil = "days_until"
    }

    var remindDayOffsets: [Int] {
        (remindDays ?? "7,3,1,0")
            .split(separator: ",")
            .compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
    }
}

struct QiansiReminder: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var personId: String?
    var refType: String?
    var refId: String?
    var title: String
    var dueAt: String
    var status: String?
    var createdAt: String?
    var completedAt: String?
    var personName: String?

    enum CodingKeys: String, CodingKey {
        case id, title, status
        case personId = "person_id"
        case refType = "ref_type"
        case refId = "ref_id"
        case dueAt = "due_at"
        case createdAt = "created_at"
        case completedAt = "completed_at"
        case personName = "person_name"
    }
}

struct QiansiEvent: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var title: String
    var eventDate: String
    var location: String?
    var summary: String?
    var participants: [QiansiPerson]?
    var typeName: String?
    var typeColor: String?
    var hasGift: Bool?
    var giftAmountFen: Int?
    var billCount: Int?

    enum CodingKeys: String, CodingKey {
        case id, title, location, summary, participants
        case eventDate = "event_date"
        case typeName = "type_name"
        case typeColor = "type_color"
        case hasGift = "has_gift"
        case giftAmountFen = "gift_amount_fen"
        case billCount = "bill_count"
    }
}

struct QiansiStats: Codable, Hashable, Sendable {
    var totalPeople: Int?
    var totalEvents: Int?
    var upcomingDays7: Int?
    var dueToday: Int?
    var lendFen: Int?
    var borrowFen: Int?
    var pendingPromises: Int?

    enum CodingKeys: String, CodingKey {
        case totalPeople = "total_people"
        case totalEvents = "total_events"
        case upcomingDays7 = "upcoming_days7"
        case dueToday = "due_today"
        case lendFen = "lend_fen"
        case borrowFen = "borrow_fen"
        case pendingPromises = "pending_promises"
    }
}

/// 联系人详情时间线的一条记录（约会 / 备忘 / 往来金额 / 纪念日）。
struct QiansiTimelineItem: Codable, Hashable, Sendable, Identifiable {
    var date: String
    var type: String?
    var title: String
    var personId: String?
    var personName: String?
    var gapDays: Int?
    var id: String

    enum CodingKeys: String, CodingKey {
        case date, type, title, id
        case personId = "person_id"
        case personName = "person_name"
        case gapDays = "gap_days"
    }

    var typeTitle: String {
        switch type {
        case "event": "约会"
        case "memo": "备忘"
        case "transaction": "往来"
        case "anniversary": "纪念日"
        default: type ?? "记录"
        }
    }

    var symbol: String {
        switch type {
        case "event": "calendar"
        case "memo": "note.text"
        case "transaction": "yensign.circle"
        case "anniversary": "birthday.cake"
        default: "circle"
        }
    }
}

struct QiansiIntimacy: Codable, Hashable, Sendable {

    struct TrendPoint: Codable, Hashable, Sendable, Identifiable {
        var day: String
        var score: Int

        var id: String { day }
    }

    var currentScore: Int?
    var grade: Int?
    var recentEvents: Int?
    var lastInteraction: String?
    var tags: [String]?
    var trend: [TrendPoint]?

    enum CodingKeys: String, CodingKey {
        case grade, tags, trend
        case currentScore = "current_score"
        case recentEvents = "recent_events"
        case lastInteraction = "last_interaction"
    }
}

struct QiansiIntroPath: Codable, Hashable, Sendable {

    struct Hop: Codable, Hashable, Sendable, Identifiable {
        var id: String
        var name: String
        var edgeTypes: [String]?

        enum CodingKeys: String, CodingKey {
            case id, name
            case edgeTypes = "edge_types"
        }
    }

    var chain: [Hop]?
    var reachesSelf: Bool?
    var broken: Bool?
    var cyclic: Bool?
    var directTypes: [String]?

    enum CodingKeys: String, CodingKey {
        case chain, broken, cyclic
        case reachesSelf = "reaches_self"
        case directTypes = "direct_types"
    }
}

struct QiansiPersonField: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var personId: String?
    var label: String
    var value: String?
    var sortOrder: Int?

    enum CodingKeys: String, CodingKey {
        case id, label, value
        case personId = "person_id"
        case sortOrder = "sort_order"
    }
}

/// 全局搜索的一条结果（联系人 / 约会 / 备忘 / 往来 / 纪念日）。
struct QiansiSearchResult: Codable, Hashable, Sendable, Identifiable {
    var type: String?
    var id: String
    var title: String
    var subtitle: String?
    var date: String?
    var path: String?

    var typeTitle: String {
        switch type {
        case "person": "联系人"
        case "event": "约会"
        case "memo": "备忘"
        case "transaction": "往来"
        case "anniversary": "纪念日"
        default: type ?? "记录"
        }
    }

    var symbol: String {
        switch type {
        case "person": "person.crop.circle"
        case "event": "calendar"
        case "memo": "note.text"
        case "transaction": "yensign.circle"
        case "anniversary": "birthday.cake"
        default: "magnifyingglass"
        }
    }
}

/// 联系人详情页一次性聚合的数据。
struct QiansiPersonDetail: Sendable {
    var timeline: [QiansiTimelineItem]
    var intimacy: QiansiIntimacy?
    var introPath: QiansiIntroPath?
    var introPathError: String?
    var fields: [QiansiPersonField]
}

struct QiansiSnapshot: Codable, Sendable {
    var people: [QiansiPerson]
    var anniversaries: [QiansiAnniversary]
    var reminders: [QiansiReminder]
    var events: [QiansiEvent]
    var stats: QiansiStats?
    var monthly: [QiansiMonthStat]?
    var grades: [QiansiGradeDist]?
    var suggestions: [QiansiSuggestion]?
    var timeline: [QiansiTimelineItem]?
}

/// 月度活跃统计（GET /api/v1/dashboard/by-month）。
struct QiansiMonthStat: Codable, Hashable, Sendable, Identifiable {
    var month: String
    var eventCount: Int
    var memoCount: Int
    var txCount: Int

    var id: String { month }

    enum CodingKeys: String, CodingKey {
        case month
        case eventCount = "event_count"
        case memoCount = "memo_count"
        case txCount = "tx_count"
    }

    var total: Int { eventCount + memoCount + txCount }

    var title: String {
        guard month.count >= 7 else { return month }
        let parts = month.split(separator: "-")
        if parts.count == 2 {
            return "\(parts[1]) 月"
        }
        return month
    }

    var year: String { month.count >= 4 ? String(month.prefix(4)) : "" }
}

/// 关系等级分布（GET /api/v1/dashboard/grade-distribution）。
struct QiansiGradeDist: Codable, Hashable, Sendable, Identifiable {
    var grade: Int
    var count: Int

    var id: Int { grade }
}

/// 一条智能建议（GET /api/v1/dashboard/suggestions）。
struct QiansiSuggestion: Codable, Hashable, Sendable, Identifiable {
    var type: String
    var personId: String?
    var personName: String?
    var message: String

    var id: String { "\(type)|\(personId ?? "")|\(message)" }

    enum CodingKeys: String, CodingKey {
        case type, message
        case personId = "person_id"
        case personName = "person_name"
    }

    var symbol: String {
        switch type {
        case "纪念日临近": "gift"
        case "借款未还": "creditcard"
        case "久未联系": "person.crop.circle.badge.clock"
        default: "lightbulb"
        }
    }
}

struct QiansiAgendaItem: Identifiable, Hashable, Sendable {

    enum Kind: String, Sendable {
        case anniversary
        case event
        case reminder

        var title: String {
            switch self {
            case .anniversary: "生日/纪念日"
            case .event: "约会"
            case .reminder: "提醒"
            }
        }

        var symbol: String {
            switch self {
            case .anniversary: "birthday.cake"
            case .event: "calendar"
            case .reminder: "bell"
            }
        }
    }

    var id: String
    var date: Date
    var title: String
    var subtitle: String
    var kind: Kind
    var reminderID: String?
    var personID: String?
    var daysUntil: Int?

    /// 去掉 `kind:` 前缀的原始 id（后端主键）。
    var rawID: String {
        guard let separator = id.firstIndex(of: ":") else { return id }
        return String(id[id.index(after: separator)...])
    }
}

// MARK: - vCard / 合并 / 见面总览

struct QiansiVCardImportResult: Codable, Sendable {
    var total: Int?
    var imported: Int?
    var skipped: Int?
}

struct QiansiMeetingOverviewRow: Codable, Identifiable, Sendable {
    var personID: String
    var name: String
    var grade: Int?
    var meetingCount: Int
    var lastMeeting: String?
    var daysSince: Int?
    var avgGapDays: Int?

    var id: String { personID }

    enum CodingKeys: String, CodingKey {
        case personID = "person_id"
        case name
        case grade
        case meetingCount = "meeting_count"
        case lastMeeting = "last_meeting"
        case daysSince = "days_since_last"
        case avgGapDays = "avg_gap_days"
    }
}
