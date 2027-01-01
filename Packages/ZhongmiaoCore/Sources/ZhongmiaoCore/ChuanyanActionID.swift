import Foundation

/// 传言批量接口（`POST /api/v1/messages/batch`）与删除路由里消息 id 的规则。
///
/// 服务端用 `^[A-Za-z0-9]{1,64}$` 校验每一个 id：不合规的 id 必须提前剔掉，
/// 否则混进批量请求只会被计成 failed。
public enum ChuanyanActionID {

    /// 单次批量请求最多带多少个 id —— 对应服务端 `handleBatchMessages` 的 1–200 条上限。
    public static let maxIDsPerRequest = 200

    /// 服务端接受的形式：1–64 位字母或数字。
    public static func isValid(_ id: String) -> Bool {
        guard !id.isEmpty, id.utf8.count <= 64 else { return false }
        return id.utf8.allSatisfy { byte in
            switch byte {
            case UInt8(ascii: "0")...UInt8(ascii: "9"),
                 UInt8(ascii: "A")...UInt8(ascii: "Z"),
                 UInt8(ascii: "a")...UInt8(ascii: "z"):
                return true
            default:
                return false
            }
        }
    }

    /// 寻址一条消息：优先用消息 id，没有就用序列 id。
    ///
    /// 传言的管理与批量接口都按 `message.id`（`current_message_id`）寻址；
    /// 普通消息的 `sequence_id` 与 id 相同且被服务端省略，所以消息 id 才是常态。
    /// 两个候选都非法时返回 nil —— 调用方应跳过这条，而不是让整批请求掺进无效 id。
    public static func targetID(sequenceID: String?, messageID: String?) -> String? {
        let candidates = [messageID, sequenceID].compactMap { $0 }
        return candidates.first { isValid($0) }
    }

    /// 去掉非法与重复的 id，并按每批 `limit` 个切分。
    public static func chunks(_ ids: [String], limit: Int = maxIDsPerRequest) -> [[String]] {
        var seen = Set<String>()
        let valid = ids.filter { isValid($0) && seen.insert($0).inserted }
        let size = max(1, limit)
        guard !valid.isEmpty else { return [] }
        return stride(from: 0, to: valid.count, by: size).map { start in
            Array(valid[start..<min(start + size, valid.count)])
        }
    }
}
