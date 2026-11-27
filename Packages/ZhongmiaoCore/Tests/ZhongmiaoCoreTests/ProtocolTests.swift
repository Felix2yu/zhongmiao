import Foundation
import Testing

@testable import ZhongmiaoCore

@Suite("ntfy 协议")
struct NtfyTests {

    @Test("解析单行 JSON")
    func decodesLine() throws {
        let line = #"{"id":"abc","time":1700000000,"event":"message","topic":"ops","title":"部署完成","message":"shenshi v1.2.3","priority":4,"click":"https://shenshi.example.com/tasks/42"}"#
        let message = try #require(NtfyStreamDecoder.decode(line: line))
        #expect(message.id == "abc")
        #expect(message.topic == "ops")
        #expect(message.priority == 4)
        #expect(message.isDeliverable)
    }

    @Test("keepalive 与 open 不算消息")
    func filtersControlEvents() {
        let keepalive = #"{"id":"x","time":1700000000,"event":"keepalive","topic":"ops"}"#
        let open = #"{"id":"y","time":1700000000,"event":"open","topic":"ops"}"#
        #expect(NtfyStreamDecoder.decode(line: keepalive)?.isDeliverable == false)
        #expect(NtfyStreamDecoder.decode(line: open)?.isDeliverable == false)
        #expect(NtfyStreamDecoder.decode(line: keepalive)?.notificationItem(serviceID: "ntfy") == nil)
    }

    @Test("空内容与非法行被忽略")
    func ignoresInvalid() {
        #expect(NtfyStreamDecoder.decode(line: "") == nil)
        #expect(NtfyStreamDecoder.decode(line: "not json") == nil)
        #expect(NtfyStreamDecoder.decode(line: #"{"event":"message","topic":"ops"}"#)?.isDeliverable == false)
    }

    @Test("优先级映射：1–2 静默，3 常规，4–5 时效")
    func priorityMapping() {
        #expect(NotificationItem.Priority.fromNtfy(1) == .passive)
        #expect(NotificationItem.Priority.fromNtfy(2) == .passive)
        #expect(NotificationItem.Priority.fromNtfy(3) == .active)
        #expect(NotificationItem.Priority.fromNtfy(nil) == .active)
        #expect(NotificationItem.Priority.fromNtfy(4) == .timeSensitive)
        #expect(NotificationItem.Priority.fromNtfy(5) == .timeSensitive)
    }

    @Test("转换后的条目带稳定的去重键与深链")
    func convertsToItem() throws {
        let message = NtfyMessage(
            id: "m1",
            time: 1_700_000_000,
            event: "message",
            topic: "ops",
            message: "磁盘使用率 91%",
            title: "告警",
            priority: 5,
            click: "https://ntfy.example.com/topic"
        )
        let converted = try #require(message.notificationItem(serviceID: "ntfy"))

        #expect(converted.id == "ntfy#m1")
        #expect(converted.source == .ntfy)
        #expect(converted.priority == .timeSensitive)
        #expect(converted.url?.absoluteString == "https://ntfy.example.com/topic")
        #expect(converted.createdAt == Date(timeIntervalSince1970: 1_700_000_000))
        // 同一消息重复转换结果一致（去重前提）。
        #expect(converted.id == message.notificationItem(serviceID: "ntfy")?.id)
    }

    @Test("缺少 click 时 ntfy 消息走原生主题与消息目标")
    func fallsBackToNativeTarget() throws {
        let message = NtfyMessage(id: "m2", time: 1_700_000_000, event: "message", topic: "ops", message: "hi")
        let fallback = URL(string: "https://ntfy.example.com")!
        let converted = try #require(message.notificationItem(serviceID: "ntfy:ops", fallbackURL: fallback))
        #expect(converted.url == nil)
        #expect(converted.ntfyNativeTarget == NativeTarget(kind: "ntfy-message", identifier: "ops/m2"))
    }

    @Test("应用自己的 ntfy 通道同样定位到原生消息")
    func appChannelUsesNativeTarget() throws {
        let message = NtfyMessage(id: "m2b", time: 1_700_000_000, event: "message", topic: "ops", message: "hi")
        let converted = try #require(message.notificationItem(serviceID: "shenshi"))
        #expect(converted.url == nil)
        #expect(converted.ntfyNativeTarget == NativeTarget(kind: "ntfy-message", identifier: "ops/m2b"))
    }

    @Test("旧账本里的首页地址不妨碍原生定位")
    func storedFallbackStillUsesNativeTarget() {
        let item = NotificationItem(
            id: "ntfy:ops#old",
            serviceID: "ntfy:ops",
            title: "告警",
            body: "hi",
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            url: URL(string: "https://ntfy.example.com"),
            source: .ntfy,
            ntfyMessageID: "old",
            ntfyTopic: "ops"
        )
        #expect(item.ntfyNativeTarget == NativeTarget(kind: "ntfy-message", identifier: "ops/old"))
    }

    @Test("显式 click 保留为链接，同时仍带原生消息目标")
    func explicitClickKeepsNativeTarget() throws {
        let message = NtfyMessage(
            id: "m2c",
            time: 1_700_000_000,
            event: "message",
            topic: "ops",
            message: "hi",
            click: "https://example.com/incident/42"
        )
        let converted = try #require(message.notificationItem(serviceID: "ntfy:ops"))
        #expect(converted.url?.absoluteString == "https://example.com/incident/42")
        #expect(converted.ntfyNativeTarget == NativeTarget(kind: "ntfy-message", identifier: "ops/m2c"))
    }

