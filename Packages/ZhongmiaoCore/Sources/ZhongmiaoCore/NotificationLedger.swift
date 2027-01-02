import Foundation

/// 通知收件箱 + 游标账本。
///
/// 设计要点：
/// 1. **幂等合并**：同一事件重复到达（APNs 重投、传言重放、补发扫描）只入库一次。
/// 2. **游标单调前进**：`since` 只会变大，避免断线重连后反复拉取历史。
/// 3. **容量有界**：超出上限时优先淘汰"已读且最旧"的记录，未读优先保留。
///
/// 纯值类型、无 I/O，便于单元测试。
public struct NotificationLedger: Codable, Sendable {

    public struct MergeResult: Sendable, Equatable {
        /// 真正新增、且尚未投递的条目（按时间升序，便于按序补发）。
        public let inserted: [NotificationItem]
        public let duplicateCount: Int

        public var isEmpty: Bool { inserted.isEmpty }
    }

    public private(set) var items: [NotificationItem]
    /// serviceID → 已同步到的时间点。
    public private(set) var cursors: [String: Date]
    /// 仍在首次回填的通道键。它们拉回来的历史继续静默入库，直到某次不足一页。
    public private(set) var backfilling: Set<String>
    /// 收件箱上限，超出后按策略淘汰。
    public var capacity: Int

    public init(
        items: [NotificationItem] = [],
        cursors: [String: Date] = [:],
        capacity: Int = 500,
        backfilling: Set<String> = []
    ) {
        self.items = items
        self.cursors = cursors
        self.capacity = max(50, capacity)
        self.backfilling = backfilling
    }

    // MARK: - Codable（capacity 兼容旧数据）

    private enum CodingKeys: String, CodingKey {
        case items, cursors, capacity, backfilling
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        items = try container.decodeIfPresent([NotificationItem].self, forKey: .items) ?? []
        cursors = try container.decodeIfPresent([String: Date].self, forKey: .cursors) ?? [:]
        capacity = try container.decodeIfPresent(Int.self, forKey: .capacity) ?? 500
        backfilling = try container.decodeIfPresent(Set<String>.self, forKey: .backfilling) ?? []
    }

    // MARK: - 合并

    /// 合并一批新事件。返回值中的 `inserted` 只包含**首次出现且尚未投递**的条目。
    public mutating func merge(_ incoming: [NotificationItem], now: Date = Date()) -> MergeResult {
        var knownIDs = Set(items.map(\.id))
        var inserted: [NotificationItem] = []
        var duplicates = 0

        // 同一批里也可能自带重复，按时间升序处理保证补发顺序稳定。
        for item in incoming.sorted(by: { $0.createdAt < $1.createdAt }) {
            guard !item.id.isEmpty else { continue }
            if knownIDs.contains(item.id) {
                duplicates += 1
                continue
            }
            knownIDs.insert(item.id)
            var stored = item
            stored.receivedAt = now
            if stored.deliveredAt != nil { stored.deliveredAt = nil }
            items.append(stored)
            inserted.append(stored)
        }

        if !inserted.isEmpty {
            items.sort { $0.createdAt > $1.createdAt }
            trimToCapacity()
        }
        return MergeResult(inserted: inserted, duplicateCount: duplicates)
    }

    /// 页面内桥接通知：命中同一去重键时视为重复，不重复弹窗。
    public mutating func merge(_ item: NotificationItem) -> Bool {
        !merge([item]).inserted.isEmpty
    }

    // MARK: - 投递状态

