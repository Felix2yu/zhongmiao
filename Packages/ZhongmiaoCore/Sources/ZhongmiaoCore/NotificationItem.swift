import Foundation

/// 统一的通知条目。来源可以是 APNs、传言、应用自带 JSON 流，或 WebView 内页面调用。
public struct NotificationItem: Codable, Identifiable, Hashable, Sendable {

    public enum Priority: String, Codable, Sendable, CaseIterable {
        /// 静默：仅入收件箱，不打断。
        case passive
        /// 常规提醒。
        case active
        /// 时效性：可突破专注模式（需要 Time Sensitive 权限）。
        case timeSensitive

        /// 映射到传言的 1–5 优先级。
        public static func fromChuanyan(_ value: Int?) -> Priority {
            switch value ?? 3 {
            case ...2: .passive
            case 3: .active
            default: .timeSensitive
            }
        }
    }

    public enum Source: String, Codable, Sendable {
        case apns
        case chuanyan
        case feed
        /// 页面内 `Notification` / `showNotification` 被原生桥接管。
        case web
        /// 断线补发时补偿的历史事件。
        case replay

        /// 旧账本里 ntfy 通道的条目仍然要能解码到传言来源。
        public init(from decoder: any Decoder) throws {
            let container = try decoder.singleValueContainer()
            let raw = try container.decode(String.self)
            if raw == "ntfy" {
                self = .chuanyan
            } else if let value = Source(rawValue: raw) {
                self = value
            } else {
                throw DecodingError.dataCorruptedError(
                    in: container,
                    debugDescription: "未知的通知来源：\(raw)"
                )
            }
        }
    }

    /// 去重键。跨来源、跨重启都必须稳定。
    public var id: String
    /// 归属服务 id，用于筛选与深链。
    public var serviceID: String
    public var title: String
    public var body: String
    /// 事件发生时间（服务端时间优先）。
    public var createdAt: Date
    /// 点击后要打开的页面。
    public var url: URL?
    /// 通知缩略图的远程地址（可选）。投递前由壳层下载并转成本地 JPEG 附件。
    public var iconURL: URL?
    public var priority: Priority
    public var source: Source
    public var isRead: Bool
    /// 本地通知是否已投递；nil 表示尚未投递（断线排队中）。
    public var deliveredAt: Date?
    /// 原生侧首次拿到这条记录的时间。
    public var receivedAt: Date
    /// 传言的消息 id（服务端 `id`）。标记已读、删除时用它和服务器上的消息对上。
    public var chuanyanMessageID: String?
    /// 传言的序列 id（服务端 `sequence_id`）。普通消息通常被服务端省略，此时用消息 id 兜底。
    public var chuanyanSequenceID: String?
    /// 消息所在的传言主题。标记已读的请求要发回这个主题。
    public var chuanyanTopic: String?

    public init(
        id: String,
        serviceID: String,
        title: String,
        body: String,
        createdAt: Date,
        url: URL? = nil,
        iconURL: URL? = nil,
        priority: Priority = .active,
        source: Source = .feed,
        isRead: Bool = false,
        deliveredAt: Date? = nil,
        receivedAt: Date = Date(),
        chuanyanMessageID: String? = nil,
        chuanyanSequenceID: String? = nil,
        chuanyanTopic: String? = nil
    ) {
        self.id = id
        self.serviceID = serviceID
        self.title = title
        self.body = body
        self.createdAt = createdAt
        self.url = url
        self.iconURL = iconURL
        self.priority = priority
        self.source = source
        self.isRead = isRead
        self.deliveredAt = deliveredAt
        self.receivedAt = receivedAt
        self.chuanyanMessageID = chuanyanMessageID
        self.chuanyanSequenceID = chuanyanSequenceID
        self.chuanyanTopic = chuanyanTopic
    }

    /// 是否来自传言（应用通道或独立订阅的 `chuanyan:<topic>`）。
    /// 传言消息正文可能是 Markdown，展示时据此渲染富文本。
    public var isFromChuanyan: Bool {
        source == .chuanyan || serviceID == "chuanyan" || ChuanyanTopic.isStandaloneServiceID(serviceID)
    }

