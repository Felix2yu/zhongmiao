import Foundation
import Observation
import SwiftUI
import ZhongmiaoCore

struct ChuanyanSnapshot: Codable, Sendable {
    var topics: [String]
    var selectedTopic: String?
    var messages: [ChuanyanMessage]
}

/// 中枢统计概览（GET /api/v1/overview 的 data）。
struct ChuanyanOverview: Decodable, Sendable {
    var topics: Int
    var messages: Int
    var unread: Int
    var pinned: Int
    var attachments: Int
    var attachmentBytes: Int64
    var tokens: Int
    var rules: Int
    var pendingDeliveries: Int
    var lastMessageAt: Int64?
    var version: String?

    enum CodingKeys: String, CodingKey {
        case topics, messages, unread, pinned, attachments, tokens, rules, version
        case attachmentBytes = "attachment_bytes"
        case pendingDeliveries = "pending_deliveries"
        case lastMessageAt = "last_message_at"
    }
}

/// 一条投递记录（GET /api/v1/deliveries）。
struct ChuanyanDelivery: Decodable, Identifiable, Hashable, Sendable {
    var id: Int64
    var ruleID: Int64
    var ruleName: String
    var messageID: String
    var status: String
    var attempts: Int
    var maxAttempts: Int
    var lastHTTPStatus: Int64?
    var lastError: String?
    var createdAt: Int64
    var completedAt: Int64?

    enum CodingKeys: String, CodingKey {
        case id, status, attempts, messageID
        case ruleID = "rule_id"
        case ruleName = "rule_name"
        case maxAttempts = "max_attempts"
        case lastHTTPStatus = "last_http_status"
        case lastError = "last_error"
        case createdAt = "created_at"
        case completedAt = "completed_at"
    }

    var statusTitle: String {
        switch status {
        case "success", "ok": "成功"
        case "pending": "待投递"
        case "failed": "失败"
        case "retrying": "重试中"
        case "skipped": "已跳过"
        default: status.isEmpty ? "未知" : status
        }
    }

    var statusTint: Color {
        switch status {
        case "success", "ok": .green
        case "pending", "retrying": .orange
        case "failed": .red
        default: .secondary
        }
    }

    var createdDate: Date? {
        createdAt > 0 ? Date(timeIntervalSince1970: TimeInterval(createdAt)) : nil
    }
}

/// 一条转发规则（GET /api/v1/rules，只读展示）。
struct ChuanyanRule: Decodable, Identifiable, Hashable, Sendable {
    var id: Int64
    var name: String
    var enabled: Bool
    var sourcePattern: String
    var minPriority: Int
    var requiredTags: [String]
    var actionType: String
    var targetTopic: String?
    var method: String?

    enum CodingKeys: String, CodingKey {
        case id, name, enabled, method
        case sourcePattern = "source_pattern"
        case minPriority = "min_priority"
        case requiredTags = "required_tags"
        case actionType = "action_type"
        case targetTopic = "target_topic"
    }

    var actionTitle: String {
        switch actionType {
        case "forward": "转发到主题"
        case "webhook": "调用 Webhook"
        default: actionType.isEmpty ? "未知动作" : actionType
        }
    }
}

@MainActor
@Observable
final class ChuanyanModel {

    enum PriorityFilter: String, CaseIterable, Identifiable {
        case all
        case high
        case urgent

        var id: String { rawValue }

        var title: String {
            switch self {
            case .all: "全部优先级"
            case .high: "高优先级（≥4）"
            case .urgent: "紧急（5）"
            }
        }

        var minimum: Int? {
            switch self {
            case .all: nil
            case .high: 4
            case .urgent: 5
            }
        }
    }

    let service: ServiceDefinition
    let baseURL: URL
    let center: IntegrationCenter

    private(set) var topics: [String] = []
    private(set) var overview: ChuanyanOverview?
    private(set) var deliveries: [ChuanyanDelivery] = []
    private(set) var rules: [ChuanyanRule] = []
    private(set) var selectedTopic: String?
    private(set) var messages: [ChuanyanMessage] = []
    private(set) var searchResults: [ChuanyanMessage] = []
    private(set) var lastUpdated: Date?
    private(set) var isLoading = false
    private(set) var error: String?
    private(set) var isBatchBusy = false
    var query = ""
    var expandedID: String?
    var priorityFilter: PriorityFilter = .all
    var isSelecting = false
    var selectedIDs: Set<String> = []

