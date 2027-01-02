import Charts
import SwiftUI
import ZhongmiaoCore

struct QiansiScreen: View {

    @Environment(AppModel.self) private var model
    /// 点通知进来时要直达的那条（纪念日 / 约会 / 提醒）。
    @Environment(\.nativeTarget) private var nativeTarget
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    let service: ServiceDefinition
    let baseURL: URL
    let definition: IntegrationDefinition

    @State private var store: QiansiModel
    @State private var showCredential = false
    @State private var showAnniversarySheet = false
    @State private var showEventSheet = false
    /// 要编辑的纪念日。
    @State private var editTarget: QiansiEditTarget?
    /// 要编辑的联系人。
    @State private var personEditor: QiansiPerson?
    /// 要查看详情的联系人。
    @State private var detailPerson: QiansiPerson?
    /// 全局搜索。
    @State private var showGlobalSearch = false
    /// 新建提醒。
    @State private var showReminderSheet = false
    /// 待确认删除的自定义提醒。
    @State private var reminderDeleteTarget: QiansiReminderDeleteTarget?
    /// 待确认归档的条目。
    @State private var archiveTarget: QiansiArchiveTarget?
    /// 要滚动过去的议程项 id。
    @State private var focusID: String?

    init(
        service: ServiceDefinition,
        baseURL: URL,
        definition: IntegrationDefinition,
        center: IntegrationCenter
    ) {
        self.service = service
        self.baseURL = baseURL
        self.definition = definition
        _store = State(initialValue: QiansiModel(service: service, baseURL: baseURL, center: center))
    }

