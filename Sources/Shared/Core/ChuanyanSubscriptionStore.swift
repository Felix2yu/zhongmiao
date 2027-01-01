import Foundation
import ZhongmiaoCore

/// 独立传言订阅（不属于任何应用的主题）的持久化。
///
/// 单独用一个 UserDefaults key，而不是塞进 `AppSettings`：`AppSettings` 走合成 Codable，
/// 旧数据缺少新字段会让整份设置解码失败并被静默重置。订阅列表与设置互不影响，分开存更安全。
enum ChuanyanSubscriptionStore {

    private static let key = "zhongmiao.chuanyan.topics.v1"
    /// 旧版（ntfy 时代）的订阅键；首次读取时迁移过来。
    private static let legacyKey = "zhongmiao.ntfy.topics.v1"

    static func load() -> [String] {
        let defaults = UserDefaults.standard
        let raw = defaults.stringArray(forKey: key)
            ?? defaults.stringArray(forKey: legacyKey)
            ?? []
        var seen = Set<String>()
        let topics = raw.compactMap { ChuanyanTopic.normalized($0) }
            .filter { seen.insert($0).inserted }
        if !topics.isEmpty, defaults.stringArray(forKey: key) == nil {
            defaults.set(topics, forKey: key)
        }
        return topics
    }

    static func save(_ topics: [String]) {
        UserDefaults.standard.set(topics, forKey: key)
    }
}
