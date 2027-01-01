import CoreSpotlight
import Foundation
import UniformTypeIdentifiers
import ZhongmiaoCore

/// 把服务目录与本地缓存的近期演出写入 Spotlight。
///
/// 只索引已在主 App 里出现过的条目，不额外上传用户数据；索引命中后走
/// `zhongmiao://` 深链回跳（免费签名档没有 Associated Domains）。
enum SpotlightIndexer {

    private static let domain = "im.yufei.zhongmiao"
    private static let lastBuildKey = "zm.spotlight.lastBuild"
    private static let minInterval: TimeInterval = 600

    static func rebuildIfNeeded(force: Bool = false) async {
        let defaults = UserDefaults.standard
        let last = defaults.double(forKey: lastBuildKey)
        let now = Date().timeIntervalSince1970
        guard force || last == 0 || now - last >= minInterval else { return }
        await rebuild()
        defaults.set(now, forKey: lastBuildKey)
    }

    static func rebuild() async {
        let serviceItems = ServiceCatalog.all.map { service -> CSSearchableItem in
            let attributes = CSSearchableItemAttributeSet(contentType: UTType.application)
            attributes.displayName = service.name
            attributes.contentDescription = service.summary
            attributes.keywords = [service.name, service.id, "众妙", "服务"]
            return CSSearchableItem(
                uniqueIdentifier: "zm:service:\(service.id)",
                domainIdentifier: domain,
                attributeSet: attributes
            )
        }

        let library = await ShowStore.standard().snapshot()
        let showItems = library.upcoming().map { show -> CSSearchableItem in
            let attributes = CSSearchableItemAttributeSet(contentType: UTType("com.apple.ical.event") ?? .application)
            attributes.displayName = show.name
            let formatter = DateFormatter()
            formatter.dateStyle = .medium
            formatter.timeStyle = .short
            let place = [show.venue, show.seat]
                .compactMap { $0 }
                .filter { !$0.isEmpty }
                .joined(separator: " · ")
            attributes.contentDescription = [
                formatter.string(from: show.startsAt),
                place,
            ].filter { !$0.isEmpty }.joined(separator: " · ")
            attributes.keywords = ["演出", "幕间", show.name, show.venue ?? ""]
                .filter { !$0.isEmpty }
            attributes.startDate = show.startsAt
            attributes.endDate = show.endsAt
            return CSSearchableItem(
                uniqueIdentifier: "zm:show:\(show.id)",
                domainIdentifier: domain,
                attributeSet: attributes
            )
        }

        do {
            let index = CSSearchableIndex.default()
            try await index.deleteSearchableItems(withDomainIdentifiers: [domain])
            try await index.indexSearchableItems(serviceItems + showItems)
        } catch {
            await MainActor.run {
                AppModel.shared.appendLog("Spotlight 索引失败：\(error.localizedDescription)")
            }
        }
    }

    /// 处理系统 Spotlight 点击。返回是否识别并消费了该活动。
    @MainActor
    static func handle(userActivity: NSUserActivity) -> Bool {
        guard userActivity.activityType == CSSearchableItemActionType,
            let identifier = userActivity.userInfo?[CSSearchableItemActivityIdentifier] as? String
        else { return false }
        return AppModel.shared.handleSpotlight(identifier: identifier)
    }
}
