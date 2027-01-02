import Foundation
import Observation
import ZhongmiaoCore

@MainActor
@Observable
final class ShenshiModel {

    let service: ServiceDefinition
    let baseURL: URL
    let center: IntegrationCenter

    private(set) var snapshot: ShenshiSnapshot?
    private(set) var lastUpdated: Date?
    private(set) var isLoading = false
    private(set) var error: String?
    private(set) var busyTaskIDs: Set<Int64> = []
    private(set) var busyHabitIDs: Set<Int64> = []
    var expandedTaskID: Int64?

    // 批量选择。
    var isSelecting = false
    var selectedIDs: Set<Int64> = []
    private(set) var isBatchBusy = false

    init(service: ServiceDefinition, baseURL: URL, center: IntegrationCenter) {
        self.service = service
        self.baseURL = baseURL
        self.center = center
    }

    private var client: ShenshiClient {
        ShenshiClient(baseURL: baseURL, token: center.credential(for: "shenshi")?.bearer ?? "")
    }

    func loadCache() async {
        guard snapshot == nil else { return }
        if let cached = await center.cache.load(ShenshiSnapshot.self, serviceID: "shenshi") {
            snapshot = cached.payload
            lastUpdated = cached.fetchedAt
            await rescheduleReminders()
        }
    }

    func refreshIfNeeded() async {
        if let lastUpdated, Date().timeIntervalSince(lastUpdated) < 300 { return }
        await refresh()
    }

    func refresh() async {
        guard !isLoading else { return }
        isLoading = true
        error = nil
        do {
            async let today = client.tasks(smart: "today")
            async let overdue = client.tasks(smart: "overdue")
            async let habits = client.habits()
            async let reminders = client.reminders()
            async let focus = client.focusSessions(limit: 8)
            async let activities = client.activities(limit: 12)
            let stats = try? await client.stats()
            let board = try await habits

            let value = ShenshiSnapshot(
                today: try await today,
                overdue: try await overdue,
                habits: board.habits,
                habitStats: board.stats ?? [],
                reminders: try await reminders,
                stats: stats,
                focus: try? await focus,
                activities: try? await activities
            )
            snapshot = value
            lastUpdated = .now
            center.markValid(serviceID: "shenshi")
            await center.cache.save(value, serviceID: "shenshi")
            await rescheduleReminders()
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
            center.reportError(error, for: "shenshi")
        }
        isLoading = false
    }

    // MARK: - 批量操作

    func toggleSelection(_ task: ShenshiTask) {
        if selectedIDs.contains(task.id) {
            selectedIDs.remove(task.id)
        } else {
            selectedIDs.insert(task.id)
        }
    }

    func selectAll(_ tasks: [ShenshiTask]) {
        selectedIDs = Set(tasks.map(\.id))
    }

    func clearSelection() {
        selectedIDs.removeAll()
        isSelecting = false
    }

    /// 返回 nil 表示成功，否则是错误文案。
    func batch(_ action: String, isOffline: Bool = false) async -> String? {
        guard !selectedIDs.isEmpty else { return "未选择任务" }
        if isOffline {
            let ids = Array(selectedIDs)
            center.enqueueDraft(OfflineDraft(
                serviceID: "shenshi",
                kind: .shenshiTaskBatch,
                title: action == "delete" ? "批量删除 \(ids.count) 个任务" : "批量完成 \(ids.count) 个任务",
                payload: ["ids": ids.map(String.init).joined(separator: ","), "action": action]
            ))
            if var value = snapshot {
                if action == "delete" {
                    value.today.removeAll { ids.contains($0.id) }
                    value.overdue.removeAll { ids.contains($0.id) }
                } else if action == "complete" {
                    value.today = value.today.map { ids.contains($0.id) ? $0.withDone(true) : $0 }
                    value.overdue = value.overdue.map { ids.contains($0.id) ? $0.withDone(true) : $0 }
                }
                snapshot = value
            }
            selectedIDs.removeAll()
            return nil
        }
        isBatchBusy = true
        defer { isBatchBusy = false }
        do {
            _ = try await client.batchTasks(ids: Array(selectedIDs), action: action)
            selectedIDs.removeAll()
            await refresh()
            return nil
        } catch {
            let message = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
            center.reportError(error, for: "shenshi")
            return message
        }
    }

    func complete(_ task: ShenshiTask, completed: Bool, isOffline: Bool = false) async {
        guard !busyTaskIDs.contains(task.id) else { return }
        if isOffline {
            enqueueOffline(.shenshiTaskDone, id: task.id, title: task.title, completed: completed)
            applyOptimisticTaskDone(task.id, completed: completed)
            return
        }
        busyTaskIDs.insert(task.id)
        do {
            try await client.setDone(taskID: task.id, completed: completed)
            await refresh()
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
            center.reportError(error, for: "shenshi")
        }
        busyTaskIDs.remove(task.id)
    }

