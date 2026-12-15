import Foundation

/// 系统分享进来的链接在写入 `links.txt` 前的清洗管线。
///
/// 三步：从噪声正文里**抽取** URL → 按黑名单**剥掉追踪参数** → 已知短链**网络展开**成最终地址。
/// 抽取部分移植自留影 `URLExtractor`（两仓不能共享代码：`LiuYingCore` 是 macOS-only），
/// 行为差异只有一处：留影保留查询串，这里会剥追踪参数。
public enum ShareLinkNormalizer {

    // MARK: - 抽取

    static let pattern = #"https?://(?:(?!https?://)[^\s，。、）】])+"#

    /// 分享文案里链接尾部常见的粘连标点。
    static let trailingPunctuation: Set<Character> = [
        ".", ",", ";", "\"", "'", "`", "，", "。", "；", ")", "）", "]", "】", "、",
        "“", "”", "‘", "’", "「", "」", "『", "』", "《", "》", "〈", "〉",
        "：", "！", "？", "＜", "＞", "…",
    ]

    /// 一旦出现就说明 URL 到头了（后面是正文），不能只按尾随标点处理。
    static let boundaryPunctuation: Set<Character> = [
        "“", "”", "‘", "’", "「", "」", "『", "』", "《", "》", "〈", "〉",
        "：", "！", "？", "＜", "＞", "`",
    ]

    static let regex: NSRegularExpression = {
        try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }()

    /// 从任意文本里抽出全部 http(s) 链接，按首次出现顺序去重。
    ///
    /// 抓取面是所有 http(s) 链接——留影按域名路由后端，这里不做站点分类。
    public static func extract(from text: String) -> [String] {
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        var urls: [String] = []
        var seen = Set<String>()
        for match in matches {
            guard let rawRange = Range(match.range, in: text) else { continue }
            // 「https://…」后面直接跟中文引号/书名号 + 正文时，正则会把正文也吃进来；
            // 先从第一个正文边界截断，再剥尾随标点。
            var end = rawRange.lowerBound
            while end < rawRange.upperBound, !boundaryPunctuation.contains(text[end]) {
                end = text.index(after: end)
            }
            while end > rawRange.lowerBound, trailingPunctuation.contains(text[text.index(before: end)]) {
                end = text.index(before: end)
            }
            let url = String(text[rawRange.lowerBound..<end])
            guard !url.isEmpty, hasValidHost(url) else { continue }
            if seen.insert(url).inserted {
                urls.append(url)
            }
        }
        return urls
    }

