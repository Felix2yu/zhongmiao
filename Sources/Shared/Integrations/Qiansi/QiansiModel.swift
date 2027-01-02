import Foundation
import Observation
import ZhongmiaoCore

@MainActor
@Observable
final class QiansiModel {

    enum Filter: String, CaseIterable, Identifiable {
        case reminders
        case birthdays
        case dates
        case contacts

        var id: String { rawValue }

        var title: String {
            switch self {
            case .reminders: "提醒"
            case .birthdays: "生日"
            case .dates: "约会"
            case .contacts: "联系人"
            }
        }
    }

    let service: ServiceDefinition
    let baseURL: URL
    let center: IntegrationCenter

    private(set) var snapshot: QiansiSnapshot?
    private(set) var lastUpdated: Date?
    private(set) var isLoading = false
    private(set) var error: String?
    private(set) var searchResults: [QiansiPerson]?
    var filter: Filter = .reminders
    var searchText = ""
    var expandedID: String?

    // 联系人详情按需加载。
    private(set) var personDetail: QiansiPersonDetail?
    private(set) var isLoadingPersonDetail = false
    private(set) var personDetailError: String?

    // 全局搜索。
    private(set) var globalSearchResults: [QiansiSearchResult] = []
    private(set) var isSearchingGlobal = false
    private(set) var globalSearchError: String?

    init(service: ServiceDefinition, baseURL: URL, center: IntegrationCenter) {
        self.service = service
        self.baseURL = baseURL
        self.center = center
    }

    private var client: QiansiClient {
        QiansiClient(baseURL: baseURL, token: center.credential(for: "qiansi")?.bearer)
    }

    // MARK: - 读取

