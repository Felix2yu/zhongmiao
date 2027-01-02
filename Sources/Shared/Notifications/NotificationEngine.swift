import Foundation
import ZhongmiaoCore

/// 一次同步要处理的目标（由主线程根据设置组装，交给 actor 执行）。
struct SyncTarget: Sendable, Hashable {
    var serviceID: String
    var serviceName: String
    var baseURL: URL
    var feedPath: String?
    var chuanyanTopic: String?
    var chuanyanBaseURL: URL?
    /// 传言访问令牌（中枢接口必需）。
    var chuanyanToken: String
    var relayURL: URL?
    var relaySecret: String
}

struct SyncReport: Sendable {
    var isOnline = true
    var fetched = 0
    /// 新增且会投递的条数。
    var inserted = 0
    /// 首次同步时静默回填的历史条数：进收件箱，但不弹系统通知。
    var backfilled = 0
    var delivered = 0
    /// 服务端已读状态落到本地的条数。
    var readSynced = 0
    var failures: [String: String] = [:]
    var skippedForPermission = false
    var finishedAt = Date()

    var failureSummary: String? {
        guard !failures.isEmpty else { return nil }
        return failures.map { "\($0.key)：\($0.value)" }.joined(separator: "；")
    }

    var summaryText: String {
        if !isOnline {
            let pending = inserted > 0 ? "" : "（离线，\(delivered) 条已投递）"
            return "当前离线，恢复网络后自动补发\(pending)"
        }
        if fetched == 0 && inserted == 0 && backfilled == 0 && delivered == 0 && readSynced == 0 && failures.isEmpty {
            return "已同步，没有新通知"
        }
        var parts: [String] = []
        if inserted > 0 { parts.append("新增 \(inserted) 条") }
        if backfilled > 0 { parts.append("回填 \(backfilled) 条历史") }
        if delivered > 0 { parts.append("投递 \(delivered) 条") }
        if readSynced > 0 { parts.append("已读同步 \(readSynced) 条") }
        if let failureSummary { parts.append("失败：\(failureSummary)") }
        if skippedForPermission { parts.append("未授权通知，已暂存") }
        return parts.isEmpty ? "已同步" : parts.joined(separator: " · ")
    }
}

