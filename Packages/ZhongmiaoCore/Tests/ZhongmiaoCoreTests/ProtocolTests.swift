import Foundation
import Testing

@testable import ZhongmiaoCore

@Suite("传言协议")
struct ChuanyanTests {

    private func decodeMessage(_ json: String) throws -> ChuanyanMessage {
        try JSONDecoder().decode(ChuanyanMessage.self, from: Data(json.utf8))
    }

    @Test("解析中枢消息 JSON")
    func decodesMessage() throws {
        let message = try decodeMessage(
            #"{"id":"abc123","time":1700000000,"topic":"ops","title":"部署完成","message":"shenshi v1.2.3","priority":4,"click":"https://shenshi.example.com/tasks/42","read":false,"cursor":12}"#
        )
        #expect(message.id == "abc123")
        #expect(message.topic == "ops")
        #expect(message.priority == 4)
        #expect(message.cursor == 12)
        #expect(message.isRead == false)
        #expect(message.isDeliverable)
    }

    @Test("省略的可选字段按默认值处理")
    func decodesOptionalFields() throws {
        let message = try decodeMessage(#"{"id":"m2","topic":"ops","message":"hi"}"#)
        #expect(message.sequenceID == nil)
        #expect(message.attachment == nil)
        #expect(message.read == nil)
        #expect(message.isRead == false)
    }

    @Test("空内容不算可投递消息")
    func rejectsEmptyMessages() {
        #expect(!ChuanyanMessage(id: "x", topic: "ops").isDeliverable)
        #expect(!ChuanyanMessage(id: "y", topic: "ops", title: "  ", message: "\n").isDeliverable)
        #expect(ChuanyanMessage(id: "z", topic: "ops").notificationItem(serviceID: "chuanyan") == nil)
    }

    @Test("优先级映射：1–2 静默，3 常规，4–5 时效")
    func priorityMapping() {
        #expect(NotificationItem.Priority.fromChuanyan(1) == .passive)
        #expect(NotificationItem.Priority.fromChuanyan(2) == .passive)
        #expect(NotificationItem.Priority.fromChuanyan(3) == .active)
        #expect(NotificationItem.Priority.fromChuanyan(nil) == .active)
        #expect(NotificationItem.Priority.fromChuanyan(4) == .timeSensitive)
        #expect(NotificationItem.Priority.fromChuanyan(5) == .timeSensitive)
    }

    @Test("转换后的条目带稳定的去重键与深链")
    func convertsToItem() throws {
        let message = ChuanyanMessage(
            id: "m1",
            topic: "ops",
            title: "告警",
            message: "磁盘使用率 91%",
            priority: 5,
            click: "https://chuanyan.example.com/topic",
            time: 1_700_000_000
        )
        let converted = try #require(message.notificationItem(serviceID: "chuanyan"))

        #expect(converted.id == "chuanyan#m1")
        #expect(converted.source == .chuanyan)
        #expect(converted.priority == .timeSensitive)
        #expect(converted.url?.absoluteString == "https://chuanyan.example.com/topic")
        #expect(converted.createdAt == Date(timeIntervalSince1970: 1_700_000_000))
        // 同一消息重复转换结果一致（去重前提）。
        #expect(converted.id == message.notificationItem(serviceID: "chuanyan")?.id)
    }

    @Test("缺少 click 时消息走原生主题与消息目标")
    func fallsBackToNativeTarget() throws {
        let message = ChuanyanMessage(id: "m2", topic: "ops", message: "hi", time: 1_700_000_000)
        let fallback = URL(string: "https://chuanyan.example.com")!
        let converted = try #require(message.notificationItem(serviceID: "chuanyan:ops", fallbackURL: fallback))
        #expect(converted.url == nil)
        #expect(converted.chuanyanNativeTarget == NativeTarget(kind: "chuanyan-message", identifier: "ops/m2"))
    }

    @Test("应用自己的传言通道同样定位到原生消息")
    func appChannelUsesNativeTarget() throws {
        let message = ChuanyanMessage(id: "m2b", topic: "ops", message: "hi", time: 1_700_000_000)
        let converted = try #require(message.notificationItem(serviceID: "shenshi"))
        #expect(converted.url == nil)
        #expect(converted.chuanyanNativeTarget == NativeTarget(kind: "chuanyan-message", identifier: "ops/m2b"))
    }

    @Test("旧账本里的首页地址不妨碍原生定位")
    func storedFallbackStillUsesNativeTarget() {
        let item = NotificationItem(
            id: "chuanyan:ops#old",
            serviceID: "chuanyan:ops",
            title: "告警",
            body: "hi",
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            url: URL(string: "https://chuanyan.example.com"),
            source: .chuanyan,
            chuanyanMessageID: "old",
            chuanyanTopic: "ops"
        )
        #expect(item.chuanyanNativeTarget == NativeTarget(kind: "chuanyan-message", identifier: "ops/old"))
    }

    @Test("显式 click 保留为链接，同时仍带原生消息目标")
    func explicitClickKeepsNativeTarget() throws {
        let message = ChuanyanMessage(
            id: "m2c",
            topic: "ops",
            message: "hi",
            click: "https://example.com/incident/42",
            time: 1_700_000_000
        )
        let converted = try #require(message.notificationItem(serviceID: "chuanyan:ops"))
        #expect(converted.url?.absoluteString == "https://example.com/incident/42")
        #expect(converted.chuanyanNativeTarget == NativeTarget(kind: "chuanyan-message", identifier: "ops/m2c"))
    }

    @Test("相对 click 用 base 补齐，避免点通知打不开")
    func resolvesRelativeClick() throws {
        let message = ChuanyanMessage(
            id: "m3",
            topic: "ops",
            message: "hi",
            click: "/tasks/42",
            time: 1_700_000_000
        )
        let base = URL(string: "https://chuanyan.example.com")!
        let converted = try #require(message.notificationItem(serviceID: "chuanyan", fallbackURL: base))
        #expect(converted.url?.absoluteString == "https://chuanyan.example.com/tasks/42")

        // 没有 base 时宁可留空，也不返回一个无法加载的相对 URL。
        #expect(message.notificationItem(serviceID: "chuanyan")?.url == nil)
    }

    @Test("图片附件成为通知缩略图")
    func resolvesImageAttachment() throws {
        let message = try decodeMessage(
            #"{"id":"m4","time":1700000000,"topic":"ops","message":"hi","attachment":{"name":"chart.png","type":"image/png","size":1024,"url":"https://chuanyan.example.com/file/abc.png"}}"#
        )
        #expect(message.attachment?.name == "chart.png")
        #expect(message.attachment?.type == "image/png")

        let converted = try #require(message.notificationItem(serviceID: "chuanyan:ops"))
        #expect(converted.iconURL?.absoluteString == "https://chuanyan.example.com/file/abc.png")
    }

    @Test("相对附件地址用传言地址补齐")
    func resolvesRelativeAttachment() throws {
        let message = ChuanyanMessage(
            id: "m5",
            topic: "ops",
            message: "hi",
            attachment: ChuanyanAttachment(type: "image/jpeg", url: "/file/abc.jpg"),
            time: 1_700_000_000
        )
        let base = URL(string: "https://chuanyan.example.com")!
        let converted = try #require(message.notificationItem(serviceID: "chuanyan:ops", fallbackURL: base))
        #expect(converted.iconURL?.absoluteString == "https://chuanyan.example.com/file/abc.jpg")
    }

    @Test("非图片附件不挂通知缩略图")
    func ignoresNonImageAttachment() throws {
        let message = ChuanyanMessage(
            id: "m6",
            topic: "ops",
            message: "hi",
            attachment: ChuanyanAttachment(type: "application/pdf", url: "https://chuanyan.example.com/a.pdf"),
            time: 1_700_000_000
        )
        #expect(message.notificationItem(serviceID: "chuanyan:ops")?.iconURL == nil)
    }

    @Test("服务端已读状态落到条目上")
    func carriesReadState() throws {
        let message = try decodeMessage(#"{"id":"m7","topic":"ops","message":"hi","time":1700000000,"read":true}"#)
        let item = try #require(message.notificationItem(serviceID: "chuanyan:ops"))
        #expect(item.isRead)
    }

    @Test("转换后的条目带上传言元数据")
    func itemCarriesChuanyanMetadata() throws {
        let message = ChuanyanMessage(
            id: "msg3",
            topic: "ops",
            message: "磁盘使用率 91%",
            time: 1_700_000_000,
            sequenceID: "seq3"
        )
        let item = try #require(message.notificationItem(serviceID: "chuanyan:ops"))
        #expect(item.chuanyanMessageID == "msg3")
        #expect(item.chuanyanSequenceID == "seq3")
        #expect(item.chuanyanTopic == "ops")
        #expect(item.chuanyanTargetID == "msg3")
    }

    @Test("since_time 参数向下取整避免漏事件")
    func sinceParameter() {
        let date = Date(timeIntervalSince1970: 1_700_000_000.9)
        #expect(ChuanyanTime.sinceParameter(date) == "1700000000")
    }

    @Test("分页响应解析 messages 与 next")
    func decodesPage() throws {
        let page = try JSONDecoder().decode(
            ChuanyanMessagePage.self,
            from: Data(#"{"messages":[{"id":"a"},{"id":"b"}],"next":42}"#.utf8)
        )
        #expect(page.messages.map(\.id) == ["a", "b"])
        #expect(page.next == 42)
        #expect(page.serverTime == nil)
    }

    @Test("分页响应解码 server_time（旧服务端缺字段时为 nil）")
    func decodesServerTime() throws {
        let page = try JSONDecoder().decode(
            ChuanyanMessagePage.self,
            from: Data(#"{"messages":[],"next":7,"server_time":1700000000}"#.utf8)
        )
        #expect(page.next == 7)
        #expect(page.serverTime == 1_700_000_000)
    }
}

@Suite("通用通知流")
struct FeedTests {

    @Test("解析标准契约并映射优先级")
    func decodesContract() throws {
        let json = """
        {
          "items": [
            {"id":"e1","title":"构建完成","body":"耗时 42s","createdAt":"2026-10-24T05:00:00Z","url":"/builds/1","iconUrl":"/icons/build.png","priority":"time-sensitive"},
            {"id":"e2","title":"新任务","createdAt":"2026-10-24T04:00:00.500Z","priority":"passive"}
          ],
          "nextCursor": "2026-10-24T05:00:00Z"
        }
        """.data(using: .utf8)!

        let page = try FeedParser.decode(json)
        #expect(page.items.count == 2)
        #expect(page.nextCursor == "2026-10-24T05:00:00Z")

        let base = URL(string: "https://shenshi.example.com")!
        let items = FeedParser.items(from: page, serviceID: "shenshi", baseURL: base)
        #expect(items.count == 2)
        #expect(items[0].priority == .timeSensitive)
        #expect(items[1].priority == .passive)
        #expect(items[0].url?.absoluteString == "https://shenshi.example.com/builds/1")
        #expect(items[0].iconURL?.absoluteString == "https://shenshi.example.com/icons/build.png")
        #expect(items[0].source == .feed)
        #expect(items[0].id == "shenshi#e1")
        // 没有 iconUrl 的条目保持无缩略图。
        #expect(items[1].iconURL == nil)
    }

    @Test("绝对 iconUrl 原样保留；没有 base 时相对图标留空")
    func resolvesIconURL() throws {
        let json = """
        {"items":[
          {"id":"a","title":"绝对","iconUrl":"https://cdn.example.com/a.png"},
          {"id":"b","title":"相对","iconUrl":"/icons/b.png"}
        ]}
        """.data(using: .utf8)!
        let page = try FeedParser.decode(json)

        let withBase = FeedParser.items(
            from: page,
            serviceID: "shenshi",
            baseURL: URL(string: "https://shenshi.example.com")!
        )
        #expect(withBase[0].iconURL?.absoluteString == "https://cdn.example.com/a.png")
        #expect(withBase[1].iconURL?.absoluteString == "https://shenshi.example.com/icons/b.png")

        let withoutBase = FeedParser.items(from: page, serviceID: "relay", baseURL: nil)
        #expect(withoutBase[0].iconURL?.absoluteString == "https://cdn.example.com/a.png")
        #expect(withoutBase[1].iconURL == nil)
    }

    @Test("标题为空的条目被丢弃")
    func dropsEmptyTitle() throws {
        let json = #"{"items":[{"id":"x","title":"   "},{"id":"y","title":"ok"}]}"#.data(using: .utf8)!
        let page = try FeedParser.decode(json)
        let items = FeedParser.items(from: page, serviceID: "shenshi", baseURL: nil)
        #expect(items.map(\.id) == ["shenshi#y"])
    }

    @Test("多种时间格式都能解析")
    func flexibleDates() {
        #expect(FlexibleDate.parse("2026-10-24T05:00:00Z") != nil)
        #expect(FlexibleDate.parse("2026-10-24T05:00:00.123Z") != nil)
        #expect(FlexibleDate.parse("2026-10-24 05:00:00") != nil)
        #expect(FlexibleDate.parse("1700000000") == Date(timeIntervalSince1970: 1_700_000_000))
        #expect(FlexibleDate.parse("1700000000000") == Date(timeIntervalSince1970: 1_700_000_000))
        #expect(FlexibleDate.parse("昨天") == nil)
    }
}

@Suite("通知条目编码")
struct NotificationItemCodableTests {

    @Test("缩略图地址编解码后保持不变")
    func roundTripsIconURL() throws {
        let original = NotificationItem(
            id: "shenshi#e1",
            serviceID: "shenshi",
            title: "构建完成",
            body: "耗时 42s",
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            iconURL: URL(string: "https://shenshi.example.com/icons/build.png")
        )
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(NotificationItem.self, from: data)
        #expect(decoded.iconURL == original.iconURL)
    }

    @Test("旧账本条目没有 iconURL 时按 nil 解码")
    func decodesLegacyWithoutIconURL() throws {
        let legacy = """
        {
          "id":"shenshi#old","serviceID":"shenshi","title":"旧条目","body":"正文",
          "createdAt":1700000000,"priority":"active","source":"feed",
          "isRead":false,"receivedAt":1700000000
        }
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(NotificationItem.self, from: legacy)
        #expect(decoded.iconURL == nil)
        #expect(decoded.id == "shenshi#old")
    }

    @Test("传言字段编解码后保持不变")
    func roundTripsChuanyanMetadata() throws {
        let original = NotificationItem(
            id: "chuanyan:ops#m1",
            serviceID: "chuanyan:ops",
            title: "告警",
            body: "hi",
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            source: .chuanyan,
            chuanyanMessageID: "m1",
            chuanyanSequenceID: "m1",
            chuanyanTopic: "ops"
        )
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(NotificationItem.self, from: data)
        #expect(decoded.source == .chuanyan)
        #expect(decoded.chuanyanMessageID == "m1")
        #expect(decoded.chuanyanSequenceID == "m1")
        #expect(decoded.chuanyanTopic == "ops")
    }
}

@Suite("重试策略")
struct RetryPolicyTests {

    @Test("无抖动时按指数增长并封顶")
    func exponentialGrowth() {
        let policy = RetryPolicy(base: 2, maximum: 30, multiplier: 2, jitter: 0)
        #expect(policy.delay(forAttempt: 1) == 2)
        #expect(policy.delay(forAttempt: 2) == 4)
        #expect(policy.delay(forAttempt: 3) == 8)
        #expect(policy.delay(forAttempt: 10) == 30)
        #expect(policy.delay(forAttempt: 0) == 2)
    }

    @Test("抖动落在允许区间内")
    func jitterBounds() {
        let policy = RetryPolicy(base: 10, maximum: 100, multiplier: 2, jitter: 0.5)
        #expect(policy.delay(forAttempt: 1, randomUnit: 0) == 5)
        #expect(policy.delay(forAttempt: 1, randomUnit: 1) == 10)
        let middle = policy.delay(forAttempt: 1, randomUnit: 0.5)
        #expect(middle > 5 && middle < 10)
    }

    @Test("达到次数上限后不再立即重试")
    func retryLimit() {
        let policy = RetryPolicy.standard
        #expect(policy.shouldRetry(attempt: 1))
        #expect(policy.shouldRetry(attempt: 5))
        #expect(!policy.shouldRetry(attempt: 6))
    }

    @Test("只有 429 与 5xx 值得重试")
    func retryableStatusCodes() {
        #expect(RetryPolicy.isRetryable(statusCode: 429))
        #expect(RetryPolicy.isRetryable(statusCode: 500))
        #expect(RetryPolicy.isRetryable(statusCode: 503))
        #expect(!RetryPolicy.isRetryable(statusCode: 400))
        #expect(!RetryPolicy.isRetryable(statusCode: 401))
        #expect(!RetryPolicy.isRetryable(statusCode: 403))
        #expect(!RetryPolicy.isRetryable(statusCode: 404))
    }
}