    /// 只放行 http/https 且主机非空的 URL，挡掉畸形链接。
    static func hasValidHost(_ url: String) -> Bool {
        guard let components = URLComponents(string: url) else { return false }
        guard let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            return false
        }
        guard let host = components.host, !host.isEmpty else { return false }
        return true
    }

    // MARK: - 追踪参数黑名单

    /// 参数名前缀（小写比较）：命中即删。
    static let trackingPrefixes = [
        "utm_",      // utm_source / utm_campaign …
        "spm",       // spm / spm_id_from …（B 站整族）
        "share_",    // share_source / share_token / share_medium …
        "vd_source", // B 站 App 分享带的来源标记
    ]

    /// 精确参数名（小写比较）：命中即删。
    static let trackingExact: Set<String> = [
        "from",        // 各家分享链的来源标记
        "scenario",    // 小红书分享链
        "u_code",      // 抖音分享链
        "iid", "did", "mid", // 抖音设备/会话 id
        "pd", "pc", "lp",    // 抖音渠道参数
        "launchid",    // 微信/通用启动追踪
        "is_story_h5",
        "up_id",       // B 站 UP 主来源（下载不需要）
        "unique_host",
        "gid",
    ]

    /// 按黑名单剥掉追踪参数。
    ///
    /// 策略是**按参数名删、未知参数保留**：站点必需的参数（如 B 站多 P 的 `p`、进度 `t`）
    /// 不在名单里，绝不会被误删；黑名单只收录各分享渠道确认无用的追踪族。
    /// 没有被剥掉任何参数时返回原字符串（保留原始大小写与编码）。
    public static func strippingTrackingParameters(_ url: String) -> String {
        guard var components = URLComponents(string: url),
              let original = components.queryItems, !original.isEmpty
        else { return url }
        let kept = original.filter { item in
            let name = item.name.lowercased()
            if trackingExact.contains(name) { return false }
            return !trackingPrefixes.contains { name.hasPrefix($0) }
        }
        guard kept.count != original.count else { return url }
        components.queryItems = kept.isEmpty ? nil : kept
        // queryItems 为 nil 时 URLComponents 可能残留「?」，用 string 拼装兜底。
        guard let rebuilt = components.url?.absoluteString else { return url }
        return rebuilt
    }

    // MARK: - 短链展开

    /// 会做网络展开的短链域名。留影引擎本来也认这些域名，展开是为了
    /// 让 `links.txt` 里落的是规范地址（去重、排障都更稳）。
    static let shortLinkHosts: Set<String> = [
        "b23.tv",                                        // B 站
        "xhslink.cn", "xhslink.com", "xhslink.me",       // 小红书
        "t.co",                                          // X
        "v.douyin.com",                                  // 抖音
    ]

    public static func isShortLink(_ url: String) -> Bool {
        guard let host = URLComponents(string: url)?.host?.lowercased() else { return false }
        return shortLinkHosts.contains(host)
    }

    /// 对已知短链发一次请求跟随重定向，拿到最终地址；其余链接原样返回。
    ///
    /// - Parameters:
    ///   - timeout: 单条链接的总死线（含重定向链）。超时/失败都回退原链——
    ///     留影引擎本来就认这些短链，展开失败不影响下载。
    /// - Note: 只认 HTTP 重定向。返回 HTML 元刷新的短链拿不到目标，同样回退原链。
    public static func expandShortLinks(
        _ urls: [String],
        timeout: TimeInterval = 5
    ) async -> [String] {
        var result: [String] = []
        var seen = Set<String>()
        for url in urls {
            let final = await expandShortLink(url, timeout: timeout)
            let cleaned = strippingTrackingParameters(final)
            if seen.insert(cleaned).inserted {
                result.append(cleaned)
            }
        }
        return result
    }

    static func expandShortLink(_ url: String, timeout: TimeInterval) async -> String {
        guard isShortLink(url), let target = URL(string: url) else { return url }
        let request = URLRequest(
            url: target,
            cachePolicy: .reloadIgnoringLocalCacheData,
            timeoutInterval: timeout
        )
        let fetched: URL? = await withTaskGroup(of: URL?.self) { group in
            group.addTask {
                guard let (_, response) = try? await URLSession.shared.data(for: request) else {
                    return nil
                }
                return response.url
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(timeout))
                return nil
            }
            // 先到先得：fetch 完成就带着最终 URL 返回，sleep 到点则返回 nil（视为未展开）。
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
        guard let fetched,
              let scheme = fetched.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = fetched.host, !host.isEmpty,
              fetched.absoluteString != url
        else {
            return url
        }
        return fetched.absoluteString
    }

    // MARK: - 组合入口

    /// 分享正文 → 干净链接列表（抽取 + 剥追踪 + 去重，**不含**网络展开）。
    ///
    /// 去重放在剥参**之后**：两条只差追踪参数的链接剥完是同一条，不能都留下。
    public static func normalize(_ text: String) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for url in extract(from: text) {
            let cleaned = strippingTrackingParameters(url)
            if seen.insert(cleaned).inserted {
                result.append(cleaned)
            }
        }
        return result
    }

    /// 分享正文 → 干净且短链已展开的链接列表。扩展的主入口。
    public static func normalizeAndExpand(
        _ text: String,
        timeout: TimeInterval = 5
    ) async -> [String] {
        await expandShortLinks(normalize(text), timeout: timeout)
    }
}
