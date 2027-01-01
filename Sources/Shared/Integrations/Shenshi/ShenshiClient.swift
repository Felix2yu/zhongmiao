import Foundation
import ZhongmiaoCore

struct ShenshiClient: Sendable {

    private let http: IntegrationHTTP

    init(baseURL: URL, token: String) {
        self.http = IntegrationHTTP(baseURL: baseURL, basePath: "/api", token: token)
    }

    /// 任务列表。`smart` 为空时按 `all` 拉全量，配合关键词、状态、优先级与日期筛选。
    func tasks(
        smart: String = "all",
        query: String = "",
        status: String? = nil,
        priority: Int? = nil,
        date: String? = nil,
        limit: Int = 50
    ) async throws -> [ShenshiTask] {
        var items = [
            URLQueryItem(name: "smart", value: smart),
            URLQueryItem(name: "limit", value: String(limit)),
        ]
        let keyword = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !keyword.isEmpty {
            items.append(URLQueryItem(name: "q", value: keyword))
        }
        if let status, !status.isEmpty {
            items.append(URLQueryItem(name: "status", value: status))
        }
        if let priority {
            items.append(URLQueryItem(name: "priority", value: String(priority)))
        }
        if let date, !date.isEmpty {
            items.append(URLQueryItem(name: "date", value: date))
        }
        let data = try await http.data("/tasks", query: items)
        do {
            return try JSONDecoder().decode(ShenshiTasksResponse.self, from: data).tasks
        } catch {
            throw IntegrationAPIError.decoding("慎始任务：\(error.localizedDescription)")
        }
    }

    /// 单条任务详情：带子任务、关联与标签。
    func taskDetail(id: Int64) async throws -> ShenshiTaskDetail {
        let data = try await http.data("/tasks/\(id)")
        do {
            return try JSONDecoder().decode(ShenshiTaskDetail.self, from: data)
        } catch {
            throw IntegrationAPIError.decoding("慎始任务详情：\(error.localizedDescription)")
        }
    }

    func addSubtask(taskID: Int64, title: String) async throws {
        let body = try JSONSerialization.data(withJSONObject: ["title": title])
        try await http.send("/tasks/\(taskID)/subtasks", method: "POST", body: body)
    }

    func setSubtaskDone(id: Int64, done: Bool) async throws {
        let body = try JSONSerialization.data(withJSONObject: ["done": done])
        try await http.send("/subtasks/\(id)", method: "PATCH", body: body)
    }

    func deleteSubtask(id: Int64) async throws {
        try await http.send("/subtasks/\(id)", method: "DELETE")
    }

    func habits() async throws -> ShenshiHabitBoard {
        let data = try await http.data("/habits")
        do {
            return try JSONDecoder().decode(ShenshiHabitBoard.self, from: data)
        } catch {
            throw IntegrationAPIError.decoding("慎始习惯：\(error.localizedDescription)")
        }
    }

    func reminders() async throws -> [ShenshiReminderHit] {
        let data = try await http.data(
            "/reminders/due",
            query: [URLQueryItem(name: "lookahead", value: "1440")]
        )
        do {
            return try JSONDecoder().decode(ShenshiRemindersResponse.self, from: data).reminders
        } catch {
            throw IntegrationAPIError.decoding("慎始提醒：\(error.localizedDescription)")
        }
    }

    /// 最近专注记录（/api/focus）。
    func focusSessions(limit: Int = 10) async throws -> [ShenshiFocusSession] {
        let data = try await http.data(
            "/focus",
            query: [URLQueryItem(name: "limit", value: String(limit))]
        )
        do {
            return try JSONDecoder().decode(ShenshiFocusResponse.self, from: data).sessions
        } catch {
            throw IntegrationAPIError.decoding("慎始专注记录：\(error.localizedDescription)")
        }
    }