    private enum CodingKeys: String, CodingKey {
        case id, serviceID, title, body, createdAt, url, iconURL, priority, source
        case isRead, deliveredAt, receivedAt
        case chuanyanMessageID, chuanyanSequenceID, chuanyanTopic
        /// 旧账本（ntfy 时代）的字段名，只在解码时兼容读取。
        case legacyMessageID = "ntfyMessageID"
        case legacySequenceID = "ntfySequenceID"
        case legacyTopic = "ntfyTopic"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        serviceID = try container.decode(String.self, forKey: .serviceID)
        title = try container.decode(String.self, forKey: .title)
        body = try container.decode(String.self, forKey: .body)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        url = try container.decodeIfPresent(URL.self, forKey: .url)
        iconURL = try container.decodeIfPresent(URL.self, forKey: .iconURL)
        priority = try container.decodeIfPresent(Priority.self, forKey: .priority) ?? .active
        source = try container.decodeIfPresent(Source.self, forKey: .source) ?? .feed
        isRead = try container.decodeIfPresent(Bool.self, forKey: .isRead) ?? false
        deliveredAt = try container.decodeIfPresent(Date.self, forKey: .deliveredAt)
        receivedAt = try container.decodeIfPresent(Date.self, forKey: .receivedAt) ?? Date()
        chuanyanMessageID = try container.decodeIfPresent(String.self, forKey: .chuanyanMessageID)
            ?? container.decodeIfPresent(String.self, forKey: .legacyMessageID)
        chuanyanSequenceID = try container.decodeIfPresent(String.self, forKey: .chuanyanSequenceID)
            ?? container.decodeIfPresent(String.self, forKey: .legacySequenceID)
        chuanyanTopic = try container.decodeIfPresent(String.self, forKey: .chuanyanTopic)
            ?? container.decodeIfPresent(String.self, forKey: .legacyTopic)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(serviceID, forKey: .serviceID)
        try container.encode(title, forKey: .title)
        try container.encode(body, forKey: .body)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encodeIfPresent(url, forKey: .url)
        try container.encodeIfPresent(iconURL, forKey: .iconURL)
        try container.encode(priority, forKey: .priority)
        try container.encode(source, forKey: .source)
        try container.encode(isRead, forKey: .isRead)
        try container.encodeIfPresent(deliveredAt, forKey: .deliveredAt)
        try container.encode(receivedAt, forKey: .receivedAt)
        try container.encodeIfPresent(chuanyanMessageID, forKey: .chuanyanMessageID)
        try container.encodeIfPresent(chuanyanSequenceID, forKey: .chuanyanSequenceID)
        try container.encodeIfPresent(chuanyanTopic, forKey: .chuanyanTopic)
    }

    /// 是否命中服务端「已读」目标。
    ///
    /// 服务端用消息 id 或序列 id 寻址目标消息；普通消息的 `sequence_id` 与消息 id 相同、
    /// 在 JSON 里被省略，所以两个都要认。
    public func matchesChuanyanTarget(_ targets: Set<String>) -> Bool {
        if let messageID = chuanyanMessageID, targets.contains(messageID) { return true }
        if let sequenceID = chuanyanSequenceID, targets.contains(sequenceID) { return true }
        return false
    }

    /// 标记已读、删除请求要用的目标 id：优先消息 id，其次序列 id。
    public var chuanyanTargetID: String? {
        ChuanyanActionID.targetID(sequenceID: chuanyanSequenceID, messageID: chuanyanMessageID)
    }

    /// 传言通知点击后要定位的原生主题与消息。
    public var chuanyanNativeTarget: NativeTarget? {
        guard source == .chuanyan,
              let topic = ChuanyanTopic.normalized(chuanyanTopic ?? "")
        else { return nil }
        if let messageID = chuanyanMessageID, !messageID.isEmpty {
            return NativeTarget(kind: "chuanyan-message", identifier: "\(topic)/\(messageID)")
        }
        return NativeTarget(kind: "chuanyan-topic", identifier: topic)
    }

    /// 生成稳定去重键：优先使用服务端事件 id，否则用内容指纹。
    ///
    /// 注意：**不能用 `String.hashValue`**——Swift 的哈希随机化会让同一内容在
    /// 不同进程得到不同值，进程重启后去重就会失效，导致历史通知被重复弹窗。
    /// 这里改用 FNV-1a（跨进程稳定）。
    public static func makeID(serviceID: String, eventID: String?, title: String, body: String, createdAt: Date) -> String {
        if let eventID, !eventID.isEmpty {
            return "\(serviceID)#\(eventID)"
        }
        let stamp = Int(createdAt.timeIntervalSince1970)
        let fingerprint = stableHash("\(title)\u{1F}\(body)")
        return "\(serviceID)#\(stamp)#\(fingerprint)"
    }

    /// FNV-1a 64 位，跨进程稳定。
    static func stableHash(_ value: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in value.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return String(hash, radix: 16)
    }
}
