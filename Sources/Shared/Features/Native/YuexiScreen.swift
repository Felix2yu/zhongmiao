import Charts
import SwiftUI
import ZhongmiaoCore

struct YuexiScreen: View {

    @Environment(AppModel.self) private var model
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    let service: ServiceDefinition
    let baseURL: URL
    let definition: IntegrationDefinition

    @State private var store: IntegrationSnapshotModel<YuexiSnapshot>
    @State private var showCredential = false
    @State private var showRecordSheet = false
    @State private var showPersonSheet = false
    /// 写操作的错误。静默吞掉会变成「点了没反应」。
    @State private var actionError: String?
    /// 记录历史当前浏览的月份。
    @State private var monthDate = Date()
    @State private var monthRecords: YuexiRecords?
    @State private var isLoadingMonth = false
    @State private var selectedRecord: YuexiRecord?

    init(
        service: ServiceDefinition,
        baseURL: URL,
        definition: IntegrationDefinition,
        center: IntegrationCenter
    ) {
        self.service = service
        self.baseURL = baseURL
        self.definition = definition
        _store = State(initialValue: IntegrationSnapshotModel(
            serviceID: "yuexi",
            baseURL: baseURL,
            center: center,
            loader: {
                // 冷启动时静默登录可能还没回来。先自己登一次，
                // 别把「还没登录」当成「凭据已失效」抛出去。
                var cookie = center.credential(for: "yuexi")?.cookieHeader
                if cookie == nil {
                    await center.reauthenticateIfPossible(serviceID: "yuexi", baseURL: baseURL)
                    cookie = center.credential(for: "yuexi")?.cookieHeader
                }
                guard let cookie else {
                    throw IntegrationAPIError.unauthorized
                }
                let client = YuexiClient(baseURL: baseURL, cookie: cookie)
                let now = Date()
                let calendar = Calendar.current
                async let status = client.status()
                async let anomalies = client.anomalies()
                async let records = client.records(
                    year: calendar.component(.year, from: now),
                    month: calendar.component(.month, from: now)
                )
                return YuexiSnapshot(
                    status: try await status,
                    anomalies: try await anomalies,
                    records: try await records
                )
            }
        ))
    }

    var body: some View {
        IntegrationSplitLayout(
            sidebar: {
                if isExpanded {
                    sidebarContent
                } else {
                    sidebarContent
                        .sheet(item: $selectedRecord) { record in
                            YuexiRecordEditorSheet(record: record) { start, end, note in
                                await updateRecord(record, start: start, end: end, note: note)
                            } onDelete: {
                                await deleteRecord(record)
                            }
                        }
                }
            },
            detail: {
                if let record = selectedRecord {
                    YuexiRecordEditorSheet(
                        record: record,
                        showsDismiss: false
                    ) { start, end, note in
                        await updateRecord(record, start: start, end: end, note: note)
                    } onDelete: {
                        await deleteRecord(record)
                    }
                    .id(record.id)
                } else {
                    IntegrationSplitPlaceholder(title: service.name)
                }
            }
        )
    }

    private var isExpanded: Bool {
        IntegrationSplitRule.isExpanded(horizontalSizeClass)
    }