    var body: some View {
        IntegrationSplitLayout(
            sidebar: {
                if isExpanded {
                    sidebarContent
                } else {
                    sidebarContent
                        .sheet(item: $detailPerson) { person in
                            QiansiPersonDetailSheet(store: store, person: person)
                        }
                }
            },
            detail: {
                if let person = detailPerson {
                    QiansiPersonDetailSheet(store: store, person: person, showsDismiss: false)
                        .id(person.id)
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
        @Bindable var store = store
        return ScrollViewReader { proxy in
            List {
                Section {
                    metrics
                        .listRowInsets(EdgeInsets(top: 8, leading: 14, bottom: 8, trailing: 14))
                }

                if let state = bannerState {
                    Section {
                        IntegrationStatusBanner(
                            state: state,
                            error: store.error ?? store.center.lastErrors["qiansi"],
                            onConfigure: { showCredential = true },
                            onRetry: { Task { await store.refresh() } },
                            isOffline: !model.network.isOnline
                        )
                        .listRowInsets(EdgeInsets())
                    }
                }

                if !store.center.drafts(for: "qiansi").isEmpty {
                    Section {
                        IntegrationOfflineDraftBanner(drafts: store.center.drafts(for: "qiansi")) {
                            Task {
                                await store.center.flushOfflineDrafts()
                                await store.refresh()
                            }
                        }
                    } footer: {
                        Text("离线期间的提醒、纪念日、约会与编辑先存在本机，联网后自动提交。")
                    }
                }

                Section {
                    filterChips
                        .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
                }

                if store.filter == .contacts {
                    contactsSection
                } else {
                    agendaSection
                }

                insightSections
            }
            .onChange(of: focusID) { _, newValue in
                guard let newValue else { return }
                withAnimation(.easeInOut(duration: 0.2)) {
                    proxy.scrollTo(newValue, anchor: .center)
                }
            }
        }
        .navigationTitle(service.name)
        .integrationOfflineBanner(model.network.isOnline)
        #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
        #endif
        .searchable(text: $store.searchText, prompt: "搜索联系人")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button {
                        showAnniversarySheet = true
                    } label: {
                        Label("新建纪念日", systemImage: "birthday.cake")
                    }
                    Button {
                        showEventSheet = true
                    } label: {
                        Label("新建约会", systemImage: "calendar.badge.plus")
                    }
                    Button {
                        showReminderSheet = true
                    } label: {
                        Label("新建提醒", systemImage: "bell.badge")
                    }
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("新建")
            }

            ToolbarItem(placement: .primaryAction) {
                Button {
                    showGlobalSearch = true
                } label: {
                    Image(systemName: "magnifyingglass.circle")
                }
                .accessibilityLabel("全局搜索")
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
        .task(id: nativeTarget?.identifier) {
            await store.loadCache()
            if model.network.isOnline {
                await store.refreshIfNeeded()
            }
            focusTarget()
        }
        .task(id: store.searchText) {
            guard model.network.isOnline else { return }
            await store.searchPeople()
        }
        .onChange(of: store.center.reminderRevision) {
            Task { await store.rescheduleReminders() }
        }
        .refreshWhenIntegrationReady(center: store.center, serviceID: "qiansi") {
            Task {
                guard model.network.isOnline else { return }
                await store.refresh()
            }
        }
        .onChange(of: model.network.isOnline) { _, online in
            if online { Task { await store.refresh() } }
        }
        .sheet(isPresented: $showCredential) {
            CredentialSheet(definition: definition, service: service)
        }
        .sheet(isPresented: $showAnniversarySheet) {
            QiansiAnniversarySheet(store: store)
        }
        .sheet(isPresented: $showEventSheet) {
            QiansiEventSheet(store: store)
        }
        .sheet(item: $editTarget) { target in
            switch target.kind {
            case .anniversary:
                if let original = store.anniversary(id: target.rawID) {
                    QiansiEditAnniversarySheet(store: store, original: original)
                }
            case .event:
                if let original = store.event(id: target.rawID) {
                    QiansiEventEditSheet(store: store, original: original)
                }
            }
        }
        .sheet(item: $personEditor) { person in
            QiansiPersonEditorSheet(store: store, original: person)
        }
        .sheet(isPresented: $showGlobalSearch) {
            QiansiGlobalSearchSheet(store: store)
        }
        .sheet(isPresented: $showReminderSheet) {
            QiansiReminderSheet(store: store)
        }
        .confirmationDialog(
            reminderDeleteTarget.map { "删除提醒「\($0.title)」？" } ?? "删除提醒",
            isPresented: Binding(
                get: { reminderDeleteTarget != nil },
                set: { if !$0 { reminderDeleteTarget = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("删除", role: .destructive) {
                guard let target = reminderDeleteTarget else { return }
                Task { _ = await store.deleteReminder(id: target.id, isOffline: !model.network.isOnline) }
                reminderDeleteTarget = nil
            }
            Button("取消", role: .cancel) { reminderDeleteTarget = nil }
        } message: {
            Text("删除后无法恢复；自动生成的待办不能删除，只能勾掉完成。")
        }
        .confirmationDialog(
            archiveTarget.map { "归档「\($0.title)」？" } ?? "归档",
            isPresented: Binding(
                get: { archiveTarget != nil },
                set: { if !$0 { archiveTarget = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("归档", role: .destructive) {
                guard let target = archiveTarget else { return }
                Task {
                    if target.kind == .anniversary {
                        _ = await store.archiveAnniversary(id: target.rawID, isOffline: !model.network.isOnline)
                    } else {
                        _ = await store.archiveEvent(id: target.rawID, isOffline: !model.network.isOnline)
                    }
                    archiveTarget = nil
                }
            }
            Button("取消", role: .cancel) {
                archiveTarget = nil
            }
        }
    }

    private var bannerState: IntegrationCenter.CredentialState? {
        let state = store.center.state(for: "qiansi")
        if state.isUsable && store.error == nil { return nil }
        return state
    }

    /// 点通知进来时把对应那条展开并滚到它。
    /// 议程项的 id 就是 `kind:原 id`，与提醒里带的目标准确对应。
    private func focusTarget() {
        guard let target = nativeTarget else { return }
        let itemID = "\(target.kind):\(target.identifier)"
        // 目标可能被当前筛选挡在外面（筛的是生日，目标却是约会），先切到全部。
        if !store.filteredAgenda.contains(where: { $0.id == itemID }), store.filter != .reminders {
            store.filter = .reminders
        }
        guard store.filteredAgenda.contains(where: { $0.id == itemID }) else { return }
        store.expandedID = itemID
        focusID = itemID
    }

    /// 提醒是「完成」，不是归档；纪念日与约会可以归档。
    private func archiveAction(for item: QiansiAgendaItem) -> (() -> Void)? {
        switch item.kind {
        case .anniversary:
            return {
                archiveTarget = QiansiArchiveTarget(kind: .anniversary, rawID: item.rawID, title: item.title)
            }
        case .event:
            return {
                archiveTarget = QiansiArchiveTarget(kind: .event, rawID: item.rawID, title: item.title)
            }
        case .reminder:
            return nil
        }
    }

    /// 自定义提醒可以删除；派生提醒（纪念日/承诺/联系节奏）只能勾完成。
    private func reminderDeleteAction(for item: QiansiAgendaItem) -> (() -> Void)? {
        guard item.kind == .reminder else { return nil }
        let raw = item.rawID
        guard !raw.hasPrefix("anniv:"),
            !raw.hasPrefix("promise:"),
            !raw.hasPrefix("contact:")
        else { return nil }
        return {
            reminderDeleteTarget = QiansiReminderDeleteTarget(id: raw, title: item.title)
        }
    }

    private var metrics: some View {
        HStack(spacing: 10) {
            metric("今日", value: store.dueTodayCount, tint: .accentColor)
            metric("未来 7 天", value: store.next7Count, tint: .orange)
            metric("联系人", value: store.peopleCount, tint: .purple)
        }
    }

    private func metric(_ title: String, value: Int, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .zmFont(.caption2)
                .foregroundStyle(.secondary)
            Text("\(value)")
                .zmFont(.title3, weight: .semibold, monospacedDigit: true)
                .foregroundStyle(tint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var filterChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(QiansiModel.Filter.allCases) { filter in
                    Button {
                        store.filter = filter
                    } label: {
                        Text(filter.title)
                            .zmFont(.caption, weight: .medium)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 5)
                            .foregroundStyle(store.filter == filter ? Color.white : Color.secondary)
                            .background(
                                store.filter == filter ? Color.accentColor : Color.secondary.opacity(0.12),
                                in: Capsule()
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder
    private var agendaSection: some View {
        if store.filteredAgenda.isEmpty {
            Section {
                EmptyStateView(
                    symbol: "calendar.badge.clock",
                    title: "这段时间没有安排",
                    message: "新建纪念日或约会，提醒会按应用设置里的时刻排程。"
                )
                .listRowBackground(Color.clear)
            }
        } else {
            ForEach(Array(store.agendaGroups.enumerated()), id: \.offset) { _, group in
                Section {
                    ForEach(group.items) { item in
                        QiansiAgendaRow(
                            item: item,
                            expanded: store.expandedID == item.id,
                            onToggle: {
                                withAnimation(.easeInOut(duration: 0.15)) {
                                    store.expandedID = store.expandedID == item.id ? nil : item.id
                                }
                            },
                            onComplete: {
                                guard let reminderID = item.reminderID else { return }
                                Task { await store.complete(reminderID: reminderID, isOffline: !model.network.isOnline) }
                            },
                            onEdit: item.kind == .reminder
                                ? nil
                                : {
                                    editTarget = QiansiEditTarget(
                                        kind: item.kind == .anniversary ? .anniversary : .event,
                                        rawID: item.rawID
                                    )
                                },
                            onArchive: archiveAction(for: item),
                            onDelete: reminderDeleteAction(for: item)
                        )
                        .id(item.id)
                    }
                } header: {
                    Text(dayLabel(group.day))
                }
            }
        }
    }

    @ViewBuilder
    private var contactsSection: some View {
        if store.people.isEmpty {
            Section {
                EmptyStateView(
                    symbol: "person.2",
                    title: "没有联系人",
                    message: "牵丝里还没有人物记录，或当前搜索没有结果。"
                )
                .listRowBackground(Color.clear)
            }
        } else {
            Section {
                ForEach(store.people) { person in
                    QiansiPersonRow(
                        person: person,
                        expanded: store.expandedID == person.id,
                        onToggle: {
                            withAnimation(.easeInOut(duration: 0.15)) {
                                store.expandedID = store.expandedID == person.id ? nil : person.id
                            }
                        },
                        onEdit: {
                            personEditor = person
                        },
                        onDetail: {
                            detailPerson = person
                        }
                    )
                }
            } header: {
                Text("联系人")
            }
        }
    }

    private func dayLabel(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "今天 · \(date.formatted(.dateTime.month().day()))" }
        if calendar.isDateInTomorrow(date) { return "明天 · \(date.formatted(.dateTime.month().day()))" }
        return date.formatted(.dateTime.month().day().weekday(.abbreviated))
    }

    // MARK: - 洞察区（建议 / 月度 / 分布 / 动态）

    @ViewBuilder
    private var insightSections: some View {
        if let suggestions = store.snapshot?.suggestions, !suggestions.isEmpty {
            Section {
                ForEach(suggestions.prefix(4)) { suggestion in
                    suggestionRow(suggestion)
                }
            } header: {
                Text("智能建议")
            } footer: {
                Text("按纪念日、久未联系与未结借款生成；处理动作仍在对应条目里。")
            }
        }

        if let monthly = store.snapshot?.monthly, !monthly.isEmpty {
            Section {
                monthlyChart(Array(monthly.prefix(12)))
                    .listRowInsets(EdgeInsets(top: 8, leading: 14, bottom: 8, trailing: 14))
            } header: {
                Text("月度活跃 · 近 12 个月")
            } footer: {
                Text("柱高为当月约会、备忘与金钱往来的合计次数。")
            }
        }

        if let grades = store.snapshot?.grades, !grades.isEmpty {
            Section {
                ForEach(grades) { item in
                    gradeRow(item)
                }
            } header: {
                Text("关系分布")
            } footer: {
                Text("按亲密等级统计未归档联系人。")
            }
        }

        if let timeline = store.snapshot?.timeline, !timeline.isEmpty {
            Section {
                ForEach(timeline.prefix(8)) { item in
                    timelineRow(item)
                }
            } header: {
                Text("最近动态")
            } footer: {
                Text("全部联系人汇总的时间线，按发生时间倒序。")
            }
        }

        Section {
            NavigationLink {
                QiansiDataToolsView(
                    baseURL: baseURL,
                    token: store.center.credential(for: "qiansi")?.bearer,
                    persons: store.snapshot?.people ?? []
                ) {
                    Task { await store.refresh() }
                }
            } label: {
                Label("vCard、合并与见面总览", systemImage: "person.2.badge.gearshape")
            }
        }
    }

    private func suggestionRow(_ suggestion: QiansiSuggestion) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: suggestion.symbol)
                .zmFont(.subheadline)
                .foregroundStyle(.tint)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(suggestion.type)
                        .zmFont(.caption)
                        .foregroundStyle(.secondary)
                    if let name = suggestion.personName, !name.isEmpty {
                        Text(name)
                            .zmFont(.caption, weight: .medium)
                    }
                }
                Text(suggestion.message)
                    .zmFont(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 1)
    }

    @ViewBuilder
    private func monthlyChart(_ rows: [QiansiMonthStat]) -> some View {
        let ordered = rows.reversed()
        Chart(ordered, id: \.month) { item in
            BarMark(
                x: .value("月份", item.title),
                y: .value("次数", item.total)
            )
            .foregroundStyle(Color.accentColor)
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 6))
        }
        .frame(height: 130)
    }

    private func gradeRow(_ item: QiansiGradeDist) -> some View {
        HStack {
            CapsuleTag(text: relationshipTitle(item.grade), tint: .purple)
            Spacer(minLength: 8)
            ProgressView(
                value: Double(item.count), total: Double(max(store.snapshot?.grades?.map(\.count).max() ?? 1, 1))
            )
            .frame(width: 90)
            Text("\(item.count) 人")
                .zmFont(.caption, weight: .medium, monospacedDigit: true)
                .foregroundStyle(.secondary)
                .frame(width: 52, alignment: .trailing)
        }
        .padding(.vertical, 1)
    }

    private func relationshipTitle(_ grade: Int) -> String {
        switch grade {
        case 5: "至交"
        case 4: "好友"
        case 3: "常联系"
        case 2: "认识"
        case 1: "点头之交"
        default: "弱联系"
        }
    }

    private func timelineRow(_ item: QiansiTimelineItem) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(dayText(item.date))
                .zmFont(.caption, monospacedDigit: true)
                .foregroundStyle(.secondary)
                .frame(width: 92, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .zmFont(.subheadline)
                    .lineLimit(2)
                HStack(spacing: 6) {
                    if let type = item.type, !type.isEmpty {
                        Text(itemTypeName(type))
                            .zmFont(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    if let name = item.personName, !name.isEmpty {
                        Text(name)
                            .zmFont(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    if let gap = item.gapDays, gap > 0 {
                        Text("间隔 \(gap) 天")
                            .zmFont(.caption2, monospacedDigit: true)
                            .foregroundStyle(.tertiary)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.vertical, 1)
    }

    private func dayText(_ raw: String) -> String {
        if let date = IntegrationDate.parse(raw) { return IntegrationDate.display(date) }
        return raw
    }

    private func itemTypeName(_ type: String) -> String {
        switch type {
        case "event": "约会"
        case "memo": "备忘"
        case "transaction": "往来"
        default: type
        }
    }
}

private struct QiansiAgendaRow: View {

    let item: QiansiAgendaItem
    let expanded: Bool
    let onToggle: () -> Void
    let onComplete: () -> Void
    /// 编辑（目前只有纪念日可改）。
    let onEdit: (() -> Void)?
    /// 归档。
    let onArchive: (() -> Void)?
    /// 删除自定义提醒。
    let onDelete: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: onToggle) {
                HStack(spacing: 10) {
                    Image(systemName: item.kind.symbol)
                        .zmFont(.footnote, weight: .semibold)
                        .foregroundStyle(tint)
                        .frame(width: 22)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title)
                            .zmFont(.subheadline, weight: .medium)
                        Text(item.subtitle.isEmpty ? item.kind.title : item.subtitle)
                            .zmFont(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 6)

                    Text(remainingLabel)
                        .zmFont(.caption2, weight: .medium)
                        .foregroundStyle(item.daysUntil == 0 ? .orange : .secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded {
                VStack(alignment: .leading, spacing: 7) {
                    Label(
                        item.date.formatted(.dateTime.year().month().day().weekday(.abbreviated)),
                        systemImage: "calendar"
                    )
                    .zmFont(.caption)
                    .foregroundStyle(.secondary)

                    if item.kind == .reminder, item.reminderID != nil {
                        Button("完成提醒") {
                            onComplete()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }

                    if onEdit != nil || onArchive != nil || onDelete != nil {
                        HStack(spacing: 8) {
                            if let onEdit {
                                Button("编辑", action: onEdit)
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                            }
                            if let onArchive {
                                Button("归档", action: onArchive)
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                    .tint(.orange)
                            }
                            if let onDelete {
                                Button("删除", role: .destructive, action: onDelete)
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                    .tint(.red)
                            }
                        }
                    }
                }
                .padding(.leading, 32)
                .transition(.opacity)
            }
        }
        .padding(.vertical, 2)
    }

    private var tint: Color {
        switch item.kind {
        case .anniversary: .pink
        case .event: .blue
        case .reminder: .orange
        }
    }

    private var remainingLabel: String {
        guard let days = item.daysUntil else { return item.kind.title }
        return switch days {
        case ..<0: "已过"
        case 0: "今天"
        case 1: "明天"
        default: "\(days) 天后"
        }
    }
}

private struct QiansiPersonRow: View {

    let person: QiansiPerson
    let expanded: Bool
    let onToggle: () -> Void
    let onEdit: () -> Void
    let onDetail: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: onToggle) {
                HStack(spacing: 10) {
                    Image(systemName: "person.crop.circle")
                        .zmFont(.title3)
                        .foregroundStyle(.purple)
                        .frame(width: 24)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(person.name)
                            .zmFont(.subheadline, weight: .medium)
                        Text(subtitle)
                            .zmFont(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 6)

                    if let grade = person.grade {
                        CapsuleTag(text: gradeTitle(grade), tint: .purple)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded {
                VStack(alignment: .leading, spacing: 7) {
                    if let phone = person.phone, !phone.isEmpty {
                        HStack(spacing: 10) {
                            Label(phone, systemImage: "phone")
                                .zmFont(.caption)
                            Button("拨打") { call(phone) }
                                .buttonStyle(.borderless)
                                .zmFont(.caption, weight: .semibold)
                            Button("复制") {
                                Pasteboard.copy(phone)
                            }
                            .buttonStyle(.borderless)
                            .zmFont(.caption)
                        }
                    }
                    if let birthday = person.birthday, !birthday.isEmpty {
                        Label(
                            birthday + (person.birthdayIsLunar == true ? " · 农历" : ""),
                            systemImage: "birthday.cake"
                        )
                        .zmFont(.caption)
                        .foregroundStyle(.secondary)
                    }
                    if let last = person.stats?.lastContact, !last.isEmpty {
                        Label("上次联系：\(last)", systemImage: "clock")
                            .zmFont(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if let meetings = person.stats?.meetingCount {
                        Label("见面 \(meetings) 次", systemImage: "person.2")
                            .zmFont(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if let notes = person.notes, !notes.isEmpty {
                        Text(notes)
                            .zmFont(.caption)
                            .foregroundStyle(.tertiary)
                            .lineLimit(3)
                    }
                    Button(action: onDetail) {
                        Label("查看详情", systemImage: "person.text.rectangle")
                            .zmFont(.caption)
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.tint)

                    Button(action: onEdit) {
                        Label("编辑联系人", systemImage: "square.and.pencil")
                            .zmFont(.caption)
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.tint)
                }
                .padding(.leading, 34)
                .transition(.opacity)
            }
        }
        .padding(.vertical, 2)
    }

    private var subtitle: String {
        [
            person.nickname,
            person.location,
            person.phone,
        ]
        .compactMap { $0 }
        .filter { !$0.isEmpty }
        .joined(separator: " · ")
    }

    private func gradeTitle(_ grade: Int) -> String {
        return switch grade {
        case 5: "至交"
        case 4: "好友"
        case 3: "常联系"
        case 2: "认识"
        case 1: "点头之交"
        default: "弱联系"
        }
    }

    private func call(_ phone: String) {
        let digits = phone.filter { $0.isNumber || $0 == "+" }
        guard let url = URL(string: "tel:\(digits)") else { return }
        Platform.openExternally(url)
    }
}

private struct QiansiAnniversarySheet: View {

    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    let store: QiansiModel

    @State private var title = ""
    @State private var date = Date()
    @State private var personID: String?
    @State private var isLunar = false
    @State private var repeatYearly = true
    @State private var remindDays: Set<Int> = [7, 3, 1, 0]
    @State private var isSaving = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("标题（如：妈妈生日）", text: $title)
                    DatePicker("日期", selection: $date, displayedComponents: .date)
                    Picker("关联联系人", selection: $personID) {
                        Text("不关联").tag(nil as String?)
                        ForEach(store.snapshot?.people ?? []) { person in
                            Text(person.name).tag(person.id as String?)
                        }
                    }
                    Toggle("农历", isOn: $isLunar)
                    Toggle("每年重复", isOn: $repeatYearly)
                } header: {
                    Text("纪念日")
                }

                Section {
                    HStack(spacing: 7) {
                        ForEach([0, 1, 3, 7], id: \.self) { day in
                            Button {
                                if remindDays.contains(day) {
                                    remindDays.remove(day)
                                } else {
                                    remindDays.insert(day)
                                }
                            } label: {
                                Text(day == 0 ? "当天" : "\(day) 天前")
                                    .zmFont(.caption, weight: .medium)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 5)
                                    .foregroundStyle(remindDays.contains(day) ? Color.white : Color.secondary)
                                    .background(
                                        remindDays.contains(day) ? Color.accentColor : Color.secondary.opacity(0.12),
                                        in: Capsule()
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                } header: {
                    Text("提前提醒")
                } footer: {
                    Text("按应用设置里的全局时刻投递本地通知。")
                }

                if let error {
                    Section {
                        Text(error).zmFont(.caption).foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("新建纪念日")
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
                    .disabled(isSaving || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .interactiveDismissDisabled(isSaving)
        }
    }

    private func save() async {
        isSaving = true
        error = nil
        let ok = await store.createAnniversary(
            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            date: date,
            personID: personID,
            isLunar: isLunar,
            repeatYearly: repeatYearly,
            remindDays: remindDays.sorted(),
            isOffline: !model.network.isOnline
        )
        isSaving = false
        if ok {
            dismiss()
        } else {
            error = store.error ?? "保存失败"
        }
    }
}

/// 要编辑的条目。纪念日与约会共用，靠 kind 区分。
struct QiansiEditTarget: Identifiable {
    enum Kind: String {
        case anniversary
        case event
    }
    let kind: Kind
    let rawID: String
    var id: String { "\(kind.rawValue):\(rawID)" }
}

/// 待归档的条目。
struct QiansiArchiveTarget: Identifiable {
    enum Kind: String {
        case anniversary
        case event
    }
    let kind: Kind
    let rawID: String
    let title: String
    var id: String { "\(kind.rawValue):\(rawID)" }
}

/// 编辑已有的纪念日。
///
/// 服务端的 UPDATE 是全量覆盖（不改的列会被写空），所以这里按原始记录回写，
/// 只把用户真正改过的字段换掉。
private struct QiansiEditAnniversarySheet: View {

    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model

    let store: QiansiModel
    let original: QiansiAnniversary

    @State private var title: String
    @State private var date: Date
    @State private var personID: String?
    @State private var isLunar: Bool
    @State private var repeatYearly: Bool
    @State private var remindDays: Set<Int>
    @State private var isSaving = false
    @State private var error: String?

    init(store: QiansiModel, original: QiansiAnniversary) {
        self.store = store
        self.original = original
        _title = State(initialValue: original.title)
        _date = State(initialValue: QiansiLocalDate.parse(original.date) ?? .now)
        _personID = State(initialValue: original.personId)
        _isLunar = State(initialValue: original.isLunar ?? false)
        _repeatYearly = State(initialValue: original.repeatYearly ?? true)
        _remindDays = State(
            initialValue: Set(
                (original.remindDays ?? "")
                    .split(separator: ",")
                    .compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            ))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("标题（如：妈妈生日）", text: $title)
                    DatePicker("日期", selection: $date, displayedComponents: .date)
                    Picker("关联联系人", selection: $personID) {
                        Text("不关联").tag(nil as String?)
                        ForEach(store.snapshot?.people ?? []) { person in
                            Text(person.name).tag(person.id as String?)
                        }
                    }
                    Toggle("农历", isOn: $isLunar)
                    Toggle("每年重复", isOn: $repeatYearly)
                } header: {
                    Text("纪念日")
                }

                Section {
                    HStack(spacing: 7) {
                        ForEach([0, 1, 3, 7], id: \.self) { day in
                            Button {
                                if remindDays.contains(day) {
                                    remindDays.remove(day)
                                } else {
                                    remindDays.insert(day)
                                }
                            } label: {
                                Text(day == 0 ? "当天" : "\(day) 天前")
                                    .zmFont(.caption, weight: .medium)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 5)
                                    .foregroundStyle(remindDays.contains(day) ? Color.white : Color.secondary)
                                    .background(
                                        remindDays.contains(day) ? Color.accentColor : Color.secondary.opacity(0.12),
                                        in: Capsule()
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                } header: {
                    Text("提前提醒")
                } footer: {
                    Text("按应用设置里的全局时刻投递本地通知。")
                }

                if let error {
                    Section {
                        Text(error).zmFont(.caption).foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("编辑纪念日")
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
                    .disabled(isSaving || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .interactiveDismissDisabled(isSaving)
        }
    }

    private func save() async {
        isSaving = true
        error = nil
        let ok = await store.updateAnniversary(
            original,
            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            date: date,
            personID: personID,
            isLunar: isLunar,
            repeatYearly: repeatYearly,
            remindDays: remindDays.sorted(),
            isOffline: !model.network.isOnline
        )
        isSaving = false
        if ok {
            dismiss()
        } else {
            error = store.error ?? "保存失败"
        }
    }
}

private struct QiansiEventSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    let store: QiansiModel

    @State private var title = ""
    @State private var date = Date()
    @State private var location = ""
    @State private var selected: Set<String> = []
    @State private var isSaving = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("标题（如：和老王喝茶）", text: $title)
                    DatePicker("日期", selection: $date, displayedComponents: .date)
                    TextField("地点（可选）", text: $location)
                } header: {
                    Text("约会")
                }

                Section {
                    let people = store.snapshot?.people ?? []
                    if people.isEmpty {
                        Text("还没有联系人可选。").foregroundStyle(.secondary)
                    } else {
                        ForEach(people) { person in
                            Button {
                                if selected.contains(person.id) {
                                    selected.remove(person.id)
                                } else {
                                    selected.insert(person.id)
                                }
                            } label: {
                                HStack {
                                    Text(person.name)
                                    Spacer()
                                    if selected.contains(person.id) {
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(Color.accentColor)
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                } header: {
                    Text("参与人")
                } footer: {
                    Text("约会会在设置的全局时刻提前提醒。")
                }

                if let error {
                    Section {
                        Text(error).zmFont(.caption).foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("新建约会")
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
                    .disabled(isSaving || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .interactiveDismissDisabled(isSaving)
        }
    }

    private func save() async {
        isSaving = true
        error = nil
        let ok = await store.createEvent(
            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            date: date,
            participantIDs: Array(selected),
            location: location.trimmingCharacters(in: .whitespacesAndNewlines),
            isOffline: !model.network.isOnline
        )
        isSaving = false
        if ok {
            dismiss()
        } else {
            error = store.error ?? "保存失败"
        }
    }
}

/// 编辑已有的约会。
///
/// 服务端 PUT 是整行覆盖，客户端会先读原始对象再回写，表单只负责标题/日期/地点/参与人/备注。
private struct QiansiEventEditSheet: View {

    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model

    let store: QiansiModel
    let original: QiansiEvent

    @State private var title: String
    @State private var date: Date
    @State private var location: String
    @State private var summary: String
    @State private var selected: Set<String>
    @State private var isSaving = false
    @State private var error: String?

    init(store: QiansiModel, original: QiansiEvent) {
        self.store = store
        self.original = original
        _title = State(initialValue: original.title)
        _date = State(initialValue: QiansiLocalDate.parse(original.eventDate) ?? .now)
        _location = State(initialValue: original.location ?? "")
        _summary = State(initialValue: original.summary ?? "")
        _selected = State(initialValue: Set(original.participants?.map(\.id) ?? []))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("标题（如：和老王喝茶）", text: $title)
                    DatePicker("日期", selection: $date, displayedComponents: .date)
                    TextField("地点（可选）", text: $location)
                    TextField("备注（可选）", text: $summary, axis: .vertical)
                        .lineLimit(2...4)
                } header: {
                    Text("约会")
                }

                Section {
                    let people = store.snapshot?.people ?? []
                    if people.isEmpty {
                        Text("还没有联系人可选。").foregroundStyle(.secondary)
                    } else {
                        ForEach(people) { person in
                            Button {
                                if selected.contains(person.id) {
                                    selected.remove(person.id)
                                } else {
                                    selected.insert(person.id)
                                }
                            } label: {
                                HStack {
                                    Text(person.name)
                                    Spacer()
                                    if selected.contains(person.id) {
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(Color.accentColor)
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                } header: {
                    Text("参与人")
                } footer: {
                    Text("约会会在设置的全局时刻提前提醒。")
                }

                if let error {
                    Section {
                        Text(error).zmFont(.caption).foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("编辑约会")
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
                    .disabled(isSaving || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .interactiveDismissDisabled(isSaving)
        }
    }

    private func save() async {
        isSaving = true
        error = nil
        let trimmedSummary = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        let ok = await store.updateEvent(
            original,
            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            date: date,
            participantIDs: Array(selected),
            location: location.trimmingCharacters(in: .whitespacesAndNewlines),
            summary: trimmedSummary,
            isOffline: !model.network.isOnline
        )
        isSaving = false
        if ok {
            dismiss()
        } else {
            error = store.error ?? "保存失败"
        }
    }
}

// MARK: - 联系人编辑

private struct QiansiPersonEditorSheet: View {

    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model

    let store: QiansiModel
    let original: QiansiPerson

    @State private var name: String
    @State private var nickname: String
    @State private var phone: String
    @State private var wechat: String
    @State private var location: String
    @State private var notes: String
    @State private var gender: String
    @State private var grade: Int
    @State private var hasBirthday: Bool
    @State private var birthday: Date
    @State private var birthdayIsLunar: Bool
    @State private var isSaving = false
    @State private var error: String?

    init(store: QiansiModel, original: QiansiPerson) {
        self.store = store
        self.original = original
        _name = State(initialValue: original.name)
        _nickname = State(initialValue: original.nickname ?? "")
        _phone = State(initialValue: original.phone ?? "")
        _wechat = State(initialValue: original.wechat ?? "")
        _location = State(initialValue: original.location ?? "")
        _notes = State(initialValue: original.notes ?? "")
        _gender = State(initialValue: original.gender ?? "")
        _grade = State(initialValue: original.grade ?? 0)
        let parsed = Self.parseDay(original.birthday)
        _hasBirthday = State(initialValue: parsed != nil)
        _birthday = State(initialValue: parsed ?? .now)
        _birthdayIsLunar = State(initialValue: original.birthdayIsLunar ?? false)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("姓名", text: $name)
                        .zmPlainTextInput()
                    TextField("昵称", text: $nickname)
                        .zmPlainTextInput()
                    Picker("性别", selection: $gender) {
                        Text("未填").tag("")
                        Text("男").tag("M")
                        Text("女").tag("F")
                    }
                }

                Section("联系方式") {
                    TextField("电话", text: $phone)
                        #if os(iOS)
                            .keyboardType(.phonePad)
                        #endif
                    TextField("微信", text: $wechat)
                        .zmPlainTextInput()
                    TextField("所在地", text: $location)
                        .zmPlainTextInput()
                }

                Section("生日与关系") {
                    Toggle("记录生日", isOn: $hasBirthday)
                    if hasBirthday {
                        DatePicker("生日", selection: $birthday, displayedComponents: .date)
                        Toggle("农历", isOn: $birthdayIsLunar)
                    }
                    Picker("亲密等级", selection: $grade) {
                        Text("未分级").tag(0)
                        Text("点头之交").tag(1)
                        Text("认识").tag(2)
                        Text("常联系").tag(3)
                        Text("好友").tag(4)
                        Text("至交").tag(5)
                    }
                }

                Section("备注") {
                    TextField("备注", text: $notes, axis: .vertical)
                        .lineLimit(2...6)
                }

                if let error {
                    Section {
                        Text(error).zmFont(.caption).foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("编辑联系人")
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

        var updated = original
        updated.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.nickname = nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.phone = phone.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.wechat = wechat.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.location = location.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.gender = gender
        updated.grade = grade
        updated.birthday = hasBirthday ? Self.dayString(birthday) : ""
        updated.birthdayIsLunar = hasBirthday && birthdayIsLunar

        if let message = await store.updatePerson(updated, isOffline: !model.network.isOnline) {
            error = message
        } else {
            dismiss()
        }
    }

    private static func parseDay(_ raw: String?) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: raw)
    }

    private static func dayString(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}

// MARK: - 联系人详情

private struct QiansiPersonDetailSheet: View {

    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model

    let store: QiansiModel
    let person: QiansiPerson

    /// 窄屏 sheet 呈现（需要关闭按钮）；双栏右栏传 false——右栏里 dismiss
    /// 会把整个服务页从外层栈 pop 掉，且不需要手动关闭。
    var showsDismiss = true

    var body: some View {
        NavigationStack {
            List {
                profileSection

                if store.isLoadingPersonDetail && store.personDetail == nil {
                    Section {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("正在加载详情…")
                                .zmFont(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                } else if let error = store.personDetailError {
                    if model.network.isOnline {
                        Section {
                            Label("详情加载失败", systemImage: "exclamationmark.triangle")
                                .zmFont(.caption, weight: .medium)
                                .foregroundStyle(.orange)
                            Text(error)
                                .zmFont(.caption2)
                                .foregroundStyle(.secondary)
                            Button("重试") {
                                Task { await store.loadPersonDetail(personID: person.id) }
                            }
                            .zmFont(.caption)
                        }
                    } else {
                        Section {
                            Label("当前离线", systemImage: "wifi.slash")
                                .zmFont(.caption, weight: .medium)
                            Text("只显示缓存中的基础资料；互动、字段与时间线需要联网后加载。")
                                .zmFont(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                } else if let detail = store.personDetail {
                    intimacySection(detail.intimacy)
                    fieldsSection(detail.fields)
                    introSection(detail)
                    timelineSection(detail.timeline)
                }
            }
            .navigationTitle(person.name)
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                if showsDismiss {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("完成") { dismiss() }
                    }
                }
            }
            .task {
                guard model.network.isOnline else { return }
                await store.loadPersonDetail(personID: person.id)
            }
            .refreshable {
                guard model.network.isOnline else { return }
                await store.loadPersonDetail(personID: person.id)
            }
        }
    }

    private var profileSection: some View {
        Section {
            if let grade = person.grade {
                LabeledContent("关系", value: qiansiGradeTitle(grade))
            }
            if let nickname = person.nickname, !nickname.isEmpty {
                LabeledContent("昵称", value: nickname)
            }
            if let phone = person.phone, !phone.isEmpty {
                LabeledContent("电话", value: phone)
            }
            if let wechat = person.wechat, !wechat.isEmpty {
                LabeledContent("微信", value: wechat)
            }
            if let location = person.location, !location.isEmpty {
                LabeledContent("所在地", value: location)
            }
            if let birthday = person.birthday, !birthday.isEmpty {
                LabeledContent(
                    "生日",
                    value: birthday + (person.birthdayIsLunar == true ? " · 农历" : "")
                )
            }
            if let stats = person.stats {
                if let last = stats.lastContact, !last.isEmpty {
                    LabeledContent("上次联系", value: String(last.prefix(10)))
                }
                if let meetings = stats.meetingCount {
                    LabeledContent("见面次数", value: "\(meetings) 次")
                }
                if let gap = stats.avgMeetingGapDays, gap > 0 {
                    LabeledContent("平均间隔", value: "\(gap) 天")
                }
            }
            if let notes = person.notes, !notes.isEmpty {
                Text(notes)
                    .zmFont(.caption)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("资料")
        }
    }

    @ViewBuilder
    private func intimacySection(_ intimacy: QiansiIntimacy?) -> some View {
        if let intimacy {
            Section {
                HStack(spacing: 14) {
                    detailMetric("亲密度", value: "\(intimacy.currentScore ?? 0)", tint: .purple)
                    detailMetric("近 60 天往来", value: "\(intimacy.recentEvents ?? 0)", tint: .orange)
                    detailMetric("关系等级", value: qiansiGradeTitle(intimacy.grade ?? 0), tint: .blue)
                }
                if let last = intimacy.lastInteraction, !last.isEmpty {
                    LabeledContent("最近互动", value: String(last.prefix(10)))
                }
                let trend = intimacy.trend ?? []
                if trend.count >= 2 {
                    Chart(trend) { point in
                        LineMark(
                            x: .value("日期", point.day),
                            y: .value("亲密度", point.score)
                        )
                        .foregroundStyle(.purple)
                    }
                    .frame(height: 150)
                    .padding(.vertical, 4)
                }
            } header: {
                Text("亲密度")
            }
        }
    }

    @ViewBuilder
    private func fieldsSection(_ fields: [QiansiPersonField]) -> some View {
        if !fields.isEmpty {
            Section {
                ForEach(fields) { field in
                    LabeledContent(field.label, value: field.value ?? "")
                }
            } header: {
                Text("自定义字段")
            }
        }
    }

    @ViewBuilder
    private func introSection(_ detail: QiansiPersonDetail) -> some View {
        if let path = detail.introPath, let chain = path.chain, !chain.isEmpty {
            Section {
                let names = chain.map(\.name)
                Text(names.joined(separator: " → "))
                    .zmFont(.subheadline)
                if path.reachesSelf == true {
                    Label("路径可追溯到我", systemImage: "checkmark.circle")
                        .zmFont(.caption2)
                        .foregroundStyle(.green)
                }
                if path.broken == true {
                    Label("路径中断：中间有人已不在联系人里", systemImage: "link.badge.plus")
                        .zmFont(.caption2)
                        .foregroundStyle(.orange)
                }
                if path.cyclic == true {
                    Label("引荐关系里存在环", systemImage: "exclamationmark.triangle")
                        .zmFont(.caption2)
                        .foregroundStyle(.orange)
                }
                if let direct = path.directTypes, !direct.isEmpty {
                    Label("直接关系：\(direct.joined(separator: "、"))", systemImage: "person.line.dotted.person")
                        .zmFont(.caption2)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("认识路径")
            }
        } else if let error = detail.introPathError {
            Section {
                Text(error)
                    .zmFont(.caption2)
                    .foregroundStyle(.secondary)
            } header: {
                Text("认识路径")
            }
        }
    }

    @ViewBuilder
    private func timelineSection(_ timeline: [QiansiTimelineItem]) -> some View {
        Section {
            if timeline.isEmpty {
                Text("还没有往来记录")
                    .zmFont(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(timeline) { item in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: item.symbol)
                            .zmFont(.caption)
                            .foregroundStyle(.purple)
                            .frame(width: 20)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title)
                                .zmFont(.subheadline)
                                .lineLimit(2)
                            Text(
                                [String(item.date.prefix(10)), item.typeTitle]
                                    .filter { !$0.isEmpty }
                                    .joined(separator: " · ")
                            )
                            .zmFont(.caption2)
                            .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 6)
                        if let gap = item.gapDays, gap > 0 {
                            Text("隔 \(gap) 天")
                                .zmFont(.caption2, monospacedDigit: true)
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        } header: {
            Text("时间线")
        }
    }

    private func detailMetric(_ title: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .zmFont(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .zmFont(.subheadline, weight: .semibold, monospacedDigit: true)
                .foregroundStyle(tint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private func qiansiGradeTitle(_ grade: Int) -> String {
    switch grade {
    case 5: "至交"
    case 4: "好友"
    case 3: "常联系"
    case 2: "认识"
    case 1: "点头之交"
    default: "弱联系"
    }
}

// MARK: - 全局搜索

private struct QiansiGlobalSearchSheet: View {

    @Environment(\.dismiss) private var dismiss

    let store: QiansiModel

    @State private var query = ""

    var body: some View {
        NavigationStack {
            List {
                if store.isSearchingGlobal {
                    Section {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("正在搜索…")
                                .zmFont(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                } else if let error = store.globalSearchError {
                    Section {
                        Text(error)
                            .zmFont(.caption)
                            .foregroundStyle(.red)
                    }
                } else if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Section {
                        EmptyStateView(
                            symbol: "magnifyingglass",
                            title: "搜索全部记录",
                            message: "联系人、约会、备忘、往来金额与纪念日会一起检索。"
                        )
                        .listRowBackground(Color.clear)
                    }
                } else if store.globalSearchResults.isEmpty {
                    Section {
                        EmptyStateView(
                            symbol: "magnifyingglass",
                            title: "没有匹配结果",
                            message: "换个关键词再试一次。"
                        )
                        .listRowBackground(Color.clear)
                    }
                } else {
                    Section {
                        ForEach(store.globalSearchResults) { result in
                            HStack(spacing: 10) {
                                Image(systemName: result.symbol)
                                    .zmFont(.footnote, weight: .semibold)
                                    .foregroundStyle(.purple)
                                    .frame(width: 22)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(result.title)
                                        .zmFont(.subheadline)
                                        .lineLimit(2)
                                    Text(resultSubtitle(result))
                                        .zmFont(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 6)
                                Text(result.typeTitle)
                                    .zmFont(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.vertical, 2)
                        }
                    } header: {
                        Text("\(store.globalSearchResults.count) 条结果")
                    }
                }
            }
            .navigationTitle("全局搜索")
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
            .searchable(text: $query, prompt: "搜索联系人、约会、备忘、往来")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .task(id: query) {
                let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else {
                    await store.searchGlobal("")
                    return
                }
                try? await Task.sleep(nanoseconds: 300_000_000)
                guard !Task.isCancelled else { return }
                await store.searchGlobal(trimmed)
            }
        }
    }

    private func resultSubtitle(_ result: QiansiSearchResult) -> String {
        [result.date.map { String($0.prefix(10)) }, result.subtitle]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }
}

// MARK: - 新建提醒

private struct QiansiReminderSheet: View {

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    let store: QiansiModel

    @State private var title = ""
    @State private var dueDate = Date().addingTimeInterval(3600)
    @State private var personID = ""
    @State private var isSaving = false
    @State private var message: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("提醒内容", text: $title)
                    DatePicker(
                        "时间",
                        selection: $dueDate,
                        displayedComponents: [.date, .hourAndMinute]
                    )
                } header: {
                    Text("提醒")
                }

                Section {
                    Picker("关联联系人", selection: $personID) {
                        Text("不关联").tag("")
                        ForEach(store.people) { person in
                            Text(person.name).tag(person.id)
                        }
                    }
                } footer: {
                    Text("关联联系人后，提醒会显示在往来与时间线里。")
                }

                if let message {
                    Section {
                        Text(message)
                            .zmFont(.caption)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("新建提醒")
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .disabled(isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        Task { await save() }
                    } label: {
                        if isSaving {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("保存")
                        }
                    }
                    .disabled(isSaving || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .interactiveDismissDisabled(isSaving)
        }
    }

    private func save() async {
        isSaving = true
        message = nil
        let ok = await store.createReminder(
            title: title,
            dueAt: dueDate,
            personID: personID.isEmpty ? nil : personID,
            isOffline: !model.network.isOnline
        )
        isSaving = false
        if ok {
            model.toast = "提醒已创建"
            dismiss()
        } else {
            message = store.error ?? "保存失败，请稍后再试"
        }
    }
}

/// 待删除的自定义提醒。
private struct QiansiReminderDeleteTarget: Identifiable {
    let id: String
    let title: String
}