    func loadCache() async {
        guard snapshot == nil else { return }
        if let cached = await center.cache.load(QiansiSnapshot.self, serviceID: "qiansi") {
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
        let to = Calendar.current.date(byAdding: .day, value: 30, to: .now) ?? .now
        do {
            async let people = client.people()
            async let anniversaries = client.anniversaries()
            async let reminders = client.upcomingReminders()
            async let events = client.events(from: .now, to: to)
            async let monthly = client.statsByMonth(months: 12)
            async let grades = client.gradeDistribution()
            async let suggestions = client.suggestions()
            async let timeline = client.globalTimeline(limit: 12)
            let stats = try? await client.dashboard()

            let value = QiansiSnapshot(
                people: try await people,
                anniversaries: try await anniversaries,
                reminders: try await reminders,
                events: try await events,
                stats: stats,
                monthly: try? await monthly,
                grades: try? await grades,
                suggestions: try? await suggestions,
                timeline: try? await timeline
            )
            snapshot = value
            lastUpdated = .now
            center.markValid(serviceID: "qiansi")
            await center.cache.save(value, serviceID: "qiansi")
            await rescheduleReminders()
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
            center.reportError(error, for: "qiansi")
        }
        isLoading = false
    }

    func searchPeople() async {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            searchResults = nil
            return
        }
        do {
            try await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            searchResults = try await client.people(query: query)
        } catch is CancellationError {
            return
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }

    /// 加载联系人详情：时间线、亲密度、认识路径与自定义字段。
    func loadPersonDetail(personID: String) async {
        guard !isLoadingPersonDetail else { return }
        isLoadingPersonDetail = true
        personDetail = nil
        personDetailError = nil
        defer { isLoadingPersonDetail = false }

        do {
            async let timelineTask = client.personTimeline(id: personID)
            async let intimacyTask = client.personIntimacy(id: personID)
            async let fieldsTask = client.personFields(id: personID)

            var detail = QiansiPersonDetail(
                timeline: try await timelineTask,
                intimacy: try await intimacyTask,
                introPath: nil,
                introPathError: nil,
                fields: try await fieldsTask
            )
            // 认识路径依赖服务端「我是谁」设置，未设置时会返回 400，单独降级不影响其余内容。
            do {
                detail.introPath = try await client.personIntroPath(id: personID)
            } catch {
                detail.introPathError =
                    (error as? IntegrationAPIError)?.userMessage
                    ?? error.localizedDescription
            }
            personDetail = detail
        } catch {
            personDetailError =
                (error as? IntegrationAPIError)?.userMessage
                ?? error.localizedDescription
            center.reportError(error, for: "qiansi")
        }
    }

    /// 跨模块全局搜索。
    func searchGlobal(_ query: String) async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            globalSearchResults = []
            globalSearchError = nil
            return
        }
        isSearchingGlobal = true
        globalSearchError = nil
        defer { isSearchingGlobal = false }
        do {
            globalSearchResults = try await client.search(query: trimmed)
        } catch {
            globalSearchResults = []
            globalSearchError =
                (error as? IntegrationAPIError)?.userMessage
                ?? error.localizedDescription
        }
    }

    func createReminder(
        title: String,
        dueAt: Date,
        personID: String?,
        isOffline: Bool = false
    ) async -> Bool {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            error = "提醒标题不能为空"
            return false
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        let dueText = formatter.string(from: dueAt)
        if isOffline {
            center.enqueueDraft(OfflineDraft(
                serviceID: "qiansi",
                kind: .qiansiReminderCreate,
                title: "提醒：\(trimmed)",
                payload: ["title": trimmed, "due_at": dueText, "person_id": personID ?? ""]
            ))
            return true
        }
        do {
            _ = try await client.createReminder(
                title: trimmed,
                dueAt: dueText,
                personID: personID
            )
            await refresh()
            return true
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
            center.reportError(error, for: "qiansi")
            return false
        }
    }

    /// 删除自定义提醒。派生提醒（纪念日/承诺/联系节奏）后端不允许删除。
    func deleteReminder(id: String, isOffline: Bool = false) async -> Bool {
        if isOffline {
            let title = snapshot?.reminders.first { $0.id == id }?.title ?? "提醒"
            center.enqueueDraft(OfflineDraft(
                serviceID: "qiansi",
                kind: .qiansiReminderDelete,
                title: "删除提醒：\(title)",
                payload: ["id": id]
            ))
            if var value = snapshot {
                value.reminders.removeAll { $0.id == id }
                snapshot = value
                await center.cache.save(value, serviceID: "qiansi")
            }
            await rescheduleReminders()
            return true
        }
        do {
            try await client.deleteReminder(id: id)
            if var value = snapshot {
                value.reminders.removeAll { $0.id == id }
                snapshot = value
                await center.cache.save(value, serviceID: "qiansi")
            }
            await rescheduleReminders()
            return true
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
            center.reportError(error, for: "qiansi")
            return false
        }
    }

    // MARK: - 写操作

    func complete(reminderID: String, isOffline: Bool = false) async {
        if isOffline {
            let title = snapshot?.reminders.first { $0.id == reminderID }?.title ?? "提醒"
            center.enqueueDraft(OfflineDraft(
                serviceID: "qiansi",
                kind: .qiansiReminderDone,
                title: "完成提醒：\(title)",
                payload: ["id": reminderID]
            ))
            if var value = snapshot {
                value.reminders.removeAll { $0.id == reminderID }
                snapshot = value
                await center.cache.save(value, serviceID: "qiansi")
            }
            await rescheduleReminders()
            return
        }
        do {
            try await client.completeReminder(id: reminderID)
            if var value = snapshot {
                value.reminders.removeAll { $0.id == reminderID }
                snapshot = value
                await center.cache.save(value, serviceID: "qiansi")
            }
            await rescheduleReminders()
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
            center.reportError(error, for: "qiansi")
        }
    }

    func createAnniversary(
        title: String,
        date: Date,
        personID: String?,
        isLunar: Bool,
        repeatYearly: Bool,
        remindDays: [Int],
        isOffline: Bool = false
    ) async -> Bool {
        let day = QiansiLocalDate.dayString(date)
        if isOffline {
            center.enqueueDraft(OfflineDraft(
                serviceID: "qiansi",
                kind: .qiansiAnniversaryCreate,
                title: "纪念日：\(title)",
                payload: Self.anniversaryPayload(
                    id: nil,
                    title: title,
                    date: day,
                    personID: personID,
                    isLunar: isLunar,
                    repeatYearly: repeatYearly,
                    remindDays: remindDays
                )
            ))
            return true
        }
        do {
            _ = try await client.createAnniversary(
                title: title,
                date: day,
                personID: personID,
                isLunar: isLunar,
                repeatYearly: repeatYearly,
                remindDays: remindDays
            )
            await refresh()
            return true
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
            center.reportError(error, for: "qiansi")
            return false
        }
    }

    /// 改纪念日。服务端是全量覆盖，未改动的字段按原值一起带回去。
    func updateAnniversary(
        _ original: QiansiAnniversary,
        title: String,
        date: Date,
        personID: String?,
        isLunar: Bool,
        repeatYearly: Bool,
        remindDays: [Int],
        isOffline: Bool = false
    ) async -> Bool {
        let day = QiansiLocalDate.dayString(date)
        if isOffline {
            center.enqueueDraft(OfflineDraft(
                serviceID: "qiansi",
                kind: .qiansiAnniversaryUpdate,
                title: "修改纪念日：\(title)",
                payload: Self.anniversaryPayload(
                    id: original.id,
                    title: title,
                    date: day,
                    personID: personID,
                    isLunar: isLunar,
                    repeatYearly: repeatYearly,
                    remindDays: remindDays
                )
            ))
            return true
        }
        do {
            _ = try await client.updateAnniversary(
                id: original.id,
                title: title,
                date: day,
                personID: personID,
                isLunar: isLunar,
                repeatYearly: repeatYearly,
                remindDays: remindDays
            )
            await refresh()
            return true
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
            center.reportError(error, for: "qiansi")
            return false
        }
    }

    /// 归档纪念日。
    func archiveAnniversary(id: String, isOffline: Bool = false) async -> Bool {
        if isOffline {
            let title = anniversary(id: id)?.title ?? "纪念日"
            center.enqueueDraft(OfflineDraft(
                serviceID: "qiansi",
                kind: .qiansiAnniversaryArchive,
                title: "归档纪念日：\(title)",
                payload: ["id": id]
            ))
            if var value = snapshot {
                value.anniversaries.removeAll { $0.id == id }
                snapshot = value
                await center.cache.save(value, serviceID: "qiansi")
            }
            await rescheduleReminders()
            return true
        }
        do {
            try await client.archiveAnniversary(id: id)
            await refresh()
            return true
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
            center.reportError(error, for: "qiansi")
            return false
        }
    }

    /// 归档约会。
    func archiveEvent(id: String, isOffline: Bool = false) async -> Bool {
        if isOffline {
            let title = event(id: id)?.title ?? "约会"
            center.enqueueDraft(OfflineDraft(
                serviceID: "qiansi",
                kind: .qiansiEventArchive,
                title: "归档约会：\(title)",
                payload: ["id": id]
            ))
            if var value = snapshot {
                value.events.removeAll { $0.id == id }
                snapshot = value
                await center.cache.save(value, serviceID: "qiansi")
            }
            await rescheduleReminders()
            return true
        }
        do {
            try await client.archiveEvent(id: id)
            await refresh()
            return true
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
            center.reportError(error, for: "qiansi")
            return false
        }
    }

    /// 按 id 找原始纪念日（编辑时要按原始记录回写）。
    func anniversary(id: String) -> QiansiAnniversary? {
        snapshot?.anniversaries.first { $0.id == id }
    }

    /// 按 id 找原始约会（编辑时要按原始记录回写）。
    func event(id: String) -> QiansiEvent? {
        snapshot?.events.first { $0.id == id }
    }

    /// 改约会。服务端是整行覆盖，未在表单里的字段由客户端按原值回写。
    func updateEvent(
        _ original: QiansiEvent,
        title: String,
        date: Date,
        participantIDs: [String],
        location: String,
        summary: String,
        isOffline: Bool = false
    ) async -> Bool {
        let day = QiansiLocalDate.dayString(date)
        if isOffline {
            var payload = Self.eventPayload(
                title: title,
                date: day,
                participantIDs: participantIDs,
                location: location
            )
            payload["id"] = original.id
            payload["summary"] = summary
            center.enqueueDraft(OfflineDraft(
                serviceID: "qiansi",
                kind: .qiansiEventUpdate,
                title: "修改约会：\(title)",
                payload: payload
            ))
            return true
        }
        do {
            _ = try await client.updateEvent(
                id: original.id,
                title: title,
                date: day,
                participantIDs: participantIDs,
                location: location,
                summary: summary
            )
            await refresh()
            return true
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
            center.reportError(error, for: "qiansi")
            return false
        }
    }

    /// 编辑联系人。成功返回 nil，失败返回错误文案。
    func updatePerson(_ person: QiansiPerson, isOffline: Bool = false) async -> String? {
        if isOffline { return "编辑联系人需要联网，联网后再试。" }
        do {
            _ = try await client.updatePerson(person)
            await refresh()
            return nil
        } catch {
            let message = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
            self.error = message
            center.reportError(error, for: "qiansi")
            return message
        }
    }

    func createEvent(
        title: String,
        date: Date,
        participantIDs: [String],
        location: String,
        isOffline: Bool = false
    ) async -> Bool {
        let day = QiansiLocalDate.dayString(date)
        if isOffline {
            center.enqueueDraft(OfflineDraft(
                serviceID: "qiansi",
                kind: .qiansiEventCreate,
                title: "约会：\(title)",
                payload: Self.eventPayload(
                    title: title,
                    date: day,
                    participantIDs: participantIDs,
                    location: location
                )
            ))
            return true
        }
        do {
            _ = try await client.createEvent(
                title: title,
                date: day,
                participantIDs: participantIDs,
                location: location
            )
            await refresh()
            return true
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
            center.reportError(error, for: "qiansi")
            return false
        }
    }

    private static func anniversaryPayload(
        id: String?,
        title: String,
        date: String,
        personID: String?,
        isLunar: Bool,
        repeatYearly: Bool,
        remindDays: [Int]
    ) -> [String: String] {
        var payload = [
            "title": title,
            "date": date,
            "person_id": personID ?? "",
            "is_lunar": isLunar ? "1" : "0",
            "repeat_yearly": repeatYearly ? "1" : "0",
            "remind_days": remindDays.sorted().map(String.init).joined(separator: ","),
        ]
        if let id { payload["id"] = id }
        return payload
    }

    private static func eventPayload(
        title: String,
        date: String,
        participantIDs: [String],
        location: String
    ) -> [String: String] {
        [
            "title": title,
            "date": date,
            "participant_ids": participantIDs.joined(separator: "\u{1F}"),
            "location": location,
        ]
    }

    // MARK: - 派生数据

    var people: [QiansiPerson] {
        if !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            let searchResults
        {
            return searchResults
        }
        return snapshot?.people ?? []
    }

    var agendaItems: [QiansiAgendaItem] {
        guard let snapshot else { return [] }
        let today = Calendar.current.startOfDay(for: .now)
        var items: [QiansiAgendaItem] = []

        for anniversary in snapshot.anniversaries {
            let raw = anniversary.nextDate ?? anniversary.date
            guard let date = QiansiLocalDate.parse(raw) else { continue }
            let days = anniversary.daysUntil ?? QiansiLocalDate.daysUntil(date)
            items.append(
                QiansiAgendaItem(
                    id: "anniversary:\(anniversary.id)",
                    date: date,
                    title: anniversary.title,
                    subtitle: anniversary.personName ?? (anniversary.isLunar == true ? "农历" : "纪念日"),
                    kind: .anniversary,
                    reminderID: nil,
                    personID: anniversary.personId,
                    daysUntil: days
                )
            )
        }

        for event in snapshot.events {
            guard let date = QiansiLocalDate.parse(event.eventDate),
                date >= today
            else { continue }
            let names = event.participants?.map(\.name).joined(separator: "、") ?? ""
            let subtitle = [event.location, names]
                .compactMap { $0 }
                .filter { !$0.isEmpty }
                .joined(separator: " · ")
            items.append(
                QiansiAgendaItem(
                    id: "event:\(event.id)",
                    date: date,
                    title: event.title,
                    subtitle: subtitle.isEmpty ? "约会" : subtitle,
                    kind: .event,
                    reminderID: nil,
                    personID: nil,
                    daysUntil: QiansiLocalDate.daysUntil(date)
                )
            )
        }

        for reminder in snapshot.reminders where reminder.status != "done" {
            // 生日/纪念日的派生提醒由本地按 remind_days 重排，避免与上面的纪念日重复。
            if reminder.refType == "anniversary" || reminder.refType == "birthday" {
                continue
            }
            guard let date = QiansiLocalDate.parse(reminder.dueAt) else { continue }
            items.append(
                QiansiAgendaItem(
                    id: "reminder:\(reminder.id)",
                    date: date,
                    title: reminder.title,
                    subtitle: reminderSubtitle(reminder),
                    kind: .reminder,
                    reminderID: reminder.id,
                    personID: reminder.personId,
                    daysUntil: QiansiLocalDate.daysUntil(date)
                )
            )
        }

        return items.sorted { lhs, rhs in
            if lhs.date == rhs.date { return lhs.title < rhs.title }
            return lhs.date < rhs.date
        }
    }

    var filteredAgenda: [QiansiAgendaItem] {
        switch filter {
        case .reminders: agendaItems
        case .birthdays: agendaItems.filter { $0.kind == .anniversary }
        case .dates: agendaItems.filter { $0.kind == .event }
        case .contacts: []
        }
    }

    var agendaGroups: [(day: Date, items: [QiansiAgendaItem])] {
        let grouped = Dictionary(grouping: filteredAgenda) {
            Calendar.current.startOfDay(for: $0.date)
        }
        return grouped.keys.sorted().map { ($0, grouped[$0] ?? []) }
    }

    var dueTodayCount: Int {
        agendaItems.filter { Calendar.current.isDateInToday($0.date) }.count
    }

    var next7Count: Int {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: .now)
        let limit = calendar.date(byAdding: .day, value: 7, to: start) ?? start
        return agendaItems.filter { $0.date >= start && $0.date <= limit }.count
    }

    private func reminderSubtitle(_ reminder: QiansiReminder) -> String {
        if let name = reminder.personName, !name.isEmpty {
            return name
        }
        switch reminder.refType {
        case "custom": return "提醒"
        case "promise": return "承诺"
        case "contact": return "联系节奏"
        case "memo": return "备忘"
        default: return "提醒"
        }
    }

    var peopleCount: Int {
        if let value = snapshot?.stats?.totalPeople { return value }
        return snapshot?.people.count ?? 0
    }

    // MARK: - 提醒

    func rescheduleReminders() async {
        guard let snapshot else { return }
        let preference = center.preference(for: "qiansi")

        let anniversaries: [AnniversaryReminderInput] = snapshot.anniversaries.compactMap { anniversary in
            let raw = anniversary.nextDate ?? anniversary.date
            guard let date = QiansiLocalDate.parse(raw) else { return nil }
            return AnniversaryReminderInput(
                id: anniversary.id,
                title: anniversary.title,
                personName: anniversary.personName,
                nextDate: date,
                daysUntil: anniversary.daysUntil ?? QiansiLocalDate.daysUntil(date),
                remindDays: anniversary.remindDayOffsets,
                isLunar: anniversary.isLunar ?? false
            )
        }

        let events: [EventReminderInput] = snapshot.events.compactMap { event in
            guard let date = QiansiLocalDate.parse(event.eventDate) else { return nil }
            return EventReminderInput(
                id: event.id,
                title: event.title,
                date: date,
                people: event.participants?.map(\.name) ?? []
            )
        }

        let customReminders: [CustomReminderInput] = snapshot.reminders.compactMap { reminder in
            if reminder.refType == "anniversary" || reminder.refType == "birthday" {
                return nil
            }
            guard reminder.status != "done",
                let dueAt = QiansiLocalDate.parse(reminder.dueAt)
            else { return nil }
            return CustomReminderInput(
                id: reminder.id,
                title: reminder.title,
                dueAt: dueAt,
                personName: reminder.personName
            )
        }

        let plans = QiansiReminderPlanner.plan(
            anniversaries: anniversaries,
            events: events,
            customReminders: customReminders,
            hour: preference.reminderHour,
            minute: preference.reminderMinute,
            eventLeadDays: preference.eventLeadDays
        )
        await center.syncReminders(serviceID: "qiansi", plans: plans)
    }
}