    func check(_ habit: ShenshiHabit, isOffline: Bool = false) async {
        guard !busyHabitIDs.contains(habit.id) else { return }
        if isOffline {
            enqueueOffline(.shenshiHabitCheck, id: habit.id, title: habit.name, completed: nil)
            return
        }
        busyHabitIDs.insert(habit.id)
        do {
            try await client.checkHabit(id: habit.id)
            await refresh()
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
            center.reportError(error, for: "shenshi")
        }
        busyHabitIDs.remove(habit.id)
    }

    /// 离线写入落队并展示提示。补发由 IntegrationCenter.flushOfflineDrafts 统一处理。
    private func enqueueOffline(
        _ kind: OfflineDraftKind,
        id: Int64,
        title: String,
        completed: Bool?
    ) {
        var payload = ["id": String(id), "title": title]
        if let completed { payload["completed"] = completed ? "1" : "0" }
        center.enqueueDraft(OfflineDraft(
            serviceID: "shenshi",
            kind: kind,
            title: title,
            payload: payload
        ))
    }

    /// 离线完成时翻转内存快照里的状态，让界面即时反映；联网刷新后以服务端为准。
    private func applyOptimisticTaskDone(_ id: Int64, completed: Bool) {
        guard var value = snapshot else { return }
        func flip(_ tasks: [ShenshiTask]) -> [ShenshiTask] {
            tasks.map { $0.id == id ? $0.withDone(completed) : $0 }
        }
        value.today = flip(value.today)
        value.overdue = flip(value.overdue)
        snapshot = value
    }


    /// 新建或编辑任务。返回错误文案；nil 表示已保存并刷新。
    func saveTask(
        _ task: ShenshiTask?,
        title: String,
        notes: String,
        dueDate: Date?,
        priority: Int,
        isOffline: Bool = false
    ) async -> String? {
        let day = dueDate.map(ShenshiDate.dayString(from:))
        if isOffline {
            if let task {
                center.enqueueDraft(
                    OfflineDraft(
                        serviceID: "shenshi",
                        kind: .shenshiTaskUpdate,
                        title: title,
                        payload: [
                            "id": String(task.id),
                            "title": title,
                            "notes": notes,
                            "due_date": day ?? "",
                            "priority": String(priority),
                        ]
                    ))
                return nil
            }
            center.enqueueDraft(
                OfflineDraft(
                    serviceID: "shenshi",
                    kind: .shenshiTask,
                    title: title,
                    payload: [
                        "title": title,
                        "notes": notes,
                        "due_date": day ?? "",
                        "priority": String(priority),
                        "client_id": UUID().uuidString,
                    ]
                ))
            return nil
        }
        do {
            if let task {
                _ = try await client.updateTask(
                    id: task.id,
                    title: title,
                    notes: notes,
                    dueDate: day,
                    priority: priority
                )
            } else {
                _ = try await client.createTask(
                    title: title,
                    notes: notes,
                    dueDate: day,
                    priority: priority,
                    clientID: UUID().uuidString
                )
            }
            await refresh()
            return nil
        } catch {
            let message = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
            center.reportError(error, for: "shenshi")
            return message
        }
    }

    func delete(_ task: ShenshiTask, isOffline: Bool = false) async -> String? {
        if isOffline {
            center.enqueueDraft(OfflineDraft(
                serviceID: "shenshi",
                kind: .shenshiTaskDelete,
                title: task.title,
                payload: ["id": String(task.id), "title": task.title]
            ))
            if var value = snapshot {
                value.today.removeAll { $0.id == task.id }
                value.overdue.removeAll { $0.id == task.id }
                snapshot = value
            }
            return nil
        }
        do {
            try await client.deleteTask(id: task.id)
            await refresh()
            return nil
        } catch {
            let message = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
            center.reportError(error, for: "shenshi")
            return message
        }
    }

    func habitStat(for habitID: Int64) -> ShenshiHabitStat? {
        snapshot?.habitStats.first { $0.habitId == habitID }
    }

    func rescheduleReminders() async {
        let plans: [PlannedReminder] = (snapshot?.reminders ?? []).compactMap { hit in
            guard let fireDate = ShenshiDate.parse(hit.fireAt), fireDate > .now else { return nil }
            return PlannedReminder(
                id: IntegrationReminderID.make(
                    serviceID: "shenshi",
                    kind: "due",
                    key: String(hit.ackId),
                    date: fireDate
                ),
                serviceID: "shenshi",
                title: hit.task.title,
                body: hit.dueLabel ?? "慎始提醒",
                fireDate: fireDate,
                userInfo: ["taskId": String(hit.task.id)],
                target: NativeTarget(kind: "task", identifier: String(hit.task.id))
            )
        }
        await center.syncReminders(serviceID: "shenshi", plans: plans)
    }
}
