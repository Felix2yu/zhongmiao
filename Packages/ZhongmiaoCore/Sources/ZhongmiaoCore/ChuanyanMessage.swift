import Foundation

/// 传言消息的附件。图片类型会作为通知缩略图投递。
public struct ChuanyanAttachment: Codable, Sendable, Equatable {
    public var name: String?
    public var type: String?
    public var size: Int?
    public var expires: Int?
    public var url: String?

    public init(
        name: String? = nil,
        type: String? = nil,
        size: Int? = nil,
        expires: Int? = nil,
        url: String? = nil
    ) {
        self.name = name
        self.type = type
        self.size = size
        self.expires = expires
        self.url = url
    }

    /// 只把图片挂到通知上。音频 / 视频附件通知横幅也展示不出来，没必要下载。
    /// `type` 缺失时先按图片尝试，最终仍由 ImageIO 解码把关。
    var isImage: Bool {
        guard let type, !type.isEmpty else { return true }
        return type.lowercased().hasPrefix("image/")
    }
}

/// 传言的 `messageView`（`/api/v1/hub/topics/{topic}/messages`、搜索与发布响应通用）。
///
/// 字段与服务端 `internal/server/admin.go` 的 `messageView` 对齐：可选字段在 JSON 里
/// 常被省略（`sequence_id` 与 id 相同时、`click`/`icon`/`attachment` 为空时），
/// 所以除 `id` 外全部按可选解码。
public struct ChuanyanMessage: Codable, Sendable, Equatable, Identifiable {
    /// 消息 id：字母数字，最长 64 位。管理与批量接口都用它寻址。
    public var id: String
    /// 主题名。
    public var topic: String?
    public var title: String?
    public var message: String?
    /// 1–5 级优先级，与服务端 `priority` 一致。
    public var priority: Int?
    public var tags: [String]?
    public var click: String?
    public var icon: String?
    /// 附件（传言的 `attachment`）。图片会作为通知缩略图。
    public var attachment: ChuanyanAttachment?
    public var kind: String?
    public var contentType: String?
    /// 消息时间（Unix 秒）。
    public var time: Int?
    /// 服务端已读状态。旧版本消息或发布响应里可能省略，按未读处理。
    public var read: Bool?
    public var pinned: Bool?
    public var archived: Bool?
    /// 状态槽位的稳定序列 id；普通消息与 id 相同且被服务端省略。
    public var sequenceID: String?
    /// 主题内自增序号，用于分页续拉（响应的 `next`）。
    public var cursor: Int?

    private enum CodingKeys: String, CodingKey {
        case id, topic, title, message, priority, tags, click, icon, attachment, kind
        case contentType = "content_type"
        case time, read, pinned, archived, cursor
        case sequenceID = "sequence_id"
    }

    public init(
        id: String,
        topic: String? = nil,
        title: String? = nil,
        message: String? = nil,
        priority: Int? = nil,
        tags: [String]? = nil,
        click: String? = nil,
        icon: String? = nil,
        attachment: ChuanyanAttachment? = nil,
        kind: String? = nil,
        contentType: String? = nil,
        time: Int? = nil,
        read: Bool? = nil,
        pinned: Bool? = nil,
        archived: Bool? = nil,
        sequenceID: String? = nil,
        cursor: Int? = nil
    ) {
        self.id = id
        self.topic = topic
        self.title = title
        self.message = message
        self.priority = priority
        self.tags = tags
        self.click = click
        self.icon = icon
        self.attachment = attachment
        self.kind = kind
        self.contentType = contentType
        self.time = time
        self.read = read
        self.pinned = pinned
        self.archived = archived
        self.sequenceID = sequenceID
        self.cursor = cursor
    }

    /// 是否已读；服务端省略该字段时按未读处理。
    public var isRead: Bool { read ?? false }

