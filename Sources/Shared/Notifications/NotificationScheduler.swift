import Foundation
import UserNotifications
import ZhongmiaoCore

/// 本地通知投递。
///
/// 这里承担了 PWA 在 iOS 上最薄弱的环节：
/// Web Push 在 WKWebView 里不可用，而 `ServiceWorkerRegistration.showNotification`
/// 也不会穿透到系统通知中心。于是统一改由原生调度——
/// 页面内通知走 JS 桥、离线补发走账本、远端推送走 APNs，最终都收敛到同一个调度器。
final class NotificationScheduler: @unchecked Sendable {

    static let openActionIdentifier = "im.yufei.zhongmiao.open"
    static let categoryIdentifier = "im.yufei.zhongmiao.message"

    private let center: UNUserNotificationCenter
    private let thumbnails: ThumbnailStore

    init(
        center: UNUserNotificationCenter = .current(),
        thumbnails: ThumbnailStore = .shared
    ) {
        self.center = center
        self.thumbnails = thumbnails
    }

    func authorizationStatus() async -> UNAuthorizationStatus {
        await center.notificationSettings().authorizationStatus
    }

    /// 是否允许投递。`ephemeral`（App Clip 场景）只在 iOS 存在。
    func isDeliveryAllowed() async -> Bool {
        switch await authorizationStatus() {
        case .authorized, .provisional:
            return true
        case .ephemeral:
            #if os(iOS)
            return true
            #else
            return false
            #endif
        default:
            return false
        }
    }

    @discardableResult
    func requestAuthorization() async -> Bool {
        // 不主动要 provisional：用户按下按钮才申请，避免冷启动弹窗。
        do {
            return try await center.requestAuthorization(options: [.alert, .badge, .sound])
        } catch {
            return false
        }
    }

    @MainActor
    func registerCategories() {
        let open = UNNotificationAction(
            identifier: Self.openActionIdentifier,
            title: "打开",
            options: [.foreground]
        )
        let category = UNNotificationCategory(
            identifier: Self.categoryIdentifier,
            actions: [open],
            intentIdentifiers: [],
            options: []
        )
        NotificationCategoryRegistry.register(category, center: center)
    }

    struct DeliveryOutcome: Sendable {
        var deliveredIDs: [String] = []
        var failed = 0
    }

    /// 逐条投递。使用 `item.id` 作为通知标识符——同一条事件重复投递时系统会自动替换，
    /// 不会在通知中心堆出多条重复通知。
    func deliver(_ items: [NotificationItem], serviceNames: [String: String]) async -> DeliveryOutcome {
        var outcome = DeliveryOutcome()
        guard !items.isEmpty else { return outcome }

        // 先把缩略图准备好再逐条投递：若等到 `center.add` 时才下载，
        // 整批投递会被网络串行拖住，失败也只能事后才知道。
        // 没有图标或下载失败的条目照常投递，只是不带附件。
        let icons = await Self.prepareIcons(items, store: thumbnails)

        for item in items {
            let content = UNMutableNotificationContent()
            content.title = item.title
            // 系统通知只支持纯文本：传言正文可能是 Markdown，转成可读文本再投递。
            content.body = item.isFromChuanyan ? MarkdownText.plainText(from: item.body) : item.body
            content.subtitle = serviceNames[item.serviceID] ?? ""
            content.threadIdentifier = item.serviceID
            content.categoryIdentifier = Self.categoryIdentifier
            var userInfo: [AnyHashable: Any] = [
                "itemID": item.id,
                "serviceID": item.serviceID,
                "url": item.url?.absoluteString ?? ""
            ]
            if let target = item.chuanyanNativeTarget {
                for (key, value) in NativeTargetKeys.userInfo(for: target) {
                    userInfo[key] = value
                }
            }
            content.userInfo = userInfo
            if let iconURL = icons[item.id],
               let attachment = try? UNNotificationAttachment(
                   identifier: "icon",
                   url: iconURL,
                   options: nil
               ) {
                content.attachments = [attachment]
            }
            switch item.priority {
            case .passive:
                content.interruptionLevel = .passive
                content.sound = nil
            case .active:
                content.interruptionLevel = .active
                content.sound = .default
            case .timeSensitive:
                content.interruptionLevel = .timeSensitive
                content.sound = .default
            }
            let request = UNNotificationRequest(identifier: item.id, content: content, trigger: nil)
            do {
                try await center.add(request)
                outcome.deliveredIDs.append(item.id)
            } catch {
                outcome.failed += 1
            }
        }
        await thumbnails.pruneIfNeeded()
        return outcome
    }

    /// 并发准备缩略图，但限制同时下载的数量：一次授权后补发几百条时，
    /// 无上限的并发会把网络和后台时间片一起打满。
    private static func prepareIcons(
        _ items: [NotificationItem],
        store: ThumbnailStore
    ) async -> [String: URL] {
        let candidates = items.compactMap { item -> (id: String, url: URL)? in
            guard let iconURL = item.iconURL else { return nil }
            return (item.id, iconURL)
        }
        guard !candidates.isEmpty else { return [:] }

        var icons: [String: URL] = [:]
        let batchSize = 4
        var start = 0
        while start < candidates.count {
            let end = min(start + batchSize, candidates.count)
            let batch = candidates[start..<end]
            await withTaskGroup(of: (String, URL?).self) { group in
                for candidate in batch {
                    group.addTask {
                        (
                            candidate.id,
                            await store.attachmentCopy(
                                for: candidate.url,
                                namespace: .notifications
                            )
                        )
                    }
                }
                for await (id, fileURL) in group {
                    if let fileURL { icons[id] = fileURL }
                }
            }
            start = end
        }
        return icons
    }

    /// 只清通用消息通知。
    ///
    /// 之前用 `removeAllDeliveredNotifications()`，会把同在一个通知中心的演出提醒与
    /// 原生接入提醒一起清掉——用户只是清空收件箱，不该把「今晚开演」也弄丢。
    func clearDelivered() async {
        let delivered = await center.deliveredNotifications()
        let ids = delivered
            .filter { $0.request.content.categoryIdentifier == Self.categoryIdentifier }
            .map(\.request.identifier)
        guard !ids.isEmpty else { return }
        center.removeDeliveredNotifications(withIdentifiers: ids)
    }

    func setBadge(_ count: Int) async {
        do {
            try await center.setBadgeCount(max(0, count))
        } catch {
            // 用户关闭角标权限时忽略。
        }
    }
}
