import Foundation

/// 通知里的链接解析：深链和缩略图都既可能是绝对地址，也可能只是站内路径。
enum NotificationLink {

    /// 解析成绝对地址。
    ///
    /// `URL(string: "/tasks/42")` 会返回一个**相对 URL** 而不是 nil；直接拿去打开页面
    /// 会因为没有 scheme 而失败。相对路径必须用服务地址补齐；没有 base 时宁可留空。
    static func resolve(_ raw: String?, base: URL?) -> URL? {
        guard let raw, !raw.isEmpty else { return nil }
        if let absolute = URL(string: raw), absolute.scheme != nil { return absolute }
        guard let base else { return nil }
        return URL(string: raw, relativeTo: base)?.absoluteURL
    }
}
