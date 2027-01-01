import Foundation
import ZhongmiaoCore

struct QiansiClient: Sendable {

    private let http: IntegrationHTTP

    init(baseURL: URL, token: String?) {
        self.http = IntegrationHTTP(baseURL: baseURL, basePath: "/api/v1", token: token)
    }

    func people(query: String = "") async throws -> [QiansiPerson] {
        var items = [URLQueryItem(name: "limit", value: "50")]
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            items.append(URLQueryItem(name: "q", value: trimmed))
        }
        return try await getList("/people", query: items, keys: ["people", "items"])
    }

    func anniversaries() async throws -> [QiansiAnniversary] {
        try await getList("/anniversaries", keys: ["anniversaries", "items"])
    }

    func upcomingReminders(days: Int = 30) async throws -> [QiansiReminder] {
        try await getList(
            "/reminders/upcoming",
            query: [URLQueryItem(name: "days", value: String(days))],
            keys: ["reminders", "items"]
        )
    }

    func events(from: Date, to: Date) async throws -> [QiansiEvent] {
        try await getList(
            "/events",
            query: [
                URLQueryItem(name: "from", value: QiansiLocalDate.dayString(from)),
                URLQueryItem(name: "to", value: QiansiLocalDate.dayString(to)),
                URLQueryItem(name: "limit", value: "50"),
            ],
            keys: ["events", "items"]
        )
    }

    func dashboard() async throws -> QiansiStats {
        let data = try await http.data("/dashboard/stats")
        do {
            return try JSONDecoder().decode(QiansiStats.self, from: data)
        } catch {
            throw IntegrationAPIError.decoding("牵丝看板：\(error.localizedDescription)")
        }
    }

    /// 月度活跃统计（GET /api/v1/dashboard/by-month）。
    func statsByMonth(months: Int = 12) async throws -> [QiansiMonthStat] {
        let data = try await http.data(
            "/dashboard/by-month",
            query: [URLQueryItem(name: "months", value: String(months))]
        )
        do {
            return try JSONDecoder().decode([QiansiMonthStat].self, from: data)
        } catch {
            throw IntegrationAPIError.decoding("牵丝月度统计：\(error.localizedDescription)")
        }
    }

    /// 关系等级分布（GET /api/v1/dashboard/grade-distribution）。
    func gradeDistribution() async throws -> [QiansiGradeDist] {
        let data = try await http.data("/dashboard/grade-distribution")
        do {
            return try JSONDecoder().decode([QiansiGradeDist].self, from: data)
        } catch {
            throw IntegrationAPIError.decoding("牵丝关系分布：\(error.localizedDescription)")
        }
    }

    /// 智能建议（GET /api/v1/dashboard/suggestions）。
    func suggestions() async throws -> [QiansiSuggestion] {
        let data = try await http.data("/dashboard/suggestions")
        do {
            return try JSONDecoder().decode([QiansiSuggestion].self, from: data)
        } catch {
            throw IntegrationAPIError.decoding("牵丝智能建议：\(error.localizedDescription)")
        }
    }

    /// 全局时间线（GET /api/v1/dashboard/timeline）。
    func globalTimeline(limit: Int = 12) async throws -> [QiansiTimelineItem] {
        let data = try await http.data(
            "/dashboard/timeline",
            query: [URLQueryItem(name: "limit", value: String(limit))]
        )
        do {
            return try JSONDecoder().decode([QiansiTimelineItem].self, from: data)
        } catch {
            throw IntegrationAPIError.decoding("牵丝时间线：\(error.localizedDescription)")
        }
    }

    func completeReminder(id: String) async throws {
        try await http.send(
            "/reminders/\(id)/done",
            method: "POST",
            body: Data("{}".utf8)
        )
    }

    func createAnniversary(
        title: String,
        date: String,
        personID: String?,
        isLunar: Bool,
        repeatYearly: Bool,
        remindDays: [Int]
    ) async throws -> QiansiAnniversary {
        let body = try JSONEncoder().encode(
            AnniversaryBody(
                person_id: personID,
                title: title,
                date: date,
                is_lunar: isLunar,
                repeat_yearly: repeatYearly,
                remind_days: remindDays.sorted().map(String.init).joined(separator: ",")
            )
        )
        return try await post("/anniversaries", body: body)
    }

    func createEvent(
        title: String,
        date: String,
        participantIDs: [String],
        location: String
    ) async throws -> QiansiEvent {
        let body = try JSONEncoder().encode(
            EventBody(
                title: title,
                event_date: date,
                participant_ids: participantIDs,
                locations: location.isEmpty ? [] : [location]
            )
        )
        return try await post("/events", body: body)
    }

    /// 改纪念日。服务端的 UPDATE 是全量覆盖，不带的列会被写空，
    /// 所以调用方必须把原值一起带回来，只改想改的字段。
    func updateAnniversary(
        id: String,
        title: String,
        date: String,
        personID: String?,
        isLunar: Bool,
        repeatYearly: Bool,
        remindDays: [Int]
    ) async throws -> QiansiAnniversary {
        let body = try JSONEncoder().encode(
            AnniversaryBody(
                person_id: personID,
                title: title,
                date: date,
                is_lunar: isLunar,
                repeat_yearly: repeatYearly,
                remind_days: remindDays.sorted().map(String.init).joined(separator: ",")
            )
        )
        return try await put("/anniversaries/\(id)", body: body)
    }

    /// 归档纪念日（服务端是软删除，置 deleted_at）。
    func archiveAnniversary(id: String) async throws {
        try await http.send("/anniversaries/\(id)", method: "DELETE")
    }

    /// 归档约会。
    func archiveEvent(id: String) async throws {
        try await http.send("/events/\(id)", method: "DELETE")
    }

    /// 改约会。
    ///
    /// `PUT /events/{id}` 是整行覆盖：不带的列会被写空，派生列原样回传又会被当成新输入。
    /// 所以先读完整对象，只替换表单管理的字段，其余（类型、礼金、备注等）按原值回写。
    func updateEvent(
        id: String,
        title: String,
        date: String,
        participantIDs: [String],
        location: String,
        summary: String
    ) async throws -> QiansiEvent {
        let data = try await http.data("/events/\(id)")
        guard var object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw IntegrationAPIError.decoding("牵丝约会详情不是 JSON 对象")
        }

        let expenses = object["expenses"] as? [[String: Any]] ?? []
        let bills = object["bills"] as? [[String: Any]] ?? []
        let ownExpenseID = object["expense_transaction_id"] as? String

        object["title"] = title
        object["event_date"] = date
        object["participant_ids"] = participantIDs
        object["summary"] = summary
        // 地点未改动就保留原来的多地点结构；改过才替换成单条。
        let existingLocation =
            (object["location"] as? String)
            ?? ((object["locations"] as? [String]) ?? []).joined(separator: " · ")
        let trimmedLocation = location.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedLocation != existingLocation {
            object["locations"] = trimmedLocation.isEmpty ? [] : [trimmedLocation]
            object["location"] = trimmedLocation
        }

        // 读取时算出来的派生字段不回传，否则服务端会按错误口径重算或误判「有账单」。
        for key in [
            "participants", "expenses", "bills", "type_name", "type_color",
            "bill_count", "created_at", "updated_at", "expense_transaction_id",
            "gift_transaction_id",
        ] {
            object.removeValue(forKey: key)
        }

        // 开销：有关联账单时以账单为准，不回传金额；否则只回写事件自己认领的那笔。
        object.removeValue(forKey: "expense_fen")
        object.removeValue(forKey: "expense_person_id")
        if bills.isEmpty,
            let own = expenses.first(where: { ($0["id"] as? String) == ownExpenseID })
        {
            object["expense_fen"] = own["amount_fen"] as? Int ?? 0
            if let person = own["person_id"] as? String, !person.isEmpty {
                object["expense_person_id"] = person
            }
        }

        let body = try JSONSerialization.data(withJSONObject: object)
        let response = try await http.data("/events/\(id)", method: "PUT", body: body)
        do {
            return try JSONDecoder().decode(QiansiEvent.self, from: response)
        } catch {
            throw IntegrationAPIError.decoding("牵丝编辑约会：\(error.localizedDescription)")
        }
    }

    /// 编辑联系人。
    ///
    /// `PUT /people/{id}` 是整行覆盖，只带改过的字段会把其余列清空；
    /// 所以先取服务端的完整对象，只替换表单管理的字段，再整份回写。
    func updatePerson(_ person: QiansiPerson) async throws -> QiansiPerson {
        var object = try await rawPerson(id: person.id)
        object["name"] = person.name
        object["nickname"] = person.nickname ?? ""
        object["gender"] = person.gender ?? ""
        object["birthday"] = person.birthday ?? ""
        object["birthday_is_lunar"] = person.birthdayIsLunar ?? false
        object["phone"] = person.phone ?? ""
        object["wechat"] = person.wechat ?? ""
        object["location"] = person.location ?? ""
        object["notes"] = person.notes ?? ""
        object["grade"] = person.grade ?? 0
        // PUT 是整行覆盖：圈子的写入口是 category_ids，读取只给 categories。
        // 不把读到的圈子 id 带回去，保存一次就会把人从所有圈子里移出。
        if let categories = object["categories"] as? [[String: Any]] {
            object["category_ids"] = categories.compactMap { $0["id"] as? Int }
        }
        object.removeValue(forKey: "stats")
        object.removeValue(forKey: "introduced_by_name")

        let body = try JSONSerialization.data(withJSONObject: object)
        let data = try await http.data("/people/\(person.id)", method: "PUT", body: body)
        do {
            return try JSONDecoder().decode(QiansiPerson.self, from: data)
        } catch {
            throw IntegrationAPIError.decoding("牵丝编辑联系人：\(error.localizedDescription)")
        }
    }

    // MARK: - 全局搜索

    func search(query: String, limit: Int = 8) async throws -> [QiansiSearchResult] {
        try await getList(
            "/search",
            query: [
                URLQueryItem(name: "q", value: query),
                URLQueryItem(name: "limit", value: String(limit)),
            ],
            keys: ["results", "items"]
        )
    }

    // MARK: - 提醒

    func createReminder(title: String, dueAt: String, personID: String?) async throws -> QiansiReminder {
        let body = try JSONEncoder().encode(
            ReminderBody(person_id: personID, title: title, due_at: dueAt)
        )
        return try await post("/reminders", body: body)
    }

    func deleteReminder(id: String) async throws {
        try await http.send("/reminders/\(id)", method: "DELETE")
    }

    // MARK: - 联系人详情

    func personTimeline(id: String) async throws -> [QiansiTimelineItem] {
        try await getList("/people/\(id)/timeline", keys: ["timeline", "items"])
    }

    func personIntimacy(id: String) async throws -> QiansiIntimacy {
        let data = try await http.data("/people/\(id)/intimacy")
        do {
            return try JSONDecoder().decode(QiansiIntimacy.self, from: data)
        } catch {
            throw IntegrationAPIError.decoding("牵丝亲密度：\(error.localizedDescription)")
        }
    }

    func personIntroPath(id: String) async throws -> QiansiIntroPath {
        let data = try await http.data("/people/\(id)/intro-path")
        do {
            return try JSONDecoder().decode(QiansiIntroPath.self, from: data)
        } catch {
            throw IntegrationAPIError.decoding("牵丝认识路径：\(error.localizedDescription)")
        }
    }

    func personFields(id: String) async throws -> [QiansiPersonField] {
        try await getList("/people/\(id)/fields", keys: ["fields", "items"])
    }

    private func rawPerson(id: String) async throws -> [String: Any] {
        let data = try await http.data("/people/\(id)")
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw IntegrationAPIError.decoding("牵丝联系人详情不是 JSON 对象")
        }
        if let person = root["person"] as? [String: Any] { return person }
        return root
    }

    private struct AnniversaryBody: Encodable {
        let person_id: String?
        let title: String
        let date: String
        let is_lunar: Bool
        let repeat_yearly: Bool
        let remind_days: String
    }

    private struct EventBody: Encodable {
        let title: String
        let event_date: String
        let participant_ids: [String]
        let locations: [String]
    }

    private struct ReminderBody: Encodable {
        let person_id: String?
        let title: String
        let due_at: String
        let ref_type = "custom"
    }

    /// 导出联系人 vCard（text/vcard 原文）。
    func exportVCard() async throws -> String {
        let data = try await http.data("/people/export/vcard", timeout: 60)
        guard let text = String(data: data, encoding: .utf8), !text.isEmpty else {
            throw IntegrationAPIError.decoding("牵丝 vCard 导出内容为空")
        }
        return text
    }

    /// 导入 vCard 文本；返回导入与跳过数量。
    func importVCard(_ text: String) async throws -> QiansiVCardImportResult {
        let body = try JSONEncoder().encode(["text": text])
        return try await post("/people/import/vcard", body: body)
    }

    /// 将 from 联系人的往来合并到 target。
    func mergePerson(from: String, into target: String) async throws {
        let body = try JSONEncoder().encode(["from": from])
        _ = try await http.data("/people/\(target)/merge", method: "POST", body: body)
    }

    /// 见面总览（最久没见的排最前）。
    func meetingOverview() async throws -> [QiansiMeetingOverviewRow] {
        let data = try await http.data("/meetings/overview")
        do {
            return try JSONDecoder().decode([QiansiMeetingOverviewRow].self, from: data)
        } catch {
            throw IntegrationAPIError.decoding("牵丝见面总览：\(error.localizedDescription)")
        }
    }

    private func getList<T: Decodable>(
        _ path: String,
        query: [URLQueryItem] = [],
        keys: [String]
    ) async throws -> [T] {
        let data = try await http.data(path, query: query)
        return try decodeList(data, path: path, keys: keys)
    }

    private func post<T: Decodable>(_ path: String, body: Data) async throws -> T {
        let data = try await http.data(path, method: "POST", body: body)
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw IntegrationAPIError.decoding("牵丝 \(path)：\(error.localizedDescription)")
        }
    }

    private func put<T: Decodable>(_ path: String, body: Data) async throws -> T {
        let data = try await http.data(path, method: "PUT", body: body)
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw IntegrationAPIError.decoding("牵丝 \(path)：\(error.localizedDescription)")
        }
    }

    private func decodeList<T: Decodable>(_ data: Data, path: String, keys: [String]) throws -> [T] {
        let decoder = JSONDecoder()
        if let list = try? decoder.decode([T].self, from: data) {
            return list
        }
        if let object = try? decoder.decode([String: [T]].self, from: data) {
            for key in keys {
                if let list = object[key] { return list }
            }
            if let list = object.values.first { return list }
        }
        if data == Data("null".utf8) { return [] }
        throw IntegrationAPIError.decoding("牵丝 \(path) 列表格式不符")
    }
}
