import Foundation

/// `links.txt` 的纯文本合并逻辑：把新链接并进已有内容。
/// 文件 IO 在扩展里做，这里只算字符串，方便单测。
public enum LinksFileContent {

    /// 返回追加后的新文件内容；没有需要追加的返回 nil。
    ///
    /// - 按整行精确去重（已有行原样保留，不做二次清洗——留影按行读取）。
    /// - 兼容旧文件缺结尾换行的情况（快捷指令实测漏写过换行，会把两条链接粘成一条）。
    public static func appending(_ urls: [String], to existing: String) -> String? {
        guard !urls.isEmpty else { return nil }
        var lines = existing.split(separator: "\n", omittingEmptySubsequences: true)
            .map(String.init)
        var seen = Set(lines)
        var added = 0
        for url in urls {
            let trimmed = url.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { continue }
            lines.append(trimmed)
            added += 1
        }
        guard added > 0 else { return nil }
        return lines.joined(separator: "\n") + "\n"
    }
}