    init(service: ServiceDefinition, baseURL: URL, center: IntegrationCenter) {
        self.service = service
        self.baseURL = baseURL
        self.center = center
    }

    private var client: ChuanyanClient {
        ChuanyanClient(baseURL: baseURL, token: center.credential(for: "chuanyan")?.bearer)
    }

    func loadCache() async {
        guard topics.isEmpty else { return }
        if let cached = await center.cache.load(ChuanyanSnapshot.self, serviceID: "chuanyan") {
            topics = cached.payload.topics
            selectedTopic = cached.payload.selectedTopic
            messages = cached.payload.messages
            lastUpdated = cached.fetchedAt
        }
    }

    func refreshIfNeeded() async {
        if let lastUpdated, Date().timeIntervalSince(lastUpdated) < 120 { return }
        await refresh()
    }

    func present(_ target: NativeTarget?) async {
        guard let target, target.kind.hasPrefix("chuanyan-") else {
            await refreshIfNeeded()
            return
        }
        let parts = target.identifier.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
        guard let rawTopic = parts.first, let topic = ChuanyanTopic.normalized(String(rawTopic)) else { return }
        let messageID = parts.count > 1 ? String(parts[1]) : nil

        if selectedTopic == topic,
            messageID.map({ id in messages.contains { $0.id == id } }) ?? true
        {
            expandedID = messageID
            return
        }

        selectedTopic = topic
        query = ""
        searchResults = []
        messages = []
        if !topics.contains(topic) {
            topics = (topics + [topic]).sorted()
        }
        await loadMessages()
        expandedID = messageID
    }

    func refresh() async {
        guard !isLoading else { return }
        isLoading = true
        error = nil
        do {
            async let overviewTask = client.overview()
            async let deliveriesTask = client.deliveries(limit: 20)
            async let rulesTask = client.rules()
            let fetched = try await client.topics()
            topics = fetched
            if selectedTopic == nil || !fetched.contains(selectedTopic ?? "") {
                selectedTopic = fetched.first
            }
            if let topic = selectedTopic {
                messages = try await client.messages(topic: topic)
            } else {
                messages = []
            }
            // 概览 / 投递 / 规则是管理面数据：令牌没有对应权限时静默降级，不阻断消息流。
            overview = try? await overviewTask
            deliveries = (try? await deliveriesTask) ?? []
            rules = (try? await rulesTask) ?? []
            lastUpdated = .now
            center.markValid(serviceID: "chuanyan")
            await saveCache()
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
            center.reportError(error, for: "chuanyan")
        }
        isLoading = false
    }

    func selectTopic(_ topic: String) async {
        guard selectedTopic != topic else { return }
        selectedTopic = topic
        query = ""
        searchResults = []
        messages = []
        await loadMessages()
    }

    func loadMessages() async {
        guard let topic = selectedTopic else { return }
        isLoading = true
        error = nil
        do {
            messages = try await client.messages(topic: topic)
            lastUpdated = .now
            center.markValid(serviceID: "chuanyan")
            await saveCache()
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
            center.reportError(error, for: "chuanyan")
        }
        isLoading = false
    }