    /// 是否为可投递的真实消息（过滤既无标题又无正文的空消息）。
    public var isDeliverable: Bool {
        let hasBody = !(message ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasTitle = !(title ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return hasBody || hasTitle
    }

    public func notificationItem(serviceID: String, fallbackURL: URL? = nil) -> NotificationItem? {
        guard isDeliverable else { return nil }
        let rawTime = time.map { Date(timeIntervalSince1970: TimeInterval($0)) } ?? Date()
        let resolvedTitle = (title?.isEmpty == false ? title! : (topic ?? "通知"))
        let resolvedBody = message ?? ""
        // `click` 可能是绝对地址，也可能只是站内路径。相对路径必须用 base 补齐，
        // 否则点通知时 URLRequest 拿不到 scheme，页面打不开。
        let rawClick = click?.trimmingCharacters(in: .whitespacesAndNewlines)
        let link: URL? = (rawClick ?? "").isEmpty
            ? nil
            : NotificationLink.resolve(rawClick, base: fallbackURL)
        let icon: URL? = {
            guard let attachment, attachment.isImage else { return nil }
            return NotificationLink.resolve(attachment.url, base: fallbackURL)
        }()
        let identifier = NotificationItem.makeID(
            serviceID: serviceID,
            eventID: id,
            title: resolvedTitle,
            body: resolvedBody,
            createdAt: rawTime
        )
        return NotificationItem(
            id: identifier,
            serviceID: serviceID,
            title: resolvedTitle,
            body: resolvedBody,
            createdAt: rawTime,
            url: link,
            iconURL: icon,
            priority: .fromChuanyan(priority),
            source: .chuanyan,
            isRead: isRead,
            chuanyanMessageID: id,
            chuanyanSequenceID: sequenceID,
            chuanyanTopic: topic
        )
    }
}

/// 一页中枢消息（`GET /api/v1/hub/topics/{topic}/messages` 的 `data`）。
public struct ChuanyanMessagePage: Codable, Sendable, Equatable {
    public var messages: [ChuanyanMessage]
    /// 本页最后一条消息的序号；下一页把它作为 `after` 传入。
    public var next: Int?
    /// 响应生成时的服务端 Unix 秒（`server_time`）。游标按服务端时钟推进，
    /// 避免本机时钟偏快时把新消息的 `time` 截在 `since_time` 之外。
    public var serverTime: Int?

    public init(messages: [ChuanyanMessage], next: Int? = nil, serverTime: Int? = nil) {
        self.messages = messages
        self.next = next
        self.serverTime = serverTime
    }

    private enum CodingKeys: String, CodingKey {
        case messages, next
        case serverTime = "server_time"
    }
}

/// 传言主题列表项（`GET /api/v1/hub/topics` 的 `data.topics[]`，只取消费端关心的字段）。
public struct ChuanyanTopicInfo: Codable, Sendable, Equatable, Identifiable {
    public var name: String
    public var displayName: String?
    public var description: String?
    public var messageCount: Int?
    public var unreadCount: Int?
    public var lastMessageAt: Int?

    public var id: String { name }

    private enum CodingKeys: String, CodingKey {
        case name, description
        case displayName = "display_name"
        case messageCount = "message_count"
        case unreadCount = "unread_count"
        case lastMessageAt = "last_message_at"
    }

    public init(
        name: String,
        displayName: String? = nil,
        description: String? = nil,
        messageCount: Int? = nil,
        unreadCount: Int? = nil,
        lastMessageAt: Int? = nil
    ) {
        self.name = name
        self.displayName = displayName
        self.description = description
        self.messageCount = messageCount
        self.unreadCount = unreadCount
        self.lastMessageAt = lastMessageAt
    }
}

/// 把游标时间格式化成传言的 `since_time` 参数（Unix 秒，向下取整：多拉不漏）。
public enum ChuanyanTime {
    public static func sinceParameter(_ date: Date) -> String {
        String(Int(date.timeIntervalSince1970.rounded(.down)))
    }
}