/// 通知引擎：拉取、去重、入库、投递、补发都收敛在这里。
///
/// 所有可变状态都在 actor 内，磁盘写入串行进行，避免并发同步把账本写乱。
actor NotificationEngine {

    private let store: NotificationDiskStore
    private let scheduler: NotificationScheduler
    private let feeds: FeedClients
    private var ledger: NotificationLedger
    private(set) var lastSyncAt: Date?

    init(
        store: NotificationDiskStore = .standard(),
        scheduler: NotificationScheduler,
        feeds: FeedClients = FeedClients(),
        capacity: Int = 500
    ) {
        self.store = store
        self.scheduler = scheduler
        self.feeds = feeds
        var loaded = store.load()
        loaded.capacity = max(50, capacity)
        self.ledger = loaded
        self.lastSyncAt = nil
    }

    // MARK: - 读取

    func snapshot(isSyncing: Bool = false) -> NotificationSnapshot {
        .make(from: ledger, lastSyncAt: lastSyncAt, isSyncing: isSyncing)
    }

    func pendingCount() -> Int {
        ledger.pendingDelivery.count
    }

    /// 传言通道当前游标（Unix 秒），没有游标时返回 nil。
    /// 后台长轮询链把它作为 `wait` 的 `since_time`，与正常同步共用同一个游标。
    func chuanyanCursorSeconds(serviceID: String) -> Int? {
        guard let cursor = ledger.cursor(for: "\(serviceID)|chuanyan") else { return nil }
        return Int(cursor.timeIntervalSince1970.rounded(.down))
    }

    func storageDescription() -> String {
        store.sizeDescription
    }

    func setCapacity(_ capacity: Int) {
        ledger.capacity = max(50, capacity)
        store.save(ledger)
    }

    // MARK: - 同步

    func sync(targets: [SyncTarget], isOnline: Bool, lookbackHours: Int) async -> (report: SyncReport, snapshot: NotificationSnapshot) {
        var report = SyncReport()
        report.isOnline = isOnline

        var names: [String: String] = [:]
        for target in targets { names[target.serviceID] = target.serviceName }

        let lookback = TimeInterval(max(1, lookbackHours)) * 3600
        let now = Date()

        if isOnline {
            // 先把每个目标要用的 since / 是否首次同步读出来。这些是 actor 状态，
            // 必须在并发之前取好；网络请求本身不碰账本。
            let plans = targets.map { plannedTarget(for: $0, lookback: lookback, now: now) }
            // 网络请求并发：串行时一个卡住的服务会把后面所有服务拖住，
            // 后台刷新的时间片根本不够。合并与写账本仍在下面串行进行。
            let results = await Self.fetchAll(plans, feeds: feeds)
            for result in results {
                let target = result.plan.target
                for (key, value) in result.failures {
                    report.failures[key] = value
                }

                // 1) 应用自带的 JSON 通知流
                if let items = result.feed, let since = result.plan.feedSince {
                    report.fetched += items.count
                    mergeAndTrack(items, firstSync: result.plan.feedIsFirst, now: now, report: &report)
                    if result.plan.feedIsFirst {
                        // 首次回填可能跨多页：满页就保持静默，下一轮接着拉。
                        ledger.setBackfilling("\(target.serviceID)|feed", result.feedMayHaveMore)
                    }
                    advanceCursor(
                        key: "\(target.serviceID)|feed",
                        newestAt: items.map(\.createdAt).max(),
                        since: since,
                        now: now
                    )
                }

                // 2) 传言主题（按游标时间 since_time 补拉，天然支持断线补发）
                if let poll = result.chuanyan, let since = result.plan.chuanyanSince {
                    report.fetched += poll.items.count
                    mergeAndTrack(poll.items, firstSync: result.plan.chuanyanIsFirst, now: now, report: &report)
                    // 别处已读的消息，这里也标成已读。
                    report.readSynced += ledger.markRead(
                        chuanyanTargets: poll.clearedTargets,
                        serviceID: target.serviceID
                    )
                    // 游标按服务端时间推进：本机时钟偏快时若用本地 now，
                    // 会把此后按服务端时间落在游标之前的消息永久跳过。
                    // 之前已经被推快的旧游标也要拉回服务端时间，否则新消息永远落在窗口外。
                    if let serverNow = poll.serverNow {
                        ledger.rewindCursor(serviceID: "\(target.serviceID)|chuanyan", to: serverNow)
                    }
                    advanceCursor(
                        key: "\(target.serviceID)|chuanyan",
                        newestAt: poll.newestAt,
                        since: since,
                        now: poll.serverNow ?? now
                    )
                }

                // 3) 推送中继历史（APNs 漏收的兜底）
                if let items = result.relay, let since = result.plan.relaySince {
                    report.fetched += items.count
                    mergeAndTrack(items, firstSync: result.plan.relayIsFirst, now: now, report: &report)
                    if result.plan.relayIsFirst {
                        ledger.setBackfilling("\(target.serviceID)|relay", result.relayMayHaveMore)
                    }
                    advanceCursor(
                        key: "\(target.serviceID)|relay",
                        newestAt: items.map(\.createdAt).max(),
                        since: since,
                        now: now
                    )
                }
            }
        }

        let outcome = await deliverPendingInternal(serviceNames: names)
        report.delivered = outcome.delivered
        report.skippedForPermission = outcome.skippedForPermission
        if let failure = outcome.failureMessage {
            report.failures["本地通知"] = failure
        }

        lastSyncAt = Date()
        report.finishedAt = lastSyncAt ?? Date()
        store.save(ledger)
        await scheduler.setBadge(ledger.unreadCount)
        return (report, snapshot())
    }

    /// 只补发积压（不发起网络请求）。用于恢复前台、重连等场景。
    func flushPending(serviceNames: [String: String]) async -> Int {
        let outcome = await deliverPendingInternal(serviceNames: serviceNames)
        store.save(ledger)
        return outcome.delivered
    }

    private struct DeliveryOutcome {
        var delivered = 0
        var skippedForPermission = false
        var failureMessage: String?
    }

    private func deliverPendingInternal(serviceNames: [String: String]) async -> DeliveryOutcome {
        var outcome = DeliveryOutcome()
        let pending = ledger.pendingDelivery
        guard !pending.isEmpty else { return outcome }

        guard await scheduler.isDeliveryAllowed() else {
            // 没授权就保留在账本里，等用户开启后一次性补发，绝不丢。
            outcome.skippedForPermission = true
            return outcome
        }

        let result = await scheduler.deliver(pending, serviceNames: serviceNames)
        for id in result.deliveredIDs {
            ledger.markDelivered(id: id)
        }
        outcome.delivered = result.deliveredIDs.count
        if result.failed > 0 {
            outcome.failureMessage = "\(result.failed) 条投递失败"
        }
        return outcome
    }

    // MARK: - 页面内通知

    /// WebView 内 `new Notification()` / `showNotification()` 被桥接后进入这里。
    /// 与远端事件共用同一套去重键，重复点击不会重复弹窗。
    func ingest(_ item: NotificationItem, serviceName: String) async -> NotificationSnapshot {
        let result = ledger.merge([item])
        guard !result.inserted.isEmpty else { return snapshot() }

        if await scheduler.isDeliveryAllowed() {
            let outcome = await scheduler.deliver(result.inserted, serviceNames: [item.serviceID: serviceName])
            for id in outcome.deliveredIDs { ledger.markDelivered(id: id) }
        }
        store.save(ledger)
        await scheduler.setBadge(ledger.unreadCount)
        return snapshot()
    }

    // MARK: - 变更

    func markRead(id: String) async -> NotificationSnapshot {
        ledger.markRead(id: id)
        store.save(ledger)
        await scheduler.setBadge(ledger.unreadCount)
        return snapshot()
    }

    func markAllRead(serviceID: String?) async -> NotificationSnapshot {
        ledger.markAllRead(serviceID: serviceID)
        store.save(ledger)
        // 按服务筛选时只清掉该服务的未读，角标仍要反映其他来源的未读数。
        await scheduler.setBadge(ledger.unreadCount)
        return snapshot()
    }

    func remove(id: String) async -> NotificationSnapshot {
        ledger.remove(id: id)
        store.save(ledger)
        await scheduler.setBadge(ledger.unreadCount)
        return snapshot()
    }

    /// 清空收件箱。账本里只有通用通知；系统通知中心里只移除消息类别，
    /// 演出提醒与原生接入提醒不受影响。
    func clearInbox() async -> NotificationSnapshot {
        ledger.remove()
        store.save(ledger)
        await scheduler.clearDelivered()
        await scheduler.setBadge(0)
        return snapshot()
    }

    // MARK: - 并发拉取

    /// 一个目标展开后的请求计划。`since` 与"是否首次同步"都在 actor 内读好，
    /// 交给并发任务时不再访问账本。
    private struct PlannedTarget: Sendable {
        let target: SyncTarget
        let feedPath: String?
        let feedSince: Date?
        let feedIsFirst: Bool
        let chuanyanTopic: String?
        let chuanyanSince: Date?
        let chuanyanIsFirst: Bool
        let relaySince: Date?
        let relayIsFirst: Bool
    }

    /// 一个目标并发拉取的结果。失败的通道为空，错误描述放在 `failures` 里。
    private struct TargetFetch: Sendable {
        let plan: PlannedTarget
        var feed: [NotificationItem]?
        var chuanyan: FeedClients.ChuanyanPollResult?
        var relay: [NotificationItem]?
        /// 返回满页说明可能还有下一页，首次回填要继续保持静默。
        var feedMayHaveMore = false
        var relayMayHaveMore = false
        var failures: [String: String] = [:]
    }

    private func plannedTarget(
        for target: SyncTarget,
        lookback: TimeInterval,
        now: Date
    ) -> PlannedTarget {
        let feedPath = target.feedPath?.trimmingCharacters(in: .whitespacesAndNewlines)
        let topic = target.chuanyanTopic?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasFeed = !(feedPath ?? "").isEmpty
        let hasTopic = !(topic ?? "").isEmpty

        let feedKey = "\(target.serviceID)|feed"
        let chuanyanKey = "\(target.serviceID)|chuanyan"
        let relayKey = "\(target.serviceID)|relay"

        return PlannedTarget(
            target: target,
            feedPath: hasFeed ? feedPath : nil,
            feedSince: hasFeed ? ledger.fetchSince(serviceID: feedKey, lookback: lookback, now: now) : nil,
            feedIsFirst: hasFeed && (ledger.isBackfilling(feedKey) || !ledger.hasCursor(for: feedKey)),
            chuanyanTopic: hasTopic ? topic : nil,
            chuanyanSince: hasTopic
                ? ledger.fetchSince(serviceID: chuanyanKey, lookback: lookback, now: now)
                : nil,
            chuanyanIsFirst: hasTopic && !ledger.hasCursor(for: chuanyanKey),
            relaySince: target.relayURL != nil ? ledger.fetchSince(serviceID: relayKey, lookback: lookback, now: now) : nil,
            relayIsFirst: target.relayURL != nil
                && (ledger.isBackfilling(relayKey) || !ledger.hasCursor(for: relayKey))
        )
    }

    /// 并发拉取所有目标。单个通道失败只记入 `failures`，不影响其它通道。
    private nonisolated static func fetchAll(
        _ plans: [PlannedTarget],
        feeds: FeedClients
    ) async -> [TargetFetch] {
        guard !plans.isEmpty else { return [] }
        return await withTaskGroup(of: TargetFetch.self) { group in
            for plan in plans {
                group.addTask { await fetch(plan, feeds: feeds) }
            }
            var results: [TargetFetch] = []
            results.reserveCapacity(plans.count)
            for await result in group {
                results.append(result)
            }
            return results
        }
    }

    private nonisolated static func fetch(_ plan: PlannedTarget, feeds: FeedClients) async -> TargetFetch {
        var result = TargetFetch(plan: plan)

        if let path = plan.feedPath, let since = plan.feedSince {
            do {
                let items = try await feeds.fetchFeed(
                    base: plan.target.baseURL,
                    path: path,
                    serviceID: plan.target.serviceID,
                    since: since
                )
                result.feed = items
                result.feedMayHaveMore = items.count >= FeedClients.feedPageSize
            } catch {
                result.failures["\(plan.target.serviceName) 通知流"] = describe(error)
            }
        }

        if let topic = plan.chuanyanTopic,
           let since = plan.chuanyanSince,
           let base = plan.target.chuanyanBaseURL {
            do {
                result.chuanyan = try await feeds.fetchChuanyan(
                    base: base,
                    topic: topic,
                    serviceID: plan.target.serviceID,
                    since: since,
                    token: plan.target.chuanyanToken
                )
            } catch {
                result.failures["\(plan.target.serviceName) 传言"] = describe(error)
            }
        }

        if let relay = plan.target.relayURL, let since = plan.relaySince {
            do {
                let items = try await feeds.fetchRelayEvents(
                    relay: relay,
                    secret: plan.target.relaySecret,
                    serviceID: plan.target.serviceID,
                    since: since
                )
                result.relay = items
                result.relayMayHaveMore = items.count >= FeedClients.relayPageSize
            } catch {
                result.failures["\(plan.target.serviceName) 中继"] = describe(error)
            }
        }

        return result
    }

    /// 合并一批条目，并决定是否投递。
    ///
    /// 首次同步（该通道还没有游标）拉回来的是历史：静默回填——仍然进收件箱，
    /// 但不弹系统通知。断线补发不受影响，照常投递。
    private func mergeAndTrack(
        _ items: [NotificationItem],
        firstSync: Bool,
        now: Date,
        report: inout SyncReport
    ) {
        let merged = ledger.merge(items, now: now)
        guard !merged.inserted.isEmpty else { return }
        if firstSync {
            for item in merged.inserted {
                ledger.markDelivered(id: item.id, at: now)
            }
            report.backfilled += merged.inserted.count
        } else {
            report.inserted += merged.inserted.count
        }
    }

    // MARK: - 内部

    /// 游标推进：取本批最新事件时间与请求起点中较大者，绝不超过当前时间。
    ///
    /// 传言通道传的是「本批消息的最新时间」——即使没有可投递消息，
    /// 游标同样要往前走，否则每次同步都会把同一段历史重复拉回来。
    private func advanceCursor(key: String, newestAt: Date?, since: Date, now: Date) {
        let candidate = min(max(newestAt ?? now, since.addingTimeInterval(1)), now)
        ledger.advanceCursor(serviceID: key, to: candidate)
    }

    private nonisolated static func describe(_ error: any Error) -> String {
        if let failure = error as? FeedClients.HTTPFailure {
            return failure.description
        }
        if let urlError = error as? URLError {
            return HealthClassifier.classify(
                errorCode: urlError.errorCode,
                description: urlError.localizedDescription
            ).title
        }
        return error.localizedDescription
    }
}
