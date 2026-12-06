import Foundation
import ZhongmiaoCore

struct ShenshiClient: Sendable {

    private let http: IntegrationHTTP

    init(baseURL: URL, token: String) {
        self.http = IntegrationHTTP(baseURL: baseURL, basePath: "/api", token: token)
    }

    func tasks(smart: String) async throws -> [ShenshiTask] {
        let data = try await http.data(
            "/tasks",
            query: [
                URLQueryItem(name: "smart", value: smart),
                URLQueryItem(name: "limit", value: "50")
            ]
        )
        do {
            return try JSONDecoder().decode(ShenshiTasksResponse.self, from: data).tasks
        } catch {
            throw IntegrationAPIError.decoding("慎始任务：\(error.localizedDescription)")
        }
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

    func checkHabit(id: Int64) async throws {
        try await http.send("/habits/\(id)/check", method: "POST", body: Data("{}".utf8))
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
            "clientId": clientID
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
            "dueDate": dueDate ?? NSNull()
        ]
        return try await taskRequest("/tasks/\(id)", method: "PATCH", body: body, label: "慎始编辑任务")
    }

    func deleteTask(id: Int64) async throws {
        try await http.send("/tasks/\(id)", method: "DELETE")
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