    @Test("相对 click 用 base 补齐，避免点通知打不开")
    func resolvesRelativeClick() throws {
        let message = NtfyMessage(
            id: "m3",
            time: 1_700_000_000,
            event: "message",
            topic: "ops",
            message: "hi",
            click: "/tasks/42"
        )
        let base = URL(string: "https://ntfy.example.com")!
        let converted = try #require(message.notificationItem(serviceID: "ntfy", fallbackURL: base))
        #expect(converted.url?.absoluteString == "https://ntfy.example.com/tasks/42")

        // 没有 base 时宁可留空，也不返回一个无法加载的相对 URL。
        #expect(message.notificationItem(serviceID: "ntfy")?.url == nil)
    }

    @Test("图片附件成为通知缩略图")
    func resolvesImageAttachment() throws {
        let line = #"{"id":"m4","time":1700000000,"event":"message","topic":"ops","message":"hi","attachment":{"name":"chart.png","type":"image/png","size":1024,"url":"https://ntfy.example.com/file/abc.png"}}"#
        let message = try #require(NtfyStreamDecoder.decode(line: line))
        #expect(message.attachment?.name == "chart.png")
        #expect(message.attachment?.type == "image/png")

        let converted = try #require(message.notificationItem(serviceID: "ntfy:ops"))
        #expect(converted.iconURL?.absoluteString == "https://ntfy.example.com/file/abc.png")
    }

    @Test("相对附件地址用 ntfy 地址补齐")
    func resolvesRelativeAttachment() throws {
        let message = NtfyMessage(
            id: "m5",
            time: 1_700_000_000,
            event: "message",
            topic: "ops",
            message: "hi",
            attachment: NtfyAttachment(type: "image/jpeg", url: "/file/abc.jpg")
        )
        let base = URL(string: "https://ntfy.example.com")!
        let converted = try #require(message.notificationItem(serviceID: "ntfy:ops", fallbackURL: base))
        #expect(converted.iconURL?.absoluteString == "https://ntfy.example.com/file/abc.jpg")
    }

    @Test("非图片附件不挂通知缩略图")
    func ignoresNonImageAttachment() throws {
        let message = NtfyMessage(
            id: "m6",
            time: 1_700_000_000,
            event: "message",
            topic: "ops",
            message: "hi",
            attachment: NtfyAttachment(type: "application/pdf", url: "https://ntfy.example.com/a.pdf")
        )
        #expect(message.notificationItem(serviceID: "ntfy:ops")?.iconURL == nil)
    }

    @Test("NDJSON 流式解析保留半行")
    func drainsStream() {
        var buffer = """
        {"id":"1","time":1700000000,"event":"message","topic":"a","message":"one"}
        {"id":"2","time":1700000001,"event":"message","topic":"a","message":"two"}
        {"id":"3","time":17000000
        """
        let messages = NtfyStreamDecoder.drain(buffer: &buffer)
        #expect(messages.count == 2)
        #expect(messages.map(\.id) == ["1", "2"])
        #expect(buffer.hasPrefix(#"{"id":"3""#))

        buffer += "02,\"event\":\"message\",\"message\":\"three\"}\n"
        #expect(NtfyStreamDecoder.drain(buffer: &buffer).count == 1)
        #expect(buffer.isEmpty)
    }

    @Test("since 参数向下取整避免漏事件")
    func sinceParameter() {
        let date = Date(timeIntervalSince1970: 1_700_000_000.9)
        #expect(NtfyStreamDecoder.sinceParameter(date) == "1700000000")
    }
}

@Suite("ntfy 已读事件")
struct NtfyClearEventTests {

    @Test("解析 sequence_id 与已读事件")
    func decodesClearEvent() throws {
        let line = #"{"id":"evt1","time":1700000005,"event":"message_clear","topic":"ops","sequence_id":"msg1"}"#
        let message = try #require(NtfyStreamDecoder.decode(line: line))
        #expect(message.isClearEvent)
        #expect(message.eventName == "message_clear")
        #expect(message.sequenceID == "msg1")
        // 目标取自 sequence_id，不是动作消息自己的 id。
        #expect(message.actionTargetID == "msg1")
        // 已读事件不是可投递消息，也不该进收件箱。
        #expect(message.isDeliverable == false)
        #expect(message.notificationItem(serviceID: "ntfy") == nil)
    }

    @Test("普通消息通常不带 sequence_id")
    func decodesMessageWithoutSequenceID() throws {
        let line = #"{"id":"msg2","time":1700000000,"event":"message","topic":"ops","message":"hi"}"#
        let message = try #require(NtfyStreamDecoder.decode(line: line))
        #expect(message.sequenceID == nil)
        #expect(message.actionTargetID == nil)
        #expect(message.isClearEvent == false)
    }

    @Test("转换后的条目带上 ntfy 元数据")
    func itemCarriesNtfyMetadata() throws {
        let message = NtfyMessage(
            id: "msg3",
            time: 1_700_000_000,
            event: "message",
            topic: "ops",
            message: "磁盘使用率 91%",
            sequenceID: "seq3"
        )
        let item = try #require(message.notificationItem(serviceID: "ntfy:ops"))
        #expect(item.ntfyMessageID == "msg3")
        #expect(item.ntfySequenceID == "seq3")
        #expect(item.ntfyTopic == "ops")
        #expect(item.ntfyTargetID == "seq3")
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