    /// 标记已投递。返回是否存在该条目。
    @discardableResult
    public mutating func markDelivered(id: String, at date: Date = Date()) -> Bool {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return false }
        items[index].deliveredAt = date
        return true
    }

    /// 尚未投递的条目（断线期间积压），按时间升序。
    public var pendingDelivery: [NotificationItem] {
        items.filter { $0.deliveredAt == nil }.sorted { $0.createdAt < $1.createdAt }
    }

    // MARK: - 已读

    public mutating func markRead(id: String) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].isRead = true
    }

    public mutating func markAllRead(serviceID: String? = nil) {
        for index in items.indices where serviceID == nil || items[index].serviceID == serviceID {
            items[index].isRead = true
        }
    }

    /// 把服务端已读状态落到本地（例如刷新时发现某些消息已在别处读过）。
    ///
    /// 目标按消息 id 或序列 id 匹配（见 `NotificationItem.matchesChuanyanTarget`）。
    /// - Returns: 本次真正从未读翻成已读的条数。
    @discardableResult
    public mutating func markRead(chuanyanTargets: [String], serviceID: String) -> Int {
        guard !chuanyanTargets.isEmpty else { return 0 }
        let targets = Set(chuanyanTargets)
        var changed = 0
        for index in items.indices {
            guard items[index].serviceID == serviceID, !items[index].isRead else { continue }
            guard items[index].matchesChuanyanTarget(targets) else { continue }
            items[index].isRead = true
            changed += 1
        }
        return changed
    }

    public var unreadCount: Int {
        items.filter { !$0.isRead }.count
    }

    public func unreadCount(serviceID: String) -> Int {
        items.filter { !$0.isRead && $0.serviceID == serviceID }.count
    }

    // MARK: - 游标

    public func cursor(for serviceID: String) -> Date? {
        cursors[serviceID]
    }

    /// 该通道是否已经建立过游标。
    ///
    /// 首次同步没有游标，拉回来的是"历史"而不是"断线期间的新事件"；
    /// 调用方据此静默回填，避免第一次配置主题或中继就被几十条通知淹没。
    public func hasCursor(for serviceID: String) -> Bool {
        cursors[serviceID] != nil
    }

    /// 该通道是否仍在首次回填（历史可能分页，尚未拉完）。
    public func isBackfilling(_ serviceID: String) -> Bool {
        backfilling.contains(serviceID)
    }

    /// 标记通道进入或退出首次回填。
    public mutating func setBackfilling(_ serviceID: String, _ value: Bool) {
        if value {
            backfilling.insert(serviceID)
        } else {
            backfilling.remove(serviceID)
        }
    }

    /// 游标只前进不后退；返回是否真的推进。
    @discardableResult
    public mutating func advanceCursor(serviceID: String, to date: Date) -> Bool {
        if let existing = cursors[serviceID], existing >= date { return false }
        cursors[serviceID] = date
        return true
    }

    /// 把游标回拨到服务端给出的时间。
    ///
    /// 只用于纠正“本机时钟曾偏快、把游标推到服务端未来”的通道：回拨后下一轮会
    /// 多拉一段已经见过的历史，按事件键去重不会重复弹；不回拨的话，服务端时间
    /// 落在旧游标之前的新消息会被永久跳过。
    @discardableResult
    public mutating func rewindCursor(serviceID: String, to date: Date) -> Bool {
        guard let existing = cursors[serviceID], existing > date else { return false }
        cursors[serviceID] = date
        return true
    }

    /// 冷启动的拉取起点：有游标用游标，否则回看最近 `lookback`。
    public func fetchSince(serviceID: String, lookback: TimeInterval = 86_400, now: Date = Date()) -> Date {
        cursors[serviceID] ?? now.addingTimeInterval(-lookback)
    }

    // MARK: - 清理

    public mutating func remove(serviceID: String? = nil) {
        guard let serviceID else {
            items.removeAll()
            cursors.removeAll()
            backfilling.removeAll()
            return
        }
        items.removeAll { $0.serviceID == serviceID }
        // 游标键带通道后缀（`serviceID|feed`），不能只删精确匹配的那一个。
        let channelPrefix = "\(serviceID)|"
        cursors = cursors.filter { $0.key != serviceID && !$0.key.hasPrefix(channelPrefix) }
        backfilling = backfilling.filter { $0 != serviceID && !$0.hasPrefix(channelPrefix) }
    }

    /// 删除单条。
    public mutating func remove(id: String) {
        items.removeAll { $0.id == id }
    }

    private mutating func trimToCapacity() {
        guard items.count > capacity else { return }
        var overflow = items.count - capacity
        // 第一轮：淘汰已读的最旧记录。
        var index = items.count - 1
        while overflow > 0, index >= 0 {
            if items[index].isRead {
                items.remove(at: index)
                overflow -= 1
            }
            index -= 1
        }
        // 第二轮：仍然超限时，从最旧开始淘汰未读。
        if overflow > 0 {
            items.removeLast(min(overflow, items.count))
        }
    }
}
