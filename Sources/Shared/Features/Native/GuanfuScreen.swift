import Charts
import SwiftUI
import ZhongmiaoCore

/// 观复原生看板：近 30 天概览、时间轴事件、来源分布与数据源同步。
struct GuanfuScreen: View {

    @Environment(AppModel.self) private var model

    let service: ServiceDefinition
    let baseURL: URL
    let definition: IntegrationDefinition

    @State private var store: IntegrationSnapshotModel<GuanfuSnapshot>
    @State private var query = ""
    @State private var sourceFilter: String?
    @State private var selectedEvent: GuanfuEvent?
    @State private var isSyncingAll = false
    @State private var syncingSources: Set<String> = []
    @State private var actionError: String?
    @State private var actionNote: String?

    init(
        service: ServiceDefinition,
        baseURL: URL,
        definition: IntegrationDefinition,
        center: IntegrationCenter
    ) {
        self.service = service
        self.baseURL = baseURL
        self.definition = definition
        _store = State(
            initialValue: IntegrationSnapshotModel(
                serviceID: "guanfu",
                baseURL: baseURL,
                center: center,
                loader: {
                    let client = GuanfuClient(baseURL: baseURL)
                    let to = IntegrationDate.dayString(.now)
                    let from = IntegrationDate.dayString(daysAgo: 29)
                    async let overview = client.overview(from: from, to: to)
                    async let events = client.events(from: from, to: to, limit: 200)
                    async let sources = client.sources()
                    async let history = client.syncHistory(limit: 20)
                    let fetchedOverview = try await overview
                    let fetchedEvents = try await events
                    let fetchedSources = (try? await sources) ?? []
                    let fetchedHistory = try? await history
                    return GuanfuSnapshot(
                        overview: fetchedOverview,
                        events: fetchedEvents,
                        sources: fetchedSources,
                        syncHistory: fetchedHistory
                    )
                }
            ))
    }

    var body: some View {
        List {
            Section {
                overviewCard
                    .listRowInsets(EdgeInsets(top: 8, leading: 14, bottom: 8, trailing: 14))
            }

            if let error = store.error {
                Section {
                    IntegrationStatusBanner(
                        state: store.center.state(for: "guanfu"),
                        error: error,
                        onConfigure: {},
                        onRetry: { Task { await store.refresh() } },
                        isOffline: !model.network.isOnline
                    )
                    .listRowInsets(EdgeInsets())
                }
            }

            actionStatusSection

            if let overview = store.snapshot?.overview, !overview.sources.isEmpty {
                distributionSection(overview)
            }

            timelineControls

            timelineSections

            sourcesSection
            syncHistorySection
        }
        .navigationTitle(service.name)
        #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
        #endif
        .integrationOfflineBanner(model.network.isOnline)
        .toolbar {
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
            await store.refreshIfNeeded()
        }
        .onChange(of: model.network.isOnline) { _, online in
            if online { Task { await store.refresh() } }
        }
        .sheet(item: $selectedEvent) { event in
            GuanfuEventDetailSheet(event: event, service: service)
        }
    }

    // MARK: - 概览

