import Foundation
import ZhongmiaoCore

struct YuexiClient: Sendable {

    private let http: IntegrationHTTP

    init(baseURL: URL, cookie: String) {
        self.http = IntegrationHTTP(
            baseURL: baseURL,
            basePath: "",
            cookie: cookie,
            // 月汐的写接口是表单端点，成功后 303 重定向回页面。
            allowsRedirect: true
        )
    }

    func status() async throws -> YuexiNotificationStatus {
        let data = try await http.data("/api/notification/status")
        do {
            return try JSONDecoder().decode(YuexiNotificationStatus.self, from: data)
        } catch {
            throw IntegrationAPIError.decoding("月汐提醒状态：\(error.localizedDescription)")
        }
    }

    func anomalies() async throws -> [YuexiAnomaly] {
        let data = try await http.data("/api/anomaly")
        // 服务端在没有异常时返回 JSON null（nil slice 直接编码成 null），
        // 按数组解码会报「未能读取数据，因为数据丢失」，把整页都拖垮。
        let text = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if text == "null" { return [] }
        do {
            return try JSONDecoder().decode([YuexiAnomaly].self, from: data)
        } catch {
            throw IntegrationAPIError.decoding("月汐异常提示：\(error.localizedDescription)")
        }
    }

    /// 某个月的经期记录、预测区间与人员。
    func records(year: Int, month: Int) async throws -> YuexiRecords {
        let data = try await http.data(
            "/api/records",
            query: [
                URLQueryItem(name: "year", value: String(year)),
                URLQueryItem(name: "month", value: String(month))
            ]
        )
        do {
            return try JSONDecoder().decode(YuexiRecords.self, from: data)
        } catch {
            throw IntegrationAPIError.decoding("月汐记录：\(error.localizedDescription)")
        }
    }

    /// 记一次经期。走 JSON 写接口，不再依赖表单 + 303。
    func createRecord(
        personID: Int64,
        startDate: String,
        endDate: String?,
        note: String
    ) async throws -> YuexiRecord {
        var body: [String: Any] = [
            "person_id": personID,
            "start_date": startDate,
            "note": note
        ]
        body["end_date"] = endDate ?? ""
        let data = try await http.data(
            "/api/records",
            method: "POST",
            body: try JSONSerialization.data(withJSONObject: body)
        )
        do {
            return try JSONDecoder().decode(YuexiRecord.self, from: data)
        } catch {
            throw IntegrationAPIError.decoding("月汐新增记录：\(error.localizedDescription)")
        }
    }

    func updateRecord(id: Int64, startDate: String, endDate: String?, note: String) async throws {
        let body: [String: Any] = [
            "start_date": startDate,
            "end_date": endDate ?? "",
            "note": note
        ]
        try await http.send(
            "/api/records/\(id)",
            method: "PUT",
            body: try JSONSerialization.data(withJSONObject: body)
        )
    }

    func deleteRecord(id: Int64) async throws {
        try await http.send("/api/records/\(id)", method: "DELETE")
    }

    /// 添加记录人（谁在记）。JSON 写接口。
    func createPerson(name: String, cycleLength: Int, periodLength: Int) async throws -> YuexiPerson {
        let body: [String: Any] = [
            "name": name,
            "cycle_length": cycleLength,
            "period_length": periodLength
        ]
        let data = try await http.data(
            "/api/persons",
            method: "POST",
            body: try JSONSerialization.data(withJSONObject: body)
        )
        do {
            return try JSONDecoder().decode(YuexiPerson.self, from: data)
        } catch {
            throw IntegrationAPIError.decoding("月汐新增记录人：\(error.localizedDescription)")
        }
    }

    func updatePerson(id: Int64, name: String, cycleLength: Int, periodLength: Int) async throws {
        let body: [String: Any] = [
            "name": name,
            "cycle_length": cycleLength,
            "period_length": periodLength
        ]
        try await http.send(
            "/api/persons/\(id)",
            method: "PUT",
            body: try JSONSerialization.data(withJSONObject: body)
        )
    }

    func deletePerson(id: Int64) async throws {
        try await http.send("/api/persons/\(id)", method: "DELETE")
    }

    /// 按人聚合的周期统计。键为人员 ID 的字符串。
    func stats() async throws -> [String: YuexiCycleStats] {
        let data = try await http.data("/api/stats")
        do {
            return try JSONDecoder().decode([String: YuexiCycleStats].self, from: data)
        } catch {
            throw IntegrationAPIError.decoding("月汐统计：\(error.localizedDescription)")
        }
    }

    // MARK: - 每日记录

    func dailyLogs(personID: Int64) async throws -> [YuexiDailyLog] {
        let data = try await http.data(
            "/api/daily",
            query: [URLQueryItem(name: "person_id", value: String(personID))]
        )
        let text = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if text == "null" { return [] }
        do {
            return try JSONDecoder().decode([YuexiDailyLog].self, from: data)
        } catch {
            throw IntegrationAPIError.decoding("月汐每日记录：\(error.localizedDescription)")
        }
    }

    func saveDailyLog(
        personID: Int64,
        date: String,
        flowLevel: Int?,
        symptoms: String,
        note: String,
        weight: Double?,
        temperature: Double?
    ) async throws {
        var body: [String: Any] = [
            "date": date,
            "symptoms": symptoms,
            "note": note
        ]
        body["flow_level"] = flowLevel ?? NSNull()
        body["weight"] = weight ?? NSNull()
        body["temperature"] = temperature ?? NSNull()
        try await http.send(
            "/api/daily",
            query: [URLQueryItem(name: "person_id", value: String(personID))],
            method: "POST",
            body: try JSONSerialization.data(withJSONObject: body)
        )
    }

    func deleteDailyLog(personID: Int64, date: String) async throws {
        try await http.send(
            "/api/daily",
            query: [
                URLQueryItem(name: "person_id", value: String(personID)),
                URLQueryItem(name: "date", value: date)
            ],
            method: "DELETE"
        )
    }

    /// 导出全部记录或指定记录人的 JSON（后端以附件形式返回）。
    func exportData(personID: Int64? = nil) async throws -> Data {
        try await http.data(
            "/export/download",
            query: personID.map { [URLQueryItem(name: "person_id", value: String($0))] } ?? []
        )
    }
}
