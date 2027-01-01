import Foundation
import Testing

@testable import ZhongmiaoCore

/// 已读状态同步：服务端返回的 `read` 状态要能落到本地条目上，
/// 本地标记的已读也要能按服务端认可的消息 id 推回去。
@Suite("传言已读同步")
struct ChuanyanReadSyncTests {

    private func item(
        _ id: String,
        sequenceID: String? = nil,
        messageID: String? = nil,
        serviceID: String = "chuanyan:ops"
    ) -> NotificationItem {
        NotificationItem(
            id: "\(serviceID)#\(id)",
            serviceID: serviceID,
            title: "磁盘告警",
            body: "使用率 91%",
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            source: .chuanyan,
            chuanyanMessageID: messageID,
            chuanyanSequenceID: sequenceID,
            chuanyanTopic: "ops"
        )
    }

    // MARK: - 服务端 → 本地

    @Test("按序列 id 命中服务端已读")
    func marksReadBySequenceID() {
        var ledger = NotificationLedger()
        ledger.merge([item("a", sequenceID: "seqA", messageID: "msgA")])
        #expect(ledger.markRead(chuanyanTargets: ["seqA"], serviceID: "chuanyan:ops") == 1)
        #expect(ledger.unreadCount == 0)
    }

    @Test("按消息 id 同样命中")
    func marksReadByMessageID() {
        var ledger = NotificationLedger()
        ledger.merge([item("b", messageID: "msgB")])
        #expect(ledger.markRead(chuanyanTargets: ["msgB"], serviceID: "chuanyan:ops") == 1)
        #expect(ledger.unreadCount == 0)
    }

    @Test("只影响对应服务的条目")
    func isolatesService() {
        var ledger = NotificationLedger()
        ledger.merge([item("c", messageID: "msgC")])
        #expect(ledger.markRead(chuanyanTargets: ["msgC"], serviceID: "chuanyan:other") == 0)
        #expect(ledger.unreadCount == 1)
    }

    @Test("同一条已读重复到达不会重复计数")
    func idempotentBroadcast() {
        var ledger = NotificationLedger()
        ledger.merge([item("d", messageID: "msgD")])
        #expect(ledger.markRead(chuanyanTargets: ["msgD"], serviceID: "chuanyan:ops") == 1)
        #expect(ledger.markRead(chuanyanTargets: ["msgD"], serviceID: "chuanyan:ops") == 0)
    }

    @Test("没有对应条目的目标不产生噪音")
    func ignoresUnknownTargets() {
        var ledger = NotificationLedger()
        ledger.merge([item("e", messageID: "msgE")])
        #expect(ledger.markRead(chuanyanTargets: ["msgZ"], serviceID: "chuanyan:ops") == 0)
        #expect(ledger.markRead(chuanyanTargets: [], serviceID: "chuanyan:ops") == 0)
        #expect(ledger.unreadCount == 1)
    }

    // MARK: - 本地 → 服务端

    @Test("动作 id 必须符合服务端的形式")
    func validatesActionIDs() {
        #expect(ChuanyanActionID.isValid("abcDEF123"))
        #expect(ChuanyanActionID.isValid(String(repeating: "a", count: 64)))
        #expect(!ChuanyanActionID.isValid(""))
        #expect(!ChuanyanActionID.isValid("a b"))
        #expect(!ChuanyanActionID.isValid("a/b"))
        #expect(!ChuanyanActionID.isValid("a-b"))
        #expect(!ChuanyanActionID.isValid(String(repeating: "a", count: 65)))
    }

    @Test("目标 id 优先用消息 id")
    func targetPrefersMessageID() {
        #expect(ChuanyanActionID.targetID(sequenceID: "seq", messageID: "msg") == "msg")
        #expect(ChuanyanActionID.targetID(sequenceID: "seq", messageID: nil) == "seq")
        #expect(ChuanyanActionID.targetID(sequenceID: nil, messageID: "") == nil)
        #expect(ChuanyanActionID.targetID(sequenceID: nil, messageID: nil) == nil)
        // 消息 id 不合法时退回序列 id，而不是整条丢弃。
        #expect(ChuanyanActionID.targetID(sequenceID: "seq", messageID: "bad id") == "seq")
    }

    @Test("非法与重复的 id 不进批量请求")
    func chunksDropInvalidIDs() {
        let chunks = ChuanyanActionID.chunks(["a", "b b", "c", "a"], limit: 2)
        #expect(chunks == [["a", "c"]])
    }

    @Test("批量请求按 200 个一批切分")
    func chunksRespectLimit() {
        let ids = (1...450).map { "id\($0)" }
        let chunks = ChuanyanActionID.chunks(ids)
        #expect(chunks.count == 3)
        #expect(chunks[0].count == 200)
        #expect(chunks[1].count == 200)
        #expect(chunks[2].count == 50)
    }

    @Test("条目能给出回推服务端用的目标 id")
    func itemExposesTargetID() {
        let withSequence = item("f", sequenceID: "seqF", messageID: "msgF")
        #expect(withSequence.chuanyanTargetID == "msgF")
        let sequenceOnly = item("g", sequenceID: "seqG")
        #expect(sequenceOnly.chuanyanTargetID == "seqG")
        let plain = NotificationItem(
            id: "shenshi#x",
            serviceID: "shenshi",
            title: "标题",
            body: "正文",
            createdAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        #expect(plain.chuanyanTargetID == nil)
    }

    @Test("旧账本里的 ntfy 字段与来源仍可解码")
    func decodesLegacyNtfyItem() throws {
        let legacy = """
        {
          "id":"ntfy:ops#old","serviceID":"ntfy:ops","title":"旧告警","body":"正文",
          "createdAt":1700000000,"priority":"active","source":"ntfy",
          "isRead":false,"receivedAt":1700000000,
          "ntfyMessageID":"old","ntfyTopic":"ops"
        }
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(NotificationItem.self, from: legacy)
        #expect(decoded.source == .chuanyan)
        #expect(decoded.chuanyanMessageID == "old")
        #expect(decoded.chuanyanTopic == "ops")
        #expect(decoded.chuanyanNativeTarget == NativeTarget(kind: "chuanyan-message", identifier: "ops/old"))
    }
}