    /// 最近操作历史（/api/history/activities）。
    func activities(limit: Int = 12) async throws -> [ShenshiActivity] {
        let data = try await http.data(
            "/history/activities",
            query: [URLQueryItem(name: "limit", value: String(limit))]
        )
        do {
            return try JSONDecoder().decode(ShenshiActivitiesResponse.self, from: data).activities
        } catch {
            throw IntegrationAPIError.decoding("慎始操作历史：\(error.localizedDescription)")
        }
    }

    func stats() async throws -> ShenshiStats {
        let data = try await http.data(
            "/stats",
            query: [URLQueryItem(name: "days", value: "30")]
        )
        do {
            return try JSONDecoder().decode(ShenshiStats.self, from: data)
        } catch {
            throw IntegrationAPIError.decoding("慎始统计：\(error.localizedDescription)")
        }
    }

    func setDone(taskID: Int64, completed: Bool) async throws {
        let body = try JSONEncoder().encode(DoneBody(completed: completed))
        try await http.send("/tasks/\(taskID)/done", method: "POST", body: body)
    }

    /// 打卡。`count` 为 nil 表示「加一次」（服务端 SQL 自增）；显式传值是设值语义，
    /// 离线补发必须用显式值，保证重试幂等。
    func checkHabit(id: Int64, count: Int? = nil) async throws {
        let body: Data
        if let count {
            body = try JSONEncoder().encode(["count": count])
        } else {
            body = Data("{}".utf8)
        }
        try await http.send("/habits/\(id)/check", method: "POST", body: body)
    }

    /// 新建任务。`clientId` 让服务端对重复提交（超时重试）去重。
    func createTask(
        title: String,
        notes: String,
        dueDate: String?,
        priority: Int,
        clientID: String
    ) async throws -> ShenshiTask {
        var body: [String: Any] = [
            "title": title,
            "notes": notes,
            "priority": priority,
            "clientId": clientID,
        ]
        if let dueDate { body["dueDate"] = dueDate }
        return try await taskRequest("/tasks", method: "POST", body: body, label: "慎始新建任务")
    }

    /// 编辑任务。未传日期是「不改」，显式 null 才是清空——这里统一按当前表单状态发送。
    func updateTask(
        id: Int64,
        title: String,
        notes: String,
        dueDate: String?,
        priority: Int
    ) async throws -> ShenshiTask {
        let body: [String: Any] = [
            "title": title,
            "notes": notes,
            "priority": priority,
            "dueDate": dueDate ?? NSNull(),
        ]
        return try await taskRequest("/tasks/\(id)", method: "PATCH", body: body, label: "慎始编辑任务")
    }

    func deleteTask(id: Int64) async throws {
        try await http.send("/tasks/\(id)", method: "DELETE")
    }

    // MARK: - 分组 / 清单 / 标签

    func folders() async throws -> [ShenshiFolder] {
        let data = try await http.data("/folders")
        do {
            return try JSONDecoder().decode(ShenshiFoldersResponse.self, from: data).folders
        } catch {
            throw IntegrationAPIError.decoding("慎始分组：\(error.localizedDescription)")
        }
    }

    func lists() async throws -> [ShenshiList] {
        let data = try await http.data("/lists")
        do {
            return try JSONDecoder().decode(ShenshiListsResponse.self, from: data).lists
        } catch {
            throw IntegrationAPIError.decoding("慎始清单：\(error.localizedDescription)")
        }
    }

    func tags() async throws -> [ShenshiTagSummary] {
        let data = try await http.data("/tags")
        do {
            return try JSONDecoder().decode(ShenshiTagsResponse.self, from: data).tags
        } catch {
            throw IntegrationAPIError.decoding("慎始标签：\(error.localizedDescription)")
        }
    }

    func createFolder(name: String) async throws -> ShenshiFolder {
        let body = try JSONSerialization.data(withJSONObject: ["name": name])
        let data = try await http.data("/folders", method: "POST", body: body)
        do {
            return try JSONDecoder().decode(ShenshiFolder.self, from: data)
        } catch {
            throw IntegrationAPIError.decoding("慎始新建分组：\(error.localizedDescription)")
        }
    }

