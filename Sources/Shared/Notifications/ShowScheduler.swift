import Foundation
import UserNotifications
import ZhongmiaoCore

/// 演出的本地提醒排程。
///
/// 这是**唯一可靠**的演出提醒通道：灵动岛窗口再宽也只有 8 小时、且何时开启不由我们决定，
/// 本地通知则能在 App 已被杀掉的情况下到点投递。所以它必须先做，岛只是增强。
///
/// 排程用 `UNCalendarNotificationTrigger`，按开演时间倒推提前量，
/// 与系统日历的提醒是同一套机制，因此同样不怕重启、不怕杀进程。
final class ShowScheduler: @unchecked Sendable {

    /// 一次排程的可观测结果。封面相关字段用于区分「后端没给地址」与「下载失败」。
    struct SyncOutcome: Sendable {
        /// 本次新排 / 重建的提醒条数。
        var scheduled = 0
        /// 这些提醒里带封面地址的条数。
        var coversRequested = 0
        /// 封面成功下载并转码的条数。
        var coversReady = 0
        /// 有封面地址但准备失败的条数（下载、转码或附件初始化）。
        var coversFailed = 0
    }

    static let categoryIdentifier = "im.yufei.zhongmiao.show"
    /// 「盯场」：拉开演前的灵动岛。
    ///
    /// 必须带 `.foreground`——只有把 App 拉到前台才有机会执行开岛代码；
    /// 不带的话系统在后台直接吞掉，什么都不会发生。
    static let watchActionIdentifier = "im.yufei.zhongmiao.show.watch"
    static let openActionIdentifier = "im.yufei.zhongmiao.show.open"

    private let center: UNUserNotificationCenter
    private let thumbnails: ThumbnailStore

    init(
        center: UNUserNotificationCenter = .current(),
        thumbnails: ThumbnailStore = .shared
    ) {
        self.center = center
        self.thumbnails = thumbnails
    }

    /// 通知标识符。加 `show.` 前缀是为了与消息通知的 id 空间分开，便于批量清理。
    static func identifier(for showID: String) -> String {
        "show.\(showID)"
    }

    @MainActor
    func registerCategories() {
        let watch = UNNotificationAction(
            identifier: Self.watchActionIdentifier,
            title: "盯场",
            options: [.foreground]
        )
        let open = UNNotificationAction(
            identifier: Self.openActionIdentifier,
            title: "查看详情",
            options: [.foreground]
        )
        let category = UNNotificationCategory(
            identifier: Self.categoryIdentifier,
            actions: [watch, open],
            intentIdentifiers: [],
            options: []
        )
        NotificationCategoryRegistry.register(category, center: center)
    }

    // MARK: - 排程