    private var sidebarContent: some View {
        List {
            Section {
                countdownCard
                    .listRowInsets(EdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 14))
            }

            if let state = bannerState {
                Section {
                    IntegrationStatusBanner(
                        state: state,
                        error: store.error ?? store.center.lastErrors["yuexi"],
                        onConfigure: { showCredential = true },
                        onRetry: { Task { await store.refresh() } },
                        isOffline: !model.network.isOnline
                    )
                    .listRowInsets(EdgeInsets())
                }
            }

            if let status = store.snapshot?.status {
                Section {
                    ForEach(status.upcoming, id: \.nextPeriod) { item in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.name ?? "周期")
                                    .zmFont(.subheadline)
                                Text(item.nextPeriod)
                                    .zmFont(.caption2, monospacedDigit: true)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(item.daysLeft >= 0 ? "\(item.daysLeft) 天后" : "已到期")
                                .zmFont(.caption, weight: .medium)
                                .foregroundStyle(item.daysLeft <= 3 ? .orange : .secondary)
                        }
                    }
                } header: {
                    Text("近期提醒")
                } footer: {
                    Text("原生页面只显示倒计时与状态；详细记录、日记录入和导出仍在网页版。")
                }
            }

            if let anomalies = store.snapshot?.anomalies, !anomalies.isEmpty {
                Section {
                    ForEach(anomalies) { anomaly in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(anomaly.type)
                                    .zmFont(.subheadline)
                                Spacer()
                                CapsuleTag(
                                    text: anomaly.severity == "info" ? "提示" : "注意",
                                    tint: anomaly.severity == "info" ? .blue : .orange
                                )
                            }
                            Text(anomaly.description)
                                .zmFont(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 1)
                    }
                } header: {
                    Text("异常提示")
                }
            }

            if !store.center.drafts(for: "yuexi").isEmpty {
                Section {
                    IntegrationOfflineDraftBanner(drafts: store.center.drafts(for: "yuexi")) {
                        Task {
                            await store.center.flushOfflineDrafts()
                            await store.refresh()
                        }
                    }
                } footer: {
                    Text("离线期间的经期记录、修改与每日记录先存在本机，联网后自动同步。")
                }
            }

            if let actionError {
                Section {
                    Text(actionError)
                        .zmFont(.caption)
                        .foregroundStyle(.red)
                }
            }

            let displayRecords = monthRecords ?? store.snapshot?.records
            Section {
                HStack(spacing: 14) {
                    Button {
                        shiftMonth(-1)
                    } label: {
                        Image(systemName: "chevron.left")
                    }
                    .buttonStyle(.plain)
                    Text(monthTitle)
                        .zmFont(.subheadline, weight: .semibold)
                        .frame(minWidth: 90)
                    Button {
                        shiftMonth(1)
                    } label: {
                        Image(systemName: "chevron.right")
                    }
                    .buttonStyle(.plain)
                    Spacer()
                    if isLoadingMonth {
                        ProgressView().controlSize(.small)
                    }
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))

                if let records = displayRecords, !records.records.isEmpty {
                    ForEach(records.records.sorted { $0.startDate > $1.startDate }) { record in
                        Button {
                            selectedRecord = record
                        } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(record.startDate)
                                        .zmFont(.subheadline, monospacedDigit: true)
                                    if !record.note.isEmpty {
                                        Text(record.note)
                                            .zmFont(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                if let end = record.endDate, !end.isEmpty {
                                    Text("至 \(end)")
                                        .zmFont(.caption2, monospacedDigit: true)
                                        .foregroundStyle(.secondary)
                                } else {
                                    CapsuleTag(text: "进行中", tint: .orange)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                } else {
                    Text(isLoadingMonth ? "正在读取…" : "这个月没有记录")
                        .zmFont(.caption)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("记录历史")
            } footer: {
                Text("可切换月份查看历史；导出仍在网页版。")
            }

            Section {
                NavigationLink {
                    YuexiStatsView(
                        baseURL: baseURL,
                        center: store.center,
                        persons: persons
                    )
                } label: {
                    Label("周期统计", systemImage: "chart.bar.xaxis")
                }

                NavigationLink {
                    YuexiPersonManagerView(
                        baseURL: baseURL,
                        center: store.center,
                        persons: persons
                    ) {
                        Task { await store.refresh() }
                    }
                } label: {
                    Label("记录人", systemImage: "person.2")
                }

                NavigationLink {
                    YuexiDailyLogView(
                        baseURL: baseURL,
                        center: store.center,
                        persons: persons
                    )
                } label: {
                    Label("每日记录", systemImage: "calendar.badge.clock")
                }
                NavigationLink {
                    YuexiExportView(
                        baseURL: baseURL,
                        cookie: store.center.credential(for: "yuexi")?.cookieHeader ?? "",
                        persons: persons
                    )
                } label: {
                    Label("导出记录", systemImage: "square.and.arrow.up")
                }
            } footer: {
                Text("记录人、日记录入、周期统计与 JSON 导出已可在原生完成；异常分析仍在网页版。")
            }

            Section {
                if let config = store.snapshot?.status?.config {
                    LabeledContent("通知", value: config.enabled == true ? "已开启" : "未开启")
                    if let days = config.daysBefore {
                        LabeledContent("提前", value: "\(days) 天")
                    }
                }
                NavigationLink {
                    ServiceScreen(service: service, initialURL: baseURL)
                } label: {
                    Label("记录与导出", systemImage: "safari")
                }
            } header: {
                Text("设置")
            }
        }
        .navigationTitle(service.name)
        .integrationOfflineBanner(model.network.isOnline)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    // 还没有记录人时，先把人建出来，否则记经期没有归属。
                    if persons.isEmpty {
                        showPersonSheet = true
                    } else {
                        showRecordSheet = true
                    }
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel(persons.isEmpty ? "添加记录人" : "记一次经期")
            }
            ToolbarItem(placement: .primaryAction) {
                IntegrationScreenMenu(service: service, definition: definition) {
                    Task { await store.refresh() }
                }
            }
        }
        .refreshable {
            await store.refresh()
        }
        .task {
            await store.loadCache()
            if model.network.isOnline {
                await store.refreshIfNeeded()
            }
            await scheduleReminders()
        }
        .onChange(of: store.lastUpdated) { _, _ in
            Task { await scheduleReminders() }
        }
        .onChange(of: store.center.reminderRevision) {
            Task { await scheduleReminders() }
        }
        .refreshWhenIntegrationReady(center: store.center, serviceID: "yuexi") {
            Task {
                guard model.network.isOnline else { return }
                await store.refresh()
            }
        }
        .onChange(of: model.network.isOnline) { _, online in
            guard online else { return }
            Task {
                await store.center.flushOfflineDrafts()
                await store.refresh()
                // 补发后把离线插入的临时记录换成服务端记录。
                if monthRecords != nil { await loadMonth(monthDate) }
            }
        }
        .sheet(isPresented: $showCredential) {
            CredentialSheet(definition: definition, service: service)
        }
        .sheet(isPresented: $showRecordSheet) {
            YuexiRecordSheet(persons: persons) { personID, start, end, note in
                await createRecord(personID: personID, start: start, end: end, note: note)
            }
        }
        .sheet(isPresented: $showPersonSheet) {
            YuexiPersonSheet { name, cycle, period in
                await createPerson(name: name, cycleLength: cycle, periodLength: period)
            }
        }
    }

    private var persons: [YuexiPerson] {
        monthRecords?.persons ?? store.snapshot?.records?.persons ?? []
    }

    private var monthTitle: String {
        monthDate.formatted(.dateTime.year().month())
    }

    private func shiftMonth(_ delta: Int) {
        guard let next = Calendar.current.date(byAdding: .month, value: delta, to: monthDate) else { return }
        monthDate = next
        Task { await loadMonth(next) }
    }

    private func loadMonth(_ date: Date) async {
        guard !isLoadingMonth else { return }
        isLoadingMonth = true
        defer { isLoadingMonth = false }
        guard let cookie = await authorizedCookie() else { return }
        let calendar = Calendar.current
        do {
            monthRecords = try await YuexiClient(baseURL: baseURL, cookie: cookie).records(
                year: calendar.component(.year, from: date),
                month: calendar.component(.month, from: date)
            )
        } catch {
            actionError = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }

    /// 运行时 Cookie 只在本次会话有效，冷启动或过期时先静默重登一次，
    /// 避免把「还没登录」误报成「未配置凭据」。
    private func authorizedCookie() async -> String? {
        if let cookie = store.center.credential(for: "yuexi")?.cookieHeader {
            return cookie
        }
        await store.center.reauthenticateIfPossible(serviceID: "yuexi", baseURL: baseURL)
        return store.center.credential(for: "yuexi")?.cookieHeader
    }

    private var credentialError: String {
        if let credential = store.center.credential(for: "yuexi"), !credential.isEmpty {
            return "月汐登录已失效，请到设置 → 月汐重新验证。"
        }
        return "尚未配置月汐凭据，请到设置 → 月汐填写账号密码。"
    }

    /// 返回错误文案；nil 表示已成功添加。失败时由表单保留输入并展示原因。
    private func createPerson(name: String, cycleLength: Int, periodLength: Int) async -> String? {
        guard let cookie = await authorizedCookie() else {
            let message = credentialError
            actionError = message
            return message
        }
        do {
            _ = try await YuexiClient(baseURL: baseURL, cookie: cookie).createPerson(
                name: name,
                cycleLength: cycleLength,
                periodLength: periodLength
            )
            actionError = nil
            await store.refresh()
            return nil
        } catch {
            let message = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
            actionError = message
            store.center.reportError(error, for: "yuexi")
            return message
        }
    }

    /// 返回错误文案；nil 表示已成功记录。
    private func createRecord(personID: Int64?, start: Date, end: Date?, note: String) async -> String? {
        guard let personID else {
            actionError = "没有选中记录人。"
            return "没有选中记录人。"
        }
        if !model.network.isOnline {
            let startDate = Self.dayString(start)
            let endDateString = end.map(Self.dayString)
            if var records = monthRecords ?? store.snapshot?.records {
                let temp = YuexiRecord(
                    id: -Int64(Date().timeIntervalSince1970),
                    personId: personID,
                    startDate: startDate,
                    endDate: endDateString,
                    effectiveEndDate: endDateString,
                    note: note,
                    createdAt: nil
                )
                records.records.insert(temp, at: 0)
                monthRecords = records
            }
            store.center.enqueueDraft(OfflineDraft(
                serviceID: "yuexi",
                kind: .yuexiRecord,
                title: "记录经期：\(startDate)",
                payload: [
                    "person_id": String(personID),
                    "start_date": startDate,
                    "end_date": endDateString ?? "",
                    "note": note
                ]
            ))
            actionError = nil
            return nil
        }
        guard let cookie = await authorizedCookie() else {
            actionError = credentialError
            return credentialError
        }
        do {
            _ = try await YuexiClient(baseURL: baseURL, cookie: cookie).createRecord(
                personID: personID,
                startDate: Self.dayString(start),
                endDate: end.map(Self.dayString),
                note: note
            )
            actionError = nil
            await store.refresh()
            if monthRecords != nil { await loadMonth(monthDate) }
            return nil
        } catch {
            // 写操作的失败必须让人看见，静默吞掉会变成「点了没反应」。
            let message = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
            actionError = message
            store.center.reportError(error, for: "yuexi")
            return message
        }
    }

    private func updateRecord(_ record: YuexiRecord, start: Date, end: Date?, note: String) async -> String? {
        let startDate = Self.dayString(start)
        let endDateString = end.map(Self.dayString)
        if !model.network.isOnline {
            if var records = monthRecords, let index = records.records.firstIndex(where: { $0.id == record.id }) {
                records.records[index].startDate = startDate
                records.records[index].endDate = endDateString
                records.records[index].effectiveEndDate = endDateString
                records.records[index].note = note
                monthRecords = records
            }
            store.center.enqueueDraft(OfflineDraft(
                serviceID: "yuexi",
                kind: .yuexiRecordUpdate,
                title: "修改经期记录：\(startDate)",
                payload: [
                    "id": String(record.id),
                    "start_date": startDate,
                    "end_date": endDateString ?? "",
                    "note": note,
                ]
            ))
            actionError = nil
            selectedRecord = nil
            return nil
        }
        guard let cookie = await authorizedCookie() else {
            actionError = credentialError
            return credentialError
        }
        do {
            try await YuexiClient(baseURL: baseURL, cookie: cookie).updateRecord(
                id: record.id,
                startDate: startDate,
                endDate: endDateString,
                note: note
            )
            selectedRecord = nil
            await store.refresh()
            if monthRecords != nil { await loadMonth(monthDate) }
            return nil
        } catch {
            let message = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
            actionError = message
            return message
        }
    }

    private func deleteRecord(_ record: YuexiRecord) async -> String? {
        if !model.network.isOnline {
            if var records = monthRecords {
                records.records.removeAll { $0.id == record.id }
                monthRecords = records
            }
            store.center.enqueueDraft(OfflineDraft(
                serviceID: "yuexi",
                kind: .yuexiRecordDelete,
                title: "删除经期记录：\(record.startDate)",
                payload: ["id": String(record.id)]
            ))
            actionError = nil
            selectedRecord = nil
            return nil
        }
        guard let cookie = await authorizedCookie() else {
            actionError = credentialError
            return credentialError
        }
        do {
            try await YuexiClient(baseURL: baseURL, cookie: cookie).deleteRecord(id: record.id)
            selectedRecord = nil
            await store.refresh()
            if monthRecords != nil { await loadMonth(monthDate) }
            return nil
        } catch {
            let message = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
            actionError = message
            return message
        }
    }

    private static func dayString(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    private var bannerState: IntegrationCenter.CredentialState? {
        let state = store.center.state(for: "yuexi")
        if state.isUsable && store.error == nil { return nil }
        return state
    }

    private var countdownCard: some View {
        let next = store.snapshot?.status?.upcoming.min { $0.daysLeft < $1.daysLeft }
        return VStack(alignment: .leading, spacing: 6) {
            Text("距离下次周期")
                .zmFont(.caption)
                .foregroundStyle(.secondary)
            if let next {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("\(max(0, next.daysLeft))")
                        .zmFont(.largeTitle, weight: .semibold, monospacedDigit: true)
                    Text("天")
                        .zmFont(.subheadline)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(next.nextPeriod)
                        .zmFont(.caption, monospacedDigit: true)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("暂无预测")
                    .zmFont(.headline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .background(Color.zmCard, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(.separator.opacity(0.35))
        }
    }

    private func scheduleReminders() async {
        let preference = store.center.preference(for: "yuexi")
        let plans = store.snapshot?.reminderPlans(
            hour: preference.reminderHour,
            minute: preference.reminderMinute
        ) ?? []
        await store.center.syncReminders(serviceID: "yuexi", plans: plans)
    }
}

/// 添加记录人。
private struct YuexiPersonSheet: View {

    @Environment(\.dismiss) private var dismiss

    /// 返回错误文案；nil 表示保存成功。
    let onSubmit: (String, Int, Int) async -> String?

    @State private var name = ""
    @State private var cycleLength = 28
    @State private var periodLength = 5
    @State private var submit = FormSubmitState()

    var body: some View {
        NavigationStack {
            Form {
                if let error = submit.error {
                    Section {
                        Text(error)
                            .zmFont(.caption)
                            .foregroundStyle(.red)
                    }
                }

                Section("记录人") {
                    TextField("名字", text: $name)
                        .accessibilityIdentifier("yuexi.personName")
                }
                Section("周期") {
                    Stepper("周期 \(cycleLength) 天", value: $cycleLength, in: 15...60)
                    Stepper("经期 \(periodLength) 天", value: $periodLength, in: 1...14)
                }
            }
            .navigationTitle("添加记录人")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(submit.isSaving ? "保存中…" : "保存") {
                        let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        Task {
                            if await submit.run({ await onSubmit(value, cycleLength, periodLength) }) {
                                dismiss()
                            }
                        }
                    }
                    .disabled(submit.isSaving || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

/// 记一次经期。
private struct YuexiRecordSheet: View {

    @Environment(\.dismiss) private var dismiss

    let persons: [YuexiPerson]
    /// 返回错误文案；nil 表示保存成功。
    let onSubmit: (Int64?, Date, Date?, String) async -> String?

    @State private var personID: Int64?
    @State private var start = Date()
    @State private var ended = false
    @State private var end = Date()
    @State private var note = ""
    @State private var submit = FormSubmitState()

    var body: some View {
        NavigationStack {
            Form {
                if let error = submit.error {
                    Section {
                        Text(error)
                            .zmFont(.caption)
                            .foregroundStyle(.red)
                    }
                }

                Section("谁") {
                    Picker("记录人", selection: $personID) {
                        Text("请选择").tag(nil as Int64?)
                        ForEach(persons) { person in
                            Text(person.name).tag(person.id as Int64?)
                        }
                    }
                }

                Section("时间") {
                    DatePicker("开始", selection: $start, displayedComponents: .date)
                    Toggle("已经结束", isOn: $ended)
                    if ended {
                        DatePicker("结束", selection: $end, displayedComponents: .date)
                    }
                }

                Section("备注") {
                    TextField("备注（可留空）", text: $note, axis: .vertical)
                        .lineLimit(1...3)
                }
            }
            .navigationTitle("记一次经期")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .onAppear {
                selectDefaultPerson()
            }
            .onChange(of: persons) { _, _ in
                // 冷启动时快照可能还没加载完，列表后到时要补上默认选中，
                // 否则保存按钮一直是禁用的，点下去没反应。
                selectDefaultPerson()
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(submit.isSaving ? "保存中…" : "保存") {
                        Task {
                            if await submit.run({
                                await onSubmit(personID, start, ended ? end : nil, note)
                            }) {
                                dismiss()
                            }
                        }
                    }
                    .disabled(submit.isSaving || personID == nil)
                }
            }
        }
    }

    /// 默认选中第一个人，省得每次都要展开 Picker。
    private func selectDefaultPerson() {
        if personID == nil {
            personID = persons.first?.id
        }
    }
}

// MARK: - 每日记录

private struct YuexiDailyLogView: View {

    let baseURL: URL
    let center: IntegrationCenter
    let persons: [YuexiPerson]

    @State private var personID: Int64
    @State private var logs: [YuexiDailyLog] = []
    @State private var isLoading = false
    @State private var error: String?
    @State private var editor: EditorTarget?

    private struct EditorTarget: Identifiable {
        let id = UUID()
        var date: Date
        var log: YuexiDailyLog?
    }

    init(baseURL: URL, center: IntegrationCenter, persons: [YuexiPerson]) {
        self.baseURL = baseURL
        self.center = center
        self.persons = persons
        _personID = State(initialValue: persons.first?.id ?? 0)
    }

    var body: some View {
        List {
            if persons.isEmpty {
                Section {
                    Text("还没有记录人，请先在月汐里添加。")
                        .foregroundStyle(.secondary)
                }
            } else {
                Section {
                    Picker("记录人", selection: $personID) {
                        ForEach(persons) { person in
                            Text(person.name).tag(person.id)
                        }
                    }
                    .onChange(of: personID) { _, _ in
                        Task { await load() }
                    }
                }
            }

            if let error {
                Section {
                    Text(error).zmFont(.caption).foregroundStyle(.red)
                }
            }

            if personID != 0 {
                Section {
                    if logs.isEmpty && !isLoading {
                        Text("还没有每日记录。")
                            .zmFont(.caption)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(logs) { log in
                        Button {
                            editor = EditorTarget(date: Self.parse(log.date) ?? .now, log: log)
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text(log.date)
                                        .zmFont(.subheadline, monospacedDigit: true)
                                    Spacer()
                                    if let flow = log.flowLevel, flow > 0 {
                                        CapsuleTag(text: flowTitle(flow), tint: .pink)
                                    }
                                }
                                let details = [log.symptoms, log.note]
                                    .filter { !$0.isEmpty }
                                    .joined(separator: " · ")
                                if !details.isEmpty {
                                    Text(details)
                                        .zmFont(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }
                                if log.weight != nil || log.temperature != nil {
                                    Text(
                                        [
                                            log.weight.map { String(format: "%.1f kg", $0) },
                                            log.temperature.map { String(format: "%.1f °C", $0) }
                                        ].compactMap { $0 }.joined(separator: " · ")
                                    )
                                    .zmFont(.caption2)
                                    .foregroundStyle(.tertiary)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    Text("最近记录")
                }
            }
        }
        .navigationTitle("每日记录")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .overlay {
            if isLoading && logs.isEmpty {
                ProgressView()
            }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    editor = EditorTarget(date: .now, log: nil)
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("记一天")
                .disabled(personID == 0)
            }
        }
        .task { await load() }
        .refreshable { await load() }
        .sheet(item: $editor) { target in
            YuexiDailyLogEditorSheet(
                personID: personID,
                date: target.date,
                existing: target.log,
                baseURL: baseURL,
                center: center
            ) {
                await load()
            }
        }
    }

    private func load() async {
        guard personID != 0 else {
            logs = []
            return
        }
        isLoading = true
        defer { isLoading = false }
        do {
            guard let cookie = await cookie() else {
                error = "月汐登录已失效，请到设置里重新验证。"
                return
            }
            logs = try await YuexiClient(baseURL: baseURL, cookie: cookie)
                .dailyLogs(personID: personID)
                .sorted { $0.date > $1.date }
            error = nil
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }

    private func cookie() async -> String? {
        if let cookie = center.credential(for: "yuexi")?.cookieHeader { return cookie }
        await center.reauthenticateIfPossible(serviceID: "yuexi", baseURL: baseURL)
        return center.credential(for: "yuexi")?.cookieHeader
    }

    private func flowTitle(_ level: Int) -> String {
        switch level {
        case 1: "少"
        case 2: "中"
        case 3: "多"
        default: "记录"
        }
    }

    private static func parse(_ raw: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: raw)
    }
}

private struct YuexiDailyLogEditorSheet: View {

    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model

    let personID: Int64
    let baseURL: URL
    let center: IntegrationCenter
    let onSaved: () async -> Void
    let existing: YuexiDailyLog?

    @State private var date: Date
    @State private var flowLevel: Int
    @State private var symptoms: String
    @State private var note: String
    @State private var weightText: String
    @State private var temperatureText: String
    @State private var isSaving = false
    @State private var error: String?

    init(
        personID: Int64,
        date: Date,
        existing: YuexiDailyLog?,
        baseURL: URL,
        center: IntegrationCenter,
        onSaved: @escaping () async -> Void
    ) {
        self.personID = personID
        self.baseURL = baseURL
        self.center = center
        self.onSaved = onSaved
        self.existing = existing
        _date = State(initialValue: date)
        _flowLevel = State(initialValue: existing?.flowLevel ?? 0)
        _symptoms = State(initialValue: existing?.symptoms ?? "")
        _note = State(initialValue: existing?.note ?? "")
        _weightText = State(initialValue: existing?.weight.map { String(format: "%.1f", $0) } ?? "")
        _temperatureText = State(initialValue: existing?.temperature.map { String(format: "%.1f", $0) } ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("日期", selection: $date, displayedComponents: .date)
                        .disabled(existing != nil)
                    Picker("流量", selection: $flowLevel) {
                        Text("未记录").tag(0)
                        Text("少").tag(1)
                        Text("中").tag(2)
                        Text("多").tag(3)
                    }
                    .pickerStyle(.segmented)
                }

                Section("症状与备注") {
                    TextField("症状（可留空）", text: $symptoms, axis: .vertical)
                        .lineLimit(1...3)
                    TextField("备注（可留空）", text: $note, axis: .vertical)
                        .lineLimit(1...3)
                }

                Section("体重与体温") {
                    TextField("体重 kg（可留空）", text: $weightText)
                        #if os(iOS)
                        .keyboardType(.decimalPad)
                        #endif
                    TextField("体温 °C（可留空）", text: $temperatureText)
                        #if os(iOS)
                        .keyboardType(.decimalPad)
                        #endif
                }

                if let error {
                    Section {
                        Text(error).zmFont(.caption).foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle(existing == nil ? "记一天" : "编辑每日记录")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    if existing != nil {
                        Button(role: .destructive) {
                            Task { await delete() }
                        } label: {
                            Image(systemName: "trash")
                        }
                        .disabled(isSaving)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isSaving ? "保存中…" : "保存") {
                        Task { await save() }
                    }
                    .disabled(isSaving)
                }
            }
        }
    }

    private func save() async {
        guard !isSaving else { return }
        isSaving = true
        error = nil
        defer { isSaving = false }
        let day = Self.dayString(date)
        let flowValue = flowLevel == 0 ? nil : flowLevel
        let symptomsValue = symptoms.trimmingCharacters(in: .whitespacesAndNewlines)
        let noteValue = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let weightValue = Double(weightText.replacingOccurrences(of: ",", with: "."))
        let temperatureValue = Double(temperatureText.replacingOccurrences(of: ",", with: "."))
        if !model.network.isOnline {
            center.enqueueDraft(OfflineDraft(
                serviceID: "yuexi",
                kind: .yuexiDailyLogSave,
                title: "保存每日记录：\(day)",
                payload: [
                    "person_id": String(personID),
                    "date": day,
                    "flow_level": flowValue.map(String.init) ?? "",
                    "symptoms": symptomsValue,
                    "note": noteValue,
                    "weight": weightValue.map { String($0) } ?? "",
                    "temperature": temperatureValue.map { String($0) } ?? "",
                ]
            ))
            await onSaved()
            dismiss()
            return
        }
        do {
            guard let cookie = await cookie() else {
                error = "月汐登录已失效，请重新验证。"
                return
            }
            try await YuexiClient(baseURL: baseURL, cookie: cookie).saveDailyLog(
                personID: personID,
                date: day,
                flowLevel: flowValue,
                symptoms: symptomsValue,
                note: noteValue,
                weight: weightValue,
                temperature: temperatureValue
            )
            await onSaved()
            dismiss()
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }

    private func delete() async {
        guard !isSaving else { return }
        let day = Self.dayString(date)
        if !model.network.isOnline {
            center.enqueueDraft(OfflineDraft(
                serviceID: "yuexi",
                kind: .yuexiDailyLogDelete,
                title: "删除每日记录：\(day)",
                payload: ["person_id": String(personID), "date": day]
            ))
            await onSaved()
            dismiss()
            return
        }
        isSaving = true
        error = nil
        defer { isSaving = false }
        do {
            guard let cookie = await cookie() else {
                error = "月汐登录已失效，请重新验证。"
                return
            }
            try await YuexiClient(baseURL: baseURL, cookie: cookie).deleteDailyLog(
                personID: personID,
                date: day
            )
            await onSaved()
            dismiss()
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }

    private func cookie() async -> String? {
        if let cookie = center.credential(for: "yuexi")?.cookieHeader { return cookie }
        await center.reauthenticateIfPossible(serviceID: "yuexi", baseURL: baseURL)
        return center.credential(for: "yuexi")?.cookieHeader
    }

    private static func dayString(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}

// MARK: - 编辑经期记录

private struct YuexiRecordEditorSheet: View {

    @Environment(\.dismiss) private var dismiss

    let record: YuexiRecord

    /// 窄屏 sheet 呈现（需要关闭按钮）；双栏右栏传 false——右栏里 dismiss
    /// 会把整个服务页从外层栈 pop 掉，且保存/删除成功后直接回占位。
    var showsDismiss = true

    let onSave: (Date, Date?, String) async -> String?
    let onDelete: () async -> String?

    @State private var start: Date
    @State private var hasEnd: Bool
    @State private var end: Date
    @State private var note: String
    @State private var isSaving = false
    @State private var error: String?
    @State private var confirmDelete = false

    init(
        record: YuexiRecord,
        showsDismiss: Bool = true,
        onSave: @escaping (Date, Date?, String) async -> String?,
        onDelete: @escaping () async -> String?
    ) {
        self.record = record
        self.showsDismiss = showsDismiss
        self.onSave = onSave
        self.onDelete = onDelete
        let startDate = Self.parse(record.startDate) ?? .now
        let endDate = record.endDate.flatMap(Self.parse)
        _start = State(initialValue: startDate)
        _hasEnd = State(initialValue: endDate != nil)
        _end = State(initialValue: endDate ?? startDate)
        _note = State(initialValue: record.note)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("开始", selection: $start, displayedComponents: .date)
                    Toggle("已经结束", isOn: $hasEnd)
                    if hasEnd {
                        DatePicker("结束", selection: $end, in: start..., displayedComponents: .date)
                    }
                }
                Section("备注") {
                    TextField("备注（可留空）", text: $note, axis: .vertical)
                        .lineLimit(2...5)
                }
                if let error {
                    Section {
                        Text(error).zmFont(.caption).foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("编辑记录")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                if showsDismiss {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("关闭") { dismiss() }
                    }
                }
                ToolbarItem(placement: .destructiveAction) {
                    Button(role: .destructive) {
                        confirmDelete = true
                    } label: {
                        Image(systemName: "trash")
                    }
                    .disabled(isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isSaving ? "保存中…" : "保存") {
                        Task { await save() }
                    }
                    .disabled(isSaving)
                }
            }
            .confirmationDialog("删除这条经期记录？", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("删除", role: .destructive) {
                    Task { await delete() }
                }
                Button("取消", role: .cancel) {}
            }
        }
    }

    private func save() async {
        guard !isSaving else { return }
        isSaving = true
        error = nil
        defer { isSaving = false }
        let message = await onSave(
            start,
            hasEnd ? max(end, start) : nil,
            note.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        if let message {
            error = message
        } else {
            if showsDismiss { dismiss() }
        }
    }

    private func delete() async {
        guard !isSaving else { return }
        isSaving = true
        error = nil
        defer { isSaving = false }
        if let message = await onDelete() {
            error = message
        } else {
            if showsDismiss { dismiss() }
        }
    }

    private static func parse(_ raw: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: raw)
    }
}

// MARK: - 记录人管理

private struct YuexiPersonManagerView: View {

    let baseURL: URL
    let center: IntegrationCenter
    let onChange: () -> Void

    @State private var persons: [YuexiPerson]
    @State private var editor: EditorTarget?
    @State private var pendingDelete: YuexiPerson?
    @State private var error: String?

    private struct EditorTarget: Identifiable {
        let id = UUID()
        var person: YuexiPerson?
    }

    init(baseURL: URL, center: IntegrationCenter, persons: [YuexiPerson], onChange: @escaping () -> Void) {
        self.baseURL = baseURL
        self.center = center
        self.onChange = onChange
        _persons = State(initialValue: persons)
    }

    var body: some View {
        List {
            if let error {
                Section {
                    Text(error).zmFont(.caption).foregroundStyle(.red)
                }
            }
            Section {
                ForEach(persons) { person in
                    Button {
                        editor = EditorTarget(person: person)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(person.name).zmFont(.subheadline)
                                Text("周期 \(person.cycleLength ?? 28) 天 · 经期 \(person.periodLength ?? 5) 天")
                                    .zmFont(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .zmFont(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .swipeActions {
                        Button(role: .destructive) {
                            pendingDelete = person
                        } label: {
                            Label("删除", systemImage: "trash")
                        }
                    }
                }
            } footer: {
                Text("点一行编辑；删除记录人会连带删除其经期记录。")
            }
        }
        .navigationTitle("记录人")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    editor = EditorTarget(person: nil)
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("添加记录人")
            }
        }
        .sheet(item: $editor) { target in
            YuexiPersonEditorSheet(person: target.person) { name, cycle, period in
                await save(target.person, name: name, cycle: cycle, period: period)
            }
        }
        .confirmationDialog(
            "删除记录人",
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            ),
            presenting: pendingDelete
        ) { person in
            Button("删除", role: .destructive) {
                Task { await delete(person) }
            }
            Button("取消", role: .cancel) {}
        } message: { person in
            Text("「\(person.name)」名下的经期记录会一起删除，且不可恢复。")
        }
    }

    private func cookie() async -> String? {
        if let cookie = center.credential(for: "yuexi")?.cookieHeader { return cookie }
        await center.reauthenticateIfPossible(serviceID: "yuexi", baseURL: baseURL)
        return center.credential(for: "yuexi")?.cookieHeader
    }

    private func client() async -> YuexiClient? {
        guard let cookie = await cookie() else { return nil }
        return YuexiClient(baseURL: baseURL, cookie: cookie)
    }

    private func save(
        _ person: YuexiPerson?,
        name: String,
        cycle: Int,
        period: Int
    ) async -> String? {
        guard let client = await client() else {
            error = "月汐登录已失效，请重新验证。"
            return error
        }
        do {
            if let person {
                try await client.updatePerson(id: person.id, name: name, cycleLength: cycle, periodLength: period)
                if let index = persons.firstIndex(where: { $0.id == person.id }) {
                    persons[index].name = name
                    persons[index].cycleLength = cycle
                    persons[index].periodLength = period
                }
            } else {
                let created = try await client.createPerson(name: name, cycleLength: cycle, periodLength: period)
                persons.append(created)
            }
            onChange()
            return nil
        } catch {
            let message = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
            self.error = message
            return message
        }
    }

    private func delete(_ person: YuexiPerson) async {
        guard let client = await client() else {
            error = "月汐登录已失效，请重新验证。"
            return
        }
        do {
            try await client.deletePerson(id: person.id)
            persons.removeAll { $0.id == person.id }
            onChange()
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }
}

private struct YuexiPersonEditorSheet: View {

    @Environment(\.dismiss) private var dismiss

    let person: YuexiPerson?
    let onSave: (String, Int, Int) async -> String?

    @State private var name: String
    @State private var cycle: Int
    @State private var period: Int
    @State private var isSaving = false
    @State private var error: String?

    init(person: YuexiPerson?, onSave: @escaping (String, Int, Int) async -> String?) {
        self.person = person
        self.onSave = onSave
        _name = State(initialValue: person?.name ?? "")
        _cycle = State(initialValue: person?.cycleLength ?? 28)
        _period = State(initialValue: person?.periodLength ?? 5)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("姓名", text: $name)
                        .zmPlainTextInput()
                    Stepper("周期 \(cycle) 天", value: $cycle, in: 15...60)
                    Stepper("经期 \(period) 天", value: $period, in: 1...15)
                }
                if let error {
                    Section {
                        Text(error).zmFont(.caption).foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle(person == nil ? "添加记录人" : "编辑记录人")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isSaving ? "保存中…" : "保存") {
                        Task { await save() }
                    }
                    .disabled(isSaving || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func save() async {
        guard !isSaving else { return }
        isSaving = true
        error = nil
        defer { isSaving = false }
        let message = await onSave(
            name.trimmingCharacters(in: .whitespacesAndNewlines),
            cycle,
            period
        )
        if let message {
            error = message
        } else {
            dismiss()
        }
    }
}

// MARK: - 周期统计

/// 月汐的周期统计。只读展示服务端算好的均值、规律性与趋势，不做本地推算。
struct YuexiStatsView: View {

    let baseURL: URL
    let center: IntegrationCenter
    let persons: [YuexiPerson]

    @State private var store: YuexiStatsModel

    init(baseURL: URL, center: IntegrationCenter, persons: [YuexiPerson]) {
        self.baseURL = baseURL
        self.center = center
        self.persons = persons
        _store = State(initialValue: YuexiStatsModel(baseURL: baseURL, center: center))
    }

    var body: some View {
        List {
            if persons.isEmpty {
                Section {
                    Text("还没有记录人，先到「记录人」里添加一位。")
                        .zmFont(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if let error = store.error {
                Section {
                    Text(error)
                        .zmFont(.caption)
                        .foregroundStyle(.red)
                    Button("重试") {
                        Task { await store.load() }
                    }
                }
            }

            if store.isLoading && store.stats == nil {
                Section {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("正在计算统计…")
                            .zmFont(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            ForEach(persons) { person in
                if let stats = store.stats?[String(person.id)] {
                    personSections(person, stats: stats)
                } else if store.stats != nil {
                    Section(person.name) {
                        Text("数据不足，先记录几次经期再来看。")
                            .zmFont(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if store.stats != nil {
                Section {
                    Text("统计由月汐服务端按现有记录计算，刷新即更新；修改记录后回到本页会重新拉取。")
                        .zmFont(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("周期统计")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task {
            guard !persons.isEmpty else { return }
            await store.load()
        }
        .refreshable {
            guard !persons.isEmpty else { return }
            await store.load()
        }
    }

    @ViewBuilder
    private func personSections(_ person: YuexiPerson, stats: YuexiCycleStats) -> some View {
        Section {
            HStack(spacing: 10) {
                metric("平均周期", value: average(stats.avgCycleLength, unit: "天"))
                metric("平均经期", value: average(stats.avgPeriodLength, unit: "天"))
                metric("规律性", value: stats.regularity ?? "—")
            }
            LabeledContent("周期范围", value: range(stats))

            if let points = stats.cycleLengths, !points.isEmpty {
                Chart(points) { point in
                    LineMark(
                        x: .value("日期", point.label),
                        y: .value("天数", point.value)
                    )
                    .foregroundStyle(.pink)
                    .interpolationMethod(.catmullRom)

                    PointMark(
                        x: .value("日期", point.label),
                        y: .value("天数", point.value)
                    )
                    .foregroundStyle(.pink)
                }
                .chartYAxisLabel("天")
                .frame(height: 160)
                .padding(.vertical, 4)
            }
        } header: {
            Text(person.name)
        } footer: {
            if let points = stats.cycleLengths, !points.isEmpty {
                Text("周期长度趋势：共 \(points.count) 个周期区间。")
            }
        }

        if let points = stats.periodLengths, !points.isEmpty {
            Section("经期长度") {
                Chart(points) { point in
                    BarMark(
                        x: .value("日期", point.label),
                        y: .value("天数", point.value)
                    )
                    .foregroundStyle(.orange)
                }
                .chartYAxisLabel("天")
                .frame(height: 140)
                .padding(.vertical, 4)
            }
        }

        if let symptoms = stats.symptomCounts, !symptoms.isEmpty {
            Section("症状次数") {
                ForEach(symptoms.sorted { $0.value > $1.value }, id: \.key) { item in
                    HStack {
                        Text(item.key)
                            .zmFont(.subheadline)
                        Spacer()
                        Text("\(item.value) 次")
                            .zmFont(.caption, monospacedDigit: true)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func metric(_ title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .zmFont(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .zmFont(.headline, weight: .semibold, monospacedDigit: true)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color.pink.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func average(_ value: Double?, unit: String) -> String {
        guard let value else { return "—" }
        return String(format: "%.1f", value) + unit
    }

    private func range(_ stats: YuexiCycleStats) -> String {
        guard let min = stats.minCycleLength, let max = stats.maxCycleLength else {
            return "—"
        }
        if let count = stats.cycleCount {
            return "\(min)–\(max) 天 · 基于 \(count) 次"
        }
        return "\(min)–\(max) 天"
    }
}

@MainActor
@Observable
final class YuexiStatsModel {

    let baseURL: URL
    let center: IntegrationCenter

    private(set) var stats: [String: YuexiCycleStats]?
    private(set) var isLoading = false
    private(set) var error: String?

    init(baseURL: URL, center: IntegrationCenter) {
        self.baseURL = baseURL
        self.center = center
    }

    func load() async {
        guard !isLoading else { return }
        isLoading = true
        error = nil
        defer { isLoading = false }

        var cookie = center.credential(for: "yuexi")?.cookieHeader
        if cookie == nil {
            await center.reauthenticateIfPossible(serviceID: "yuexi", baseURL: baseURL)
            cookie = center.credential(for: "yuexi")?.cookieHeader
        }
        guard let cookie else {
            error = "月汐登录已失效，请到设置 → 月汐重新验证。"
            return
        }
        do {
            stats = try await YuexiClient(baseURL: baseURL, cookie: cookie).stats()
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
            center.reportError(error, for: "yuexi")
        }
    }
}