    func createList(name: String) async throws -> ShenshiList {
        let body = try JSONSerialization.data(withJSONObject: ["name": name])
        let data = try await http.data("/lists", method: "POST", body: body)
        do {
            return try JSONDecoder().decode(ShenshiList.self, from: data)
        } catch {
            throw IntegrationAPIError.decoding("慎始新建清单：\(error.localizedDescription)")
        }
    }

    func createTag(name: String) async throws -> ShenshiTagSummary {
        let body = try JSONSerialization.data(withJSONObject: ["name": name])
        let data = try await http.data("/tags", method: "POST", body: body)
        do {
            return try JSONDecoder().decode(ShenshiTagSummary.self, from: data)
        } catch {
            throw IntegrationAPIError.decoding("慎始新建标签：\(error.localizedDescription)")
        }
    }

    func deleteFolder(id: Int64) async throws {
        try await http.send("/folders/\(id)", method: "DELETE")
    }

    func deleteList(id: Int64) async throws {
        try await http.send("/lists/\(id)", method: "DELETE")
    }

    func deleteTag(id: Int64) async throws {
        try await http.send("/tags/\(id)", method: "DELETE")
    }

    // MARK: - 复盘

    func reviews(limit: Int = 30) async throws -> [ShenshiReview] {
        let data = try await http.data(
            "/reviews",
            query: [URLQueryItem(name: "limit", value: String(limit))]
        )
        do {
            return try JSONDecoder().decode(ShenshiReviewsResponse.self, from: data).reviews
        } catch {
            throw IntegrationAPIError.decoding("慎始复盘列表：\(error.localizedDescription)")
        }
    }

    func review(date: String) async throws -> ShenshiReview {
        let data = try await http.data("/reviews/\(date)")
        do {
            return try JSONDecoder().decode(ShenshiReview.self, from: data)
        } catch {
            throw IntegrationAPIError.decoding("慎始复盘：\(error.localizedDescription)")
        }
    }

    func saveReview(
        date: String,
        mood: String,
        wins: String,
        blockers: String,
        tomorrow: String
    ) async throws -> ShenshiReview {
        let body = try JSONSerialization.data(withJSONObject: [
            "date": date,
            "mood": mood,
            "wins": wins,
            "blockers": blockers,
            "tomorrow": tomorrow,
        ])
        let data = try await http.data("/reviews", method: "PUT", body: body)
        do {
            return try JSONDecoder().decode(ShenshiReview.self, from: data)
        } catch {
            throw IntegrationAPIError.decoding("慎始保存复盘：\(error.localizedDescription)")
        }
    }

    /// 批量操作：complete / reopen / delete / archive / star 等，白名单由服务端校验。
    func batchTasks(ids: [Int64], action: String) async throws -> Int {
        let body = try JSONSerialization.data(withJSONObject: [
            "ids": ids,
            "action": action,
        ])
        let data = try await http.data("/tasks/batch", method: "POST", body: body)
        struct Response: Decodable { var affected: Int }
        do {
            return try JSONDecoder().decode(Response.self, from: data).affected
        } catch {
            throw IntegrationAPIError.decoding("慎始批量操作：\(error.localizedDescription)")
        }
    }

    private func taskRequest(
        _ path: String,
        method: String,
        body: [String: Any],
        label: String
    ) async throws -> ShenshiTask {
        let data = try await http.data(
            path,
            method: method,
            body: try JSONSerialization.data(withJSONObject: body)
        )
        do {
            return try JSONDecoder().decode(ShenshiTask.self, from: data)
        } catch {
            throw IntegrationAPIError.decoding("\(label)：\(error.localizedDescription)")
        }
    }

    private struct DoneBody: Encodable {
        let completed: Bool
    }
}

struct ShenshiFocusResponse: Decodable, Sendable {
    var sessions: [ShenshiFocusSession]
}

struct ShenshiActivitiesResponse: Decodable, Sendable {
    var activities: [ShenshiActivity]
}