    /// 把缓存里的演出同步成系统排程。
    ///
    /// 幂等：同一场演出始终用同一个标识符，重复排只是覆盖，不会堆出多条。
    /// 已过期（`reminderDate` 为 nil）的场次不排——给三小时前开演的演出补一条提醒毫无意义。
    ///
    /// - Returns: 本次排程的结果，包含封面准备情况。
    @discardableResult
    func sync(_ shows: [Show], lead: TimeInterval, now: Date = .now) async -> SyncOutcome {
        var outcome = SyncOutcome()
        let pending = await center.pendingNotificationRequests()
        let existing = Set(pending.map(\.identifier).filter { $0.hasPrefix("show.") })
        let pendingByID = Dictionary(
            pending.map { ($0.identifier, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        struct PendingItem {
            let show: Show
            let identifier: String
            let date: Date
        }

        var wanted: Set<String> = []
        var items: [PendingItem] = []

        for show in shows {
            guard let date = show.reminderDate(lead: lead, now: now) else { continue }
            let identifier = Self.identifier(for: show.id)
            wanted.insert(identifier)

            // 已排过程序的场次不重复添加；只有一种例外：这版开始带封面，
            // 而系统里的旧请求还没有附件——重建一次把它补上。
            if let scheduled = pendingByID[identifier],
               !scheduled.content.attachments.isEmpty || show.coverURL == nil {
                continue
            }
            items.append(PendingItem(show: show, identifier: identifier, date: date))
        }

        // 未授权时排程仍保留（用户之后打开权限即可生效），但不必先下载封面——
        // 授权后的下一次 sync 会发现旧请求没有附件并自动补齐。
        let authorization = await center.notificationSettings().authorizationStatus
        let canAttachCover = authorization == .authorized || authorization == .provisional

        outcome.coversRequested = items.filter { $0.show.coverURL != nil }.count

        // 封面下载并发进行：串行会让几十场演出把刷新拖成好几秒。
        var covers: [String: URL] = [:]
        if canAttachCover {
            await withTaskGroup(of: (String, URL?).self) { group in
                for item in items {
                    guard let cover = item.show.coverURL else { continue }
                    group.addTask {
                        (item.show.id, await self.thumbnails.attachmentCopy(for: cover, namespace: .shows))
                    }
                }
                for await (showID, fileURL) in group {
                    if let fileURL {
                        covers[showID] = fileURL
                    }
                }
            }
        }
        outcome.coversReady = covers.count
        // 未授权时不算失败：授权后的下一次 sync 会补齐附件。
        outcome.coversFailed = canAttachCover ? outcome.coversRequested - covers.count : 0

        var added = 0
        for item in items {
            do {
                try await center.add(
                    request(
                        for: item.show,
                        identifier: item.identifier,
                        date: item.date,
                        coverURL: covers[item.show.id]
                    )
                )
                added += 1
            } catch {
                // 单条失败不影响其余场次：少一条提醒好过全部排不上。
            }
        }

        // 演出被取消、或已从缓存清掉的，撤掉排程——否则会提醒一场不存在的演出。
        let stale = existing.subtracting(wanted)
        if !stale.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: Array(stale))
        }

        await thumbnails.pruneIfNeeded()
        outcome.scheduled = added
        return outcome
    }

    /// 撤掉全部演出提醒（总开关关闭时）。
    func cancelAll() async {
        let pending = await center.pendingNotificationRequests()
        let mine = pending.map(\.identifier).filter { $0.hasPrefix("show.") }
        guard !mine.isEmpty else { return }
        center.removePendingNotificationRequests(withIdentifiers: mine)
    }

    // MARK: - 内容

    private func request(
        for show: Show,
        identifier: String,
        date: Date,
        coverURL: URL?
    ) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = "《\(show.name)》\(Self.clock(show.startsAt))开演"
        content.body = [show.venue, show.seat]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
        if content.body.isEmpty {
            content.body = "还有 \(Self.hours(lead: show.startsAt.timeIntervalSince(date)))"
        }
        content.subtitle = "距开演 \(Self.hours(lead: show.startsAt.timeIntervalSince(date)))"
        content.categoryIdentifier = Self.categoryIdentifier
        content.sound = .default
        // 写成 `.active` 而不是 `.timeSensitive`：后者需要付费会员才有的
        // Time Sensitive 能力，免费档会被静默降级，写了也穿透不了专注模式。
        // 到点必达靠的是本地通知本身（App 被杀也投递），不依赖中断级别。
        content.interruptionLevel = .active
        content.userInfo = [
            "showID": show.id,
            "url": show.url?.absoluteString ?? ""
        ]
        // 封面是可选附件：初始化失败（文件损坏、格式不支持）时宁可没有图，
        // 也不能让整条提醒排不进去。
        if let coverURL {
            do {
                content.attachments = [
                    try UNNotificationAttachment(
                        identifier: "cover",
                        url: coverURL,
                        options: nil
                    )
                ]
            } catch {
                // 封面是可选附件：初始化失败时宁可没有图，也不能让整条提醒排不进去。
                NSLog(
                    "[ZMShow] 封面附件创建失败 %@：%@",
                    show.id,
                    error.localizedDescription
                )
                content.attachments = []
            }
        }

        let components = Calendar.current.dateComponents(
            [.year, .month, .day, .hour, .minute],
            from: date
        )
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        return UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)
    }

    private static func clock(_ date: Date) -> String {
        let components = Calendar.current.dateComponents([.hour, .minute], from: date)
        let hour = components.hour ?? 0
        let minute = components.minute ?? 0
        return minute == 0 ? "\(hour) 点" : "\(hour) 点 \(minute) 分"
    }

    private static func hours(lead: TimeInterval) -> String {
        let total = Int((lead / 3600).rounded())
        if total < 1 { return "不到 1 小时" }
        return "\(total) 小时"
    }
}