    func search() async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            searchResults = []
            return
        }
        do {
            try await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            searchResults = try await client.search(query: trimmed)
        } catch is CancellationError {
            return
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }

    var visibleMessages: [ChuanyanMessage] {
        let source = query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? messages : searchResults
        let filtered = source.filter { message in
            guard let minimum = priorityFilter.minimum else { return true }
            return (message.priority ?? 3) >= minimum
        }
        return filtered.enumerated().sorted { lhs, rhs in
            let lhsTime = lhs.element.time ?? Int.min
            let rhsTime = rhs.element.time ?? Int.min
            if lhsTime != rhsTime { return lhsTime > rhsTime }
            return lhs.offset > rhs.offset
        }
        .map(\.element)
    }

    func toggleSelection(_ message: ChuanyanMessage) {
        if selectedIDs.contains(message.id) {
            selectedIDs.remove(message.id)
        } else {
            selectedIDs.insert(message.id)
        }
    }

    func selectAllVisible() {
        selectedIDs = Set(visibleMessages.map(\.id))
    }

    func clearSelection() {
        selectedIDs.removeAll()
        isSelecting = false
    }

    /// 把选中的消息标记为已读。只更新已读状态，不删除消息。
    func markReadSelected(isOffline: Bool = false) async {
        guard !selectedIDs.isEmpty else { return }
        let ids = Array(selectedIDs)
        if isOffline {
            center.enqueueDraft(OfflineDraft(
                serviceID: "chuanyan",
                kind: .chuanyanMarkRead,
                title: "标记已读 \(ids.count) 条消息",
                payload: ["ids": ids.joined(separator: "\u{1F}")]
            ))
            markLocallyRead(selectedIDs)
            selectedIDs.removeAll()
            await saveCache()
            return
        }
        isBatchBusy = true
        defer { isBatchBusy = false }
        do {
            try await client.markRead(ids: ids)
            markLocallyRead(selectedIDs)
            selectedIDs.removeAll()
            await saveCache()
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
            center.reportError(error, for: "chuanyan")
        }
    }

    func deleteSelected(isOffline: Bool = false) async {
        guard !selectedIDs.isEmpty, let topic = selectedTopic else { return }
        let targets = visibleMessages.filter { selectedIDs.contains($0.id) }
        if isOffline {
            for message in targets {
                let name = message.title.flatMap { $0.isEmpty ? nil : $0 } ?? topic
                center.enqueueDraft(
                    OfflineDraft(
                        serviceID: "chuanyan",
                        kind: .chuanyanDelete,
                        title: "删除消息：\(name)",
                        payload: ["topic": message.topic ?? topic, "id": message.id]
                    ))
            }
            messages.removeAll { selectedIDs.contains($0.id) }
            searchResults.removeAll { selectedIDs.contains($0.id) }
            selectedIDs.removeAll()
            await saveCache()
            return
        }
        isBatchBusy = true
        defer { isBatchBusy = false }
        do {
            for message in targets {
                try await client.delete(topic: message.topic ?? topic, id: message.id)
            }
            messages.removeAll { selectedIDs.contains($0.id) }
            searchResults.removeAll { selectedIDs.contains($0.id) }
            selectedIDs.removeAll()
            await saveCache()
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
            center.reportError(error, for: "chuanyan")
        }
    }

    func markAllRead(isOffline: Bool = false) async {
        guard let topic = selectedTopic else { return }
        let unreadIDs = messages.filter { !$0.isRead }.map(\.id)
        guard !unreadIDs.isEmpty else { return }
        if isOffline {
            center.enqueueDraft(OfflineDraft(
                serviceID: "chuanyan",
                kind: .chuanyanMarkRead,
                title: "标记已读 \(unreadIDs.count) 条消息",
                payload: ["ids": unreadIDs.joined(separator: "\u{1F}")]
            ))
            markLocallyRead(Set(unreadIDs))
            await saveCache()
            return
        }
        do {
            try await client.markRead(ids: unreadIDs)
            for index in messages.indices {
                messages[index] = withRead(messages[index], true)
            }
            if searchResults.contains(where: { $0.topic == topic }) {
                for index in searchResults.indices where searchResults[index].topic == topic {
                    searchResults[index] = withRead(searchResults[index], true)
                }
            }
            await saveCache()
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
            center.reportError(error, for: "chuanyan")
        }
    }

    func delete(_ message: ChuanyanMessage, isOffline: Bool = false) async {
        guard let topic = message.topic ?? selectedTopic else { return }
        if isOffline {
            let name = message.title.flatMap { $0.isEmpty ? nil : $0 } ?? topic
            center.enqueueDraft(
                OfflineDraft(
                    serviceID: "chuanyan",
                    kind: .chuanyanDelete,
                    title: "删除消息：\(name)",
                    payload: ["topic": topic, "id": message.id]
                ))
            messages.removeAll { $0.id == message.id }
            searchResults.removeAll { $0.id == message.id }
            await saveCache()
            return
        }
        do {
            try await client.delete(topic: topic, id: message.id)
            messages.removeAll { $0.id == message.id }
            searchResults.removeAll { $0.id == message.id }
            await saveCache()
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
            center.reportError(error, for: "chuanyan")
        }
    }

    /// 发布消息。成功返回 nil，失败返回错误文案。
    func publish(_ draft: ChuanyanPublishDraft, isOffline: Bool = false) async -> String? {
        let trimmedTopic = draft.topic.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedMessage = draft.message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTopic.isEmpty else { return "请选择一个主题" }
        guard !trimmedMessage.isEmpty else { return "消息内容不能为空" }
        var normalized = draft
        normalized.topic = trimmedTopic
        normalized.message = trimmedMessage
        normalized.title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if let click = draft.click?.trimmingCharacters(in: .whitespacesAndNewlines), !click.isEmpty {
            normalized.click = click
        } else {
            normalized.click = nil
        }
        if let key = draft.idempotencyKey?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty {
            normalized.idempotencyKey = key
        } else {
            normalized.idempotencyKey = nil
        }
        if isOffline {
            // 补发可能遇到超时重试；离线入队时补一个幂等键，让服务端能去重。
            if normalized.idempotencyKey == nil { normalized.idempotencyKey = UUID().uuidString }
            center.enqueueDraft(OfflineDraft(
                serviceID: "chuanyan",
                kind: .chuanyanPublish,
                title: "发布消息：\(normalized.topic)",
                payload: [
                    "topic": normalized.topic,
                    "title": normalized.title,
                    "message": normalized.message,
                    "priority": String(normalized.priority),
                    "kind": normalized.kind,
                    "tags": normalized.tags.joined(separator: "\u{1F}"),
                    "click": normalized.click ?? "",
                    "idempotency_key": normalized.idempotencyKey ?? "",
                ]
            ))
            return nil
        }
        do {
            try await client.publish(normalized)
            if selectedTopic == trimmedTopic {
                await loadMessages()
            } else {
                await selectTopic(trimmedTopic)
            }
            return nil
        } catch {
            let text = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
            center.reportError(error, for: "chuanyan")
            return text
        }
    }

    private func markLocallyRead(_ ids: Set<String>) {
        for index in messages.indices where ids.contains(messages[index].id) {
            messages[index] = withRead(messages[index], true)
        }
        for index in searchResults.indices where ids.contains(searchResults[index].id) {
            searchResults[index] = withRead(searchResults[index], true)
        }
    }

    private func withRead(_ message: ChuanyanMessage, _ read: Bool) -> ChuanyanMessage {
        var copy = message
        copy.read = read
        return copy
    }

    private func saveCache() async {
        let snapshot = ChuanyanSnapshot(
            topics: topics,
            selectedTopic: selectedTopic,
            messages: messages
        )
        await center.cache.save(snapshot, serviceID: "chuanyan")
    }
}

// MARK: - 令牌管理与发布增强

struct ChuanyanTokenMeta: Codable, Identifiable, Sendable {
    var id: Int64
    var name: String
    var prefix: String?
    var permissions: [String]
    var topicPatterns: [String]?
    var isAdmin: Bool?
    var createdAt: Int64?
    var lastUsedAt: Int64?
    var revokedAt: Int64?

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case prefix
        case permissions
        case topicPatterns = "topic_patterns"
        case isAdmin = "is_admin"
        case createdAt = "created_at"
        case lastUsedAt = "last_used_at"
        case revokedAt = "revoked_at"
    }

    var permissionTitle: String {
        permissions.isEmpty ? "无" : permissions.joined(separator: " · ")
    }
}

struct ChuanyanCreatedToken: Codable, Sendable {
    var token: String
    var id: Int64?
    var name: String?
}

struct ChuanyanPublishDraft: Sendable {
    var topic: String
    var title: String
    var message: String
    var priority: Int
    var kind: String
    var tags: [String]
    var click: String?
    var idempotencyKey: String?
}