    private var overviewCard: some View {
        let overview = store.snapshot?.overview
        let events = store.snapshot?.events ?? []
        let totalCount = overview?.totalCount ?? events.count
        let currency = overview?.primaryCurrency
        let totals = overview?.primaryTotals
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("近 30 天")
                    .zmFont(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                if let overview {
                    Text("\(overview.from) 至 \(overview.to)")
                        .zmFont(.caption2, monospacedDigit: true)
                        .foregroundStyle(.tertiary)
                }
            }

            HStack(spacing: 10) {
                metric("事件", value: "\(totalCount)", tint: .accentColor)
                metric(
                    "收入", value: totals.map { GuanfuMoney.format(cents: $0.incomeCents, currency: currency) } ?? "—",
                    tint: .green)
                metric(
                    "支出", value: totals.map { GuanfuMoney.format(cents: $0.expenseCents, currency: currency) } ?? "—",
                    tint: .orange)
            }

            if let points = dayPoints(overview), !points.isEmpty {
                Chart(points) { point in
                    BarMark(
                        x: .value("日期", point.date, unit: .day),
                        y: .value("事件", point.count)
                    )
                    .foregroundStyle(Color.accentColor.gradient)
                    .cornerRadius(2)
                }
                .frame(height: 130)
                .chartXAxis {
                    AxisMarks(values: .stride(by: .day, count: 7)) { _ in
                        AxisGridLine()
                        AxisValueLabel(format: .dateTime.month().day())
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading)
                }
                .accessibilityLabel("近 30 天每日事件数")
            }
        }
        .padding(12)
        .background(Color.zmCard, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func metric(_ title: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .zmFont(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .zmFont(.subheadline, weight: .semibold, monospacedDigit: true)
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(9)
        .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private struct DayPoint: Identifiable {
        let id: String
        let date: Date
        let count: Int
    }

    private func dayPoints(_ overview: GuanfuOverview?) -> [DayPoint]? {
        guard let overview else { return nil }
        return overview.days.compactMap { row in
            guard let date = IntegrationDate.parse(row.key) else { return nil }
            return DayPoint(id: row.key, date: date, count: row.count)
        }
        .sorted { $0.date < $1.date }
    }

    private func distributionSection(_ overview: GuanfuOverview) -> some View {
        let maxCount = max(overview.sources.map(\.count).max() ?? 1, 1)
        return Section {
            ForEach(overview.sources.prefix(8)) { row in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(GuanfuSourceName.display(row.key))
                            .zmFont(.subheadline)
                        Spacer()
                        Text("\(row.count) 条")
                            .zmFont(.caption, monospacedDigit: true)
                            .foregroundStyle(.secondary)
                    }
                    ProgressView(value: Double(row.count), total: Double(maxCount))
                        .tint(sourceTint(row.key))
                }
                .padding(.vertical, 1)
            }
        } header: {
            Text("来源分布")
        } footer: {
            Text("统计口径由观复服务端聚合，按事件条数降序展示前 8 个来源。")
        }
    }

    // MARK: - 动作状态

    @ViewBuilder
    private var actionStatusSection: some View {
        if isSyncingAll || !syncingSources.isEmpty {
            Section {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(syncingSources.isEmpty ? "正在触发全部数据源同步…" : "正在触发同步…")
                        .zmFont(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        } else if let actionError {
            Section {
                Text(actionError)
                    .zmFont(.caption)
                    .foregroundStyle(.red)
            }
        } else if let actionNote {
            Section {
                Text(actionNote)
                    .zmFont(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - 时间轴

    private var timelineControls: some View {
        let sources = availableSources
        return Section {
            VStack(spacing: 8) {
                IntegrationSearchField(text: $query, placeholder: "搜索标题、摘要或地点")
                if sources.count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            sourceChip(title: "全部", selected: sourceFilter == nil) {
                                sourceFilter = nil
                            }
                            ForEach(sources, id: \.self) { source in
                                sourceChip(
                                    title: GuanfuSourceName.display(source),
                                    selected: sourceFilter == source
                                ) {
                                    sourceFilter = sourceFilter == source ? nil : source
                                }
                            }
                        }
                    }
                }
            }
            .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
        }
    }

    private func sourceChip(title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .zmFont(.caption, weight: selected ? .semibold : .regular)
                .foregroundStyle(selected ? Color.accentColor : .secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    selected ? Color.accentColor.opacity(0.14) : Color.secondary.opacity(0.1),
                    in: Capsule()
                )
        }
        .buttonStyle(.plain)
    }

    private var availableSources: [String] {
        let events = store.snapshot?.events ?? []
        var seen = Set<String>()
        var result: [String] = []
        for event in events where seen.insert(event.source).inserted {
            result.append(event.source)
        }
        return result.sorted { GuanfuSourceName.display($0) < GuanfuSourceName.display($1) }
    }

    @ViewBuilder
    private var timelineSections: some View {
        let events = store.snapshot?.events ?? []
        let filtered = filteredEvents(events)
        if store.snapshot == nil, store.isLoading {
            Section {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在加载时间轴…")
                        .zmFont(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        } else if events.isEmpty {
            Section {
                EmptyStateView(
                    symbol: "calendar.day.timeline.left",
                    title: "近 30 天没有事件",
                    message: "数据源同步后，事件会按日期显示在这里。也可以在下面手动触发同步。"
                )
                .listRowBackground(Color.clear)
            }
        } else if filtered.isEmpty {
            Section {
                Text("没有匹配的事件")
                    .zmFont(.caption)
                    .foregroundStyle(.secondary)
            }
        } else {
            ForEach(grouped(filtered), id: \.day) { group in
                Section {
                    ForEach(group.events) { event in
                        Button {
                            selectedEvent = event
                        } label: {
                            eventRow(event)
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    HStack {
                        Text(IntegrationDate.dayHeader(group.day))
                        Spacer()
                        Text("\(group.events.count) 条")
                            .zmFont(.caption2, monospacedDigit: true)
                            .foregroundStyle(.tertiary)
                    }
                }
            }
            Section {
                Text("时间轴展示最近 30 天最多 200 条事件；更早的记录与导入导出仍在网页版。")
                    .zmFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func eventRow(_ event: GuanfuEvent) -> some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(event.localTime.flatMap { $0.isEmpty ? nil : $0 } ?? "全天")
                    .zmFont(.caption, monospacedDigit: true)
                    .foregroundStyle(.secondary)
                if event.hasAmount, let cents = event.amountCents {
                    Text(GuanfuMoney.format(cents: cents, currency: event.currency))
                        .zmFont(.caption, weight: .semibold, monospacedDigit: true)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
            }
            .frame(width: 68, alignment: .leading)

            VStack(alignment: .leading, spacing: 3) {
                Text(event.title)
                    .zmFont(.subheadline, weight: .medium)
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if let summary = event.summary, !summary.isEmpty {
                    Text(summary)
                        .zmFont(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                HStack(spacing: 6) {
                    CapsuleTag(text: event.sourceTitle, tint: sourceTint(event.source))
                    if let location = event.locationName, !location.isEmpty {
                        Label(location, systemImage: "mappin.and.ellipse")
                            .zmFont(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if !event.eventType.isEmpty {
                        Text(event.eventType)
                            .zmFont(.caption2)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
            }
        }
        .padding(.vertical, 1)
    }

    private func grouped(_ events: [GuanfuEvent]) -> [(day: String, events: [GuanfuEvent])] {
        var order: [String] = []
        var bucket: [String: [GuanfuEvent]] = [:]
        for event in events.sorted(by: { $0.occurredAt > $1.occurredAt }) {
            if bucket[event.localDate] == nil {
                order.append(event.localDate)
                bucket[event.localDate] = []
            }
            bucket[event.localDate]?.append(event)
        }
        return order.map { ($0, bucket[$0] ?? []) }
    }

    private func filteredEvents(_ events: [GuanfuEvent]) -> [GuanfuEvent] {
        let keyword = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return events.filter { event in
            if let sourceFilter, event.source != sourceFilter { return false }
            guard !keyword.isEmpty else { return true }
            return event.title.localizedCaseInsensitiveContains(keyword)
                || (event.summary ?? "").localizedCaseInsensitiveContains(keyword)
                || (event.locationName ?? "").localizedCaseInsensitiveContains(keyword)
                || event.sourceTitle.localizedCaseInsensitiveContains(keyword)
        }
    }

    // MARK: - 数据源

    @ViewBuilder
    private var syncHistorySection: some View {
        let runs = store.snapshot?.syncHistory ?? []
        Section {
            if runs.isEmpty {
                Text(store.snapshot == nil ? "正在加载同步历史…" : "还没有同步记录")
                    .zmFont(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(runs.prefix(8)) { run in
                    syncRunRow(run)
                }
            }
        } header: {
            Text("同步历史 · 最近 8 次")
        } footer: {
            Text("每次实际执行的同步（含手动与定时）都会留痕；服务器保留最近 500 条。")
        }
    }

    private func syncRunRow(_ run: GuanfuSyncRun) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            CapsuleTag(
                text: run.statusTitle,
                tint: run.status == "ok" ? .green : .red
            )
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(run.source)
                        .zmFont(.subheadline, weight: .medium)
                        .lineLimit(1)
                    CapsuleTag(text: run.triggerTitle, tint: .secondary)
                    Spacer(minLength: 0)
                    if let date = run.startDate {
                        Text(RelativeTime.short(date))
                            .zmFont(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
                HStack(spacing: 6) {
                    Text(run.status == "ok" ? "变更 \(run.count) 条" : "同步失败")
                        .zmFont(.caption2, monospacedDigit: true)
                        .foregroundStyle(.secondary)
                    if run.durationSec > 0 {
                        Text("耗时 \(run.durationSec) 秒")
                            .zmFont(.caption2, monospacedDigit: true)
                            .foregroundStyle(.tertiary)
                    }
                    Spacer(minLength: 0)
                }
                if !run.error.isEmpty {
                    Text(run.error)
                        .zmFont(.caption2)
                        .foregroundStyle(.red)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.vertical, 1)
    }

    private var sourcesSection: some View {
        let sources = store.snapshot?.sources ?? []
        return Section {
            Button {
                Task { await syncAll() }
            } label: {
                HStack(spacing: 8) {
                    if isSyncingAll { ProgressView().controlSize(.small) }
                    Label("同步全部数据源", systemImage: "arrow.triangle.2.circlepath")
                }
            }
            .disabled(isSyncBusy)

            if sources.isEmpty {
                Text("还没有配置数据源。")
                    .zmFont(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(sources) { source in
                    sourceRow(source)
                }
            }
        } header: {
            Text("数据源")
        } footer: {
            Text("同步由观复后台引擎执行，触发后稍等片刻下拉刷新即可看到新事件；端点与凭据配置仍在网页版。")
        }
    }

    private func sourceRow(_ source: GuanfuSource) -> some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(source.displayName)
                        .zmFont(.subheadline, weight: .medium)
                    CapsuleTag(text: source.stateTitle, tint: sourceStateTint(source))
                    if !source.lastError.isEmpty {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .zmFont(.caption2)
                            .foregroundStyle(.orange)
                    }
                }
                Text(sourceSubtitle(source))
                    .zmFont(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                if !source.lastError.isEmpty {
                    Text(source.lastError)
                        .zmFont(.caption2)
                        .foregroundStyle(.red)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 6)
            if source.configured && source.enabled {
                Button {
                    Task { await sync(source: source.name) }
                } label: {
                    if syncingSources.contains(source.name) {
                        ProgressView().controlSize(.small)
                    } else {
                        Text("同步")
                            .zmFont(.caption, weight: .medium)
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(isSyncBusy)
            }
        }
        .padding(.vertical, 1)
    }

    private func sourceSubtitle(_ source: GuanfuSource) -> String {
        var parts: [String] = [source.intervalText]
        if let last = source.lastSyncDate {
            parts.append("上次 \(RelativeTime.short(last))")
            parts.append("\(source.lastCount) 条")
        } else {
            parts.append("尚未同步")
        }
        if source.baseURL.isEmpty { parts.append("未填端点") }
        return parts.joined(separator: " · ")
    }

    private func sourceStateTint(_ source: GuanfuSource) -> Color {
        if source.syncing { return .blue }
        if !source.configured { return .orange }
        if !source.enabled { return .secondary }
        if !source.lastError.isEmpty { return .red }
        return .green
    }

    private func sourceTint(_ source: String) -> Color {
        switch source {
        case "huozhi": .orange
        case "mujian": .purple
        case "qingye": .green
        case "qiansi": .pink
        case "shenshi": .blue
        case "diarum": .teal
        case "zhichang": .red
        case "liuxia", "bili-history", "bilibili": .indigo
        case "dawarich": .mint
        case "immich": .cyan
        default: .accentColor
        }
    }

    private var isSyncBusy: Bool { isSyncingAll || !syncingSources.isEmpty }

    private func syncAll() async {
        guard !isSyncBusy else { return }
        isSyncingAll = true
        actionError = nil
        actionNote = nil
        defer { isSyncingAll = false }
        do {
            try await GuanfuClient(baseURL: baseURL).sync(source: "all")
            actionNote = "已触发全部数据源同步"
            await store.refresh()
        } catch {
            actionError = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }

    private func sync(source: String) async {
        guard !isSyncBusy, !syncingSources.contains(source) else { return }
        syncingSources.insert(source)
        actionError = nil
        actionNote = nil
        defer { syncingSources.remove(source) }
        do {
            try await GuanfuClient(baseURL: baseURL).sync(source: source)
            actionNote = "已触发「\(GuanfuSourceName.display(source))」同步"
            await store.refresh()
        } catch {
            actionError = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }
}

// MARK: - 事件详情

private struct GuanfuEventDetailSheet: View {

    @Environment(\.dismiss) private var dismiss

    let event: GuanfuEvent
    let service: ServiceDefinition

    @State private var browserTarget: BrowserTarget?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(event.title)
                            .zmFont(.title3, weight: .semibold)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 6) {
                            CapsuleTag(text: event.sourceTitle, tint: .accentColor)
                            Text(event.dayText)
                                .zmFont(.caption)
                                .foregroundStyle(.secondary)
                            if let time = event.localTime, !time.isEmpty {
                                Text(time)
                                    .zmFont(.caption, monospacedDigit: true)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        if event.hasAmount, let cents = event.amountCents {
                            Text(GuanfuMoney.format(cents: cents, currency: event.currency))
                                .zmFont(.title2, weight: .semibold, monospacedDigit: true)
                        }
                    }
                    .padding(.vertical, 2)
                }

                if let summary = event.summary, !summary.isEmpty {
                    Section {
                        Text(summary)
                            .zmFont(.subheadline)
                            .fixedSize(horizontal: false, vertical: true)
                    } header: {
                        Text("摘要")
                    }
                }

                Section {
                    infoRow("日期", event.localDate)
                    if let time = event.localTime, !time.isEmpty {
                        infoRow("时间", time)
                    }
                    infoRow("来源", event.sourceTitle)
                    if !event.eventType.isEmpty {
                        infoRow("类型", event.eventType)
                    }
                    if let location = event.locationName, !location.isEmpty {
                        infoRow("地点", location)
                    }
                    if let lat = event.latitude, let lng = event.longitude, lat != 0 || lng != 0 {
                        infoRow("坐标", String(format: "%.5f, %.5f", lat, lng))
                    }
                } header: {
                    Text("详情")
                }

                if let raw = event.sourceURL, let url = URL(string: raw) {
                    Section {
                        Button {
                            browserTarget = BrowserTarget(url: url)
                        } label: {
                            Label("打开来源页面", systemImage: "arrow.up.right.square")
                        }
                    }
                }
            }
            .navigationTitle("事件详情")
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .inAppBrowser($browserTarget)
        }
    }

    private func infoRow(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .zmFont(.subheadline)
                .foregroundStyle(.secondary)
            Spacer(minLength: 12)
            Text(value)
                .zmFont(.subheadline, monospacedDigit: true)
                .multilineTextAlignment(.trailing)
        }
    }
}

extension GuanfuEvent {
    fileprivate var dayText: String { IntegrationDate.dayHeader(localDate) }
}
