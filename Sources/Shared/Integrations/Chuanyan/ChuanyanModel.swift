import Foundation
import Observation
import ZhongmiaoCore

struct ChuanyanSnapshot: Codable, Sendable {
    var topics: [String]
    var selectedTopic: String?
    var messages: [ChuanyanMessage]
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
           messageID.map({ id in messages.contains { $0.id == id } }) ?? true {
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
    func markReadSelected() async {
        guard !selectedIDs.isEmpty else { return }
        let ids = Array(selectedIDs)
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

    func deleteSelected() async {
        guard !selectedIDs.isEmpty, let topic = selectedTopic else { return }
        let targets = visibleMessages.filter { selectedIDs.contains($0.id) }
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

    func markAllRead() async {
        guard let topic = selectedTopic else { return }
        let unreadIDs = messages.filter { !$0.isRead }.map(\.id)
        guard !unreadIDs.isEmpty else { return }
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

    func delete(_ message: ChuanyanMessage) async {
        guard let topic = message.topic ?? selectedTopic else { return }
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
    func publish(topic: String, title: String, message: String, priority: Int) async -> String? {
        let trimmedTopic = topic.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedMessage = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTopic.isEmpty else { return "请选择一个主题" }
        guard !trimmedMessage.isEmpty else { return "消息内容不能为空" }
        do {
            try await client.publish(
                topic: trimmedTopic,
                message: trimmedMessage,
                title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                priority: priority
            )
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
