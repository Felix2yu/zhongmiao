import Foundation

/// ntfy 消息的附件。图片类型会作为通知缩略图投递。
public struct NtfyAttachment: Codable, Sendable, Equatable {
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

/// ntfy 的 JSON 消息（`/{topic}/json` 与 `/{topic}/json?poll=1&since=...` 通用）。
///
/// 自托管 ntfy 既支持 SSE 实时流，也支持 `poll=1` 的一次性拉取 ——
/// 后者正是"重连后补发"的可靠通道：没有长连接也不会丢事件。
public struct NtfyMessage: Codable, Sendable, Equatable {
    /// ntfy 的事件名。普通消息与动作事件走同一个流，靠这个字段区分。
    public enum Event {
        /// 普通消息。
        public static let message = "message"
        /// 服务端广播的「已读」事件：别处把某条消息标记为已读，订阅者会收到这条回声。
        public static let messageClear = "message_clear"
        /// 服务端广播的「删除」事件。
        public static let messageDelete = "message_delete"
    }

    public var id: String?
    public var time: Int?
    public var event: String?
    public var topic: String?
    public var message: String?
    public var title: String?
    public var priority: Int?
    public var tags: [String]?
    public var click: String?
    /// 附件（ntfy 的 `attachment`）。图片会作为通知缩略图。
    public var attachment: NtfyAttachment?
    /// 消息的稳定序列 id。服务端用它做更新 / 删除 / 标记已读；
    /// 当它与消息 id 相同时服务端会省略这个字段（普通消息通常如此）。
    public var sequenceID: String?

    private enum CodingKeys: String, CodingKey {
        case id, time, event, topic, message, title, priority, tags, click, attachment
        case sequenceID = "sequence_id"
    }

    public init(
        id: String? = nil,
        time: Int? = nil,
        event: String? = nil,
        topic: String? = nil,
        message: String? = nil,
        title: String? = nil,
        priority: Int? = nil,
        tags: [String]? = nil,
        click: String? = nil,
        attachment: NtfyAttachment? = nil,
        sequenceID: String? = nil
    ) {
        self.id = id
        self.time = time
        self.event = event
        self.topic = topic
        self.message = message
        self.title = title
        self.priority = priority
        self.tags = tags
        self.click = click
        self.attachment = attachment
        self.sequenceID = sequenceID
    }

    /// 事件名；缺省按普通消息处理。
    public var eventName: String { event ?? Event.message }

    /// 是否为服务端广播的「已读」事件。
    public var isClearEvent: Bool { eventName == Event.messageClear }

    /// 是否为服务端广播的「删除」事件。
    public var isDeleteEvent: Bool { eventName == Event.messageDelete }

    /// 动作事件指向的目标消息 id。
    ///
    /// 服务端把「被标记为已读的那条消息的 id」写进动作消息的 `sequence_id`，
    /// 动作消息自己的 `id` 是新生成的、不能拿来当目标。
    public var actionTargetID: String? {
        guard isClearEvent || isDeleteEvent else { return nil }
        let target = sequenceID ?? id
        return (target?.isEmpty == false) ? target : nil
    }

    /// 是否为可投递的真实消息（过滤 open / keepalive / 空内容）。
    public var isDeliverable: Bool {
        guard eventName == Event.message else { return false }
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
            priority: .fromNtfy(priority),
            source: .ntfy,
            ntfyMessageID: id,
            ntfySequenceID: sequenceID,
            ntfyTopic: topic
        )
    }
}

/// 逐行解析 ntfy 的 NDJSON 流，保留未完成的尾部。
public enum NtfyStreamDecoder {

    public static func decode(line: String) -> NtfyMessage? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.hasPrefix("{") else { return nil }
        guard let data = trimmed.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(NtfyMessage.self, from: data)
    }

    /// 从缓冲区中取出完整行并解析，剩余半行留在 `buffer` 里。
    public static func drain(buffer: inout String) -> [NtfyMessage] {
        var messages: [NtfyMessage] = []
        while let newline = buffer.firstIndex(of: "\n") {
            let line = String(buffer[buffer.startIndex..<newline])
            buffer = String(buffer[buffer.index(after: newline)...])
            if let message = decode(line: line) {
                messages.append(message)
            }
        }
        // 防御：单行超长（可能对端不是 NDJSON），丢弃避免内存膨胀。
        if buffer.count > 1_048_576 {
            buffer = ""
        }
        return messages
    }

    /// 把游标时间格式化成 ntfy 的 `since` 参数（unix 秒，向下取整：多拉不漏）。
    public static func sinceParameter(_ date: Date) -> String {
        String(Int(date.timeIntervalSince1970.rounded(.down)))
    }
}
