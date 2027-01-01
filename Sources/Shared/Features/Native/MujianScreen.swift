import Charts
import PhotosUI
import SwiftUI
import ZhongmiaoCore

struct MujianScreen: View {

    @Environment(AppModel.self) private var model
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    let service: ServiceDefinition
    let baseURL: URL
    let definition: IntegrationDefinition

    @State private var store: IntegrationSnapshotModel<MujianSnapshot>
    @State private var mode: Mode = .upcoming
    @State private var showCredential = false

    // 全部 / 搜索
    @State private var query = ""
    @State private var records: [MujianRecord] = []
    @State private var total = 0
    @State private var isSearching = false
    @State private var listError: String?

    // 详情与录入
    @State private var selected: MujianRecord?
    /// `selected` 是离线摘要而不是线上完整记录。
    @State private var selectedIsSummary = false
    @State private var showComposer = false
    @State private var draft = MujianRecordDraft()
    @State private var categories: [MujianCategory] = []
    @State private var actionError: String?
    @State private var submit = FormSubmitState()

    // 批量选择
    @State private var isSelecting = false
    @State private var selectedRecordIDs: Set<String> = []
    @State private var isBatchBusy = false
    @State private var showBatchDeleteConfirm = false

    enum Mode: String, CaseIterable, Identifiable {
        case upcoming = "近期"
        case all = "全部"
        case stats = "统计"

        var id: String { rawValue }
    }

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
            serviceID: "mujian",
            baseURL: baseURL,
            center: center,
            loader: {
                let token = center.credential(for: "mujian")?.bearer ?? ""
                let client = MujianClient(baseURL: baseURL, token: token)
                async let dashboard = client.dashboard()
                async let upcoming = ShowClient(days: 14).fetchUpcoming(baseURL: baseURL, token: token)
                return MujianSnapshot(
                    dashboard: try? await dashboard,
                    upcoming: try await upcoming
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
                        .sheet(item: $selected, onDismiss: { selectedIsSummary = false }) { record in
                            detailSheet(record)
                        }
                }
            },
            detail: {
                if let record = selected {
                    detailSheet(record, showsDismiss: false)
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
            if mode != .stats {
                Section {
                    metrics
                        .listRowInsets(EdgeInsets(top: 8, leading: 14, bottom: 8, trailing: 14))
                }
            }

            if let state = bannerState {
                Section {
                    IntegrationStatusBanner(
                        state: state,
                        error: store.error ?? store.center.lastErrors["mujian"],
                        onConfigure: { showCredential = true },
                        onRetry: { Task { await store.refresh() } }
                    )
                    .listRowInsets(EdgeInsets())
                }
            }

            Section {
                Picker("视图", selection: $mode) {
                    ForEach(Mode.allCases) { item in
                        Text(item.rawValue).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .listRowInsets(EdgeInsets(top: 4, leading: 14, bottom: 4, trailing: 14))
            }

            if !store.center.drafts(for: "mujian").isEmpty {
                Section {
                    IntegrationOfflineDraftBanner(drafts: store.center.drafts(for: "mujian")) {
                        Task {
                            await store.center.flushOfflineDrafts()
                            await store.refresh()
                            if mode == .all { await loadRecords(reset: true) }
                            await refreshRecordMirrorIfNeeded(force: true)
                        }
                    }
                } footer: {
                    Text("离线期间的观看状态与评分先存在本机，联网后自动写回幕间。")
                }
            }

            switch mode {
            case .upcoming: upcomingSection
            case .all: allSection
            case .stats: statsSection
            }

            if let actionError {
                Section {
                    Text(actionError)
                        .zmFont(.caption)
                        .foregroundStyle(.red)
                }
            }

            Section {
                NavigationLink {
                    MujianCalendarView(
                        baseURL: baseURL,
                        token: store.center.credential(for: "mujian")?.bearer ?? ""
                    )
                } label: {
                    Label("日历视图", systemImage: "calendar")
                }

                NavigationLink {
                    MujianYearlyView(
                        baseURL: baseURL,
                        token: store.center.credential(for: "mujian")?.bearer ?? ""
                    )
                } label: {
                    Label("年度分析", systemImage: "chart.bar.xaxis")
                }

                NavigationLink {
                    MujianMasterDataView(
                        baseURL: baseURL,
                        token: store.center.credential(for: "mujian")?.bearer ?? ""
                    )
                } label: {
                    Label("剧种、演员与场馆", systemImage: "person.2")
                }

                NavigationLink {
                    MujianPlacesView(
                        service: service,
                        baseURL: baseURL,
                        token: store.center.credential(for: "mujian")?.bearer ?? ""
                    )
                } label: {
                    Label("演出点位与场馆", systemImage: "mappin.and.ellipse")
                }

                NavigationLink {
                    MujianDataToolsView(
                        baseURL: baseURL,
                        token: store.center.credential(for: "mujian")?.bearer ?? ""
                    )
                } label: {
                    Label("主数据合并与照片重排", systemImage: "arrow.triangle.merge")
                }

                NavigationLink {
                    ServiceScreen(service: service, initialURL: baseURL)
                } label: {
                    Label("在网页版管理（备份、导入导出）", systemImage: "safari")
                }
            } footer: {
                Text(Self.listFooter)
            }
        }
        .navigationTitle(service.name)
        .integrationOfflineBanner(
            model.network.isOnline,
            text: "当前离线 · 正在显示缓存的演出，联网后自动刷新"
        )
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    isSelecting.toggle()
                    if !isSelecting { selectedRecordIDs.removeAll() }
                } label: {
                    Image(systemName: isSelecting ? "checkmark.circle.fill" : "checkmark.circle")
                }
                .disabled(mode != .all)
                .accessibilityLabel(isSelecting ? "退出批量选择" : "批量选择")
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    Task { await prepareComposer() }
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("录入演出")
            }
            ToolbarItem(placement: .primaryAction) {
                IntegrationScreenMenu(service: service, definition: definition) {
                    Task { await store.refresh() }
                }
            }
        }
        .refreshable {
            await store.refresh()
            if model.network.isOnline {
                await refreshRecordMirrorIfNeeded(force: true)
            }
            if mode == .all { await loadRecords(reset: true) }
        }
        .safeAreaInset(edge: .bottom) {
            if isSelecting && mode == .all {
                IntegrationSelectionBar(
                    count: selectedRecordIDs.count,
                    onSelectAll: {
                        selectedRecordIDs = Set(records.map(\.id))
                    },
                    onDone: {
                        selectedRecordIDs.removeAll()
                        isSelecting = false
                    }
                ) {
                    Button("删除", role: .destructive) {
                        showBatchDeleteConfirm = true
                    }
                    .zmFont(.caption)
                    .disabled(selectedRecordIDs.isEmpty || isBatchBusy)
                }
            }
        }
        .confirmationDialog(
            "删除选中的 \(selectedRecordIDs.count) 场记录？",
            isPresented: $showBatchDeleteConfirm,
            titleVisibility: .visible
        ) {
            Button("删除", role: .destructive) {
                Task { await batchDelete() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("演出记录删除后不可恢复，票根与现场照会一并移除。")
        }
        .task {
            await store.loadCache()
            await loadCachedRecords()
            // 离线时缓存就是唯一数据源，不发起注定失败的请求，
            // 也就不会把「网络不可达」渲染成一条「刷新失败」的告警。
            if model.network.isOnline {
                await store.refreshIfNeeded()
                await refreshRecordMirrorIfNeeded()
            }
        }
        .task(id: mode) {
            guard mode == .all else { return }
            if model.network.isOnline {
                await loadRecords(reset: true)
                await refreshRecordMirrorIfNeeded()
            } else {
                await applyOfflineRecords(reset: true)
            }
        }
        .refreshWhenIntegrationReady(center: store.center, serviceID: "mujian") {
            Task {
                guard model.network.isOnline else { return }
                await store.refresh()
                if mode == .all { await loadRecords(reset: true) }
            }
        }
        .onChange(of: model.network.isOnline) { _, online in
            guard online else { return }
            Task {
                await store.refresh()
                await refreshRecordMirrorIfNeeded(force: true)
                if mode == .all { await loadRecords(reset: true) }
            }
        }
        .sheet(isPresented: $showCredential) {
            CredentialSheet(definition: definition, service: service)
        }
        .sheet(isPresented: $showComposer) {
            composer
        }
    }

    // MARK: - 各区

    private static var listFooter: String {
        #if os(iOS)
        "录入、搜索、标记已观看已可在原生完成；演出提醒走本地通知，需要穿透静音与专注模式的场次，在演出详情里打开「开演闹钟」。"
        #else
        "录入、搜索、标记已观看已可在原生完成；演出提醒走本地通知。"
        #endif
    }

    @ViewBuilder
    private var upcomingSection: some View {
        if let upcoming = store.snapshot?.upcoming, !upcoming.isEmpty {
            Section {
                ForEach(upcoming) { show in
                    Button {
                        Task { await open(showID: show.id) }
                    } label: {
                        upcomingRow(show)
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                Text("未来 14 天")
            }
        } else {
            Section {
                EmptyStateView(
                    symbol: "theatermasks",
                    title: "近期没有演出",
                    message: "幕间里未来 14 天没有待看记录。"
                )
                .listRowBackground(Color.clear)
            }
        }
    }

    @ViewBuilder
    private var allSection: some View {
        Section {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("搜剧目、演员、场馆、备注", text: $query)
                    .zmPlainTextInput()
                    .submitLabel(.search)
                    .onSubmit { Task { await loadRecords(reset: true) } }
                if !query.isEmpty {
                    Button {
                        query = ""
                        Task { await loadRecords(reset: true) }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
        }

        if let listError {
            Section {
                LoadFailureView(title: "加载失败", detail: listError) {
                    Task { await loadRecords(reset: true) }
                }
            }
        } else if records.isEmpty {
            Section {
                if isSearching {
                    HStack {
                        ProgressView()
                        Text("正在查询…")
                            .zmFont(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    EmptyStateView(
                        symbol: "text.magnifyingglass",
                        title: query.isEmpty ? "还没有演出记录" : "没有匹配的演出",
                        message: query.isEmpty ? "点右上角 + 录入第一场。" : "换个关键词，或清空搜索看全部。"
                    )
                    .listRowBackground(Color.clear)
                }
            }
        } else {
            Section {
                ForEach(records) { record in
                    Button {
                        if isSelecting {
                            toggleRecord(record)
                        } else {
                            selectedIsSummary = false
                            selected = record
                        }
                    } label: {
                        HStack(spacing: 10) {
                            if isSelecting {
                                IntegrationSelectionMark(isSelected: selectedRecordIDs.contains(record.id))
                            }
                            recordRow(record)
                        }
                    }
                    .buttonStyle(.plain)
                }
                if records.count < total {
                    Button {
                        Task { await loadRecords(reset: false) }
                    } label: {
                        HStack {
                            if isSearching { ProgressView().controlSize(.small) }
                            Text(isSearching ? "加载中…" : "加载更多（\(records.count)/\(total)）")
                                .zmFont(.caption)
                        }
                    }
                    .disabled(isSearching)
                }
            } header: {
                Text(query.isEmpty ? "全部记录 · \(total)" : "搜索结果 · \(records.count)")
            }
        }
    }

    @ViewBuilder
    private var statsSection: some View {
        if let dashboard = store.snapshot?.dashboard {
            Section {
                HStack(spacing: 10) {
                    metric("总场次", value: dashboard.totalRecords.map(String.init) ?? "—", tint: .accentColor)
                    metric("城市", value: dashboard.totalCities.map(String.init) ?? "—", tint: .blue)
                    metric("平均分", value: dashboard.avgRating.map { String(format: "%.1f", $0) } ?? "—", tint: .orange)
                }
                .listRowInsets(EdgeInsets(top: 8, leading: 14, bottom: 8, trailing: 14))
            }

            if let categories = dashboard.byCategory, !categories.isEmpty {
                Section {
                    ForEach(categories.prefix(8)) { item in
                        statBar(name: item.name, count: item.count, peak: categories.map(\.count).max() ?? 1, tint: .accentColor)
                    }
                } header: {
                    Text("剧种分布")
                }
            }

            if let cities = dashboard.byCity, !cities.isEmpty {
                Section {
                    ForEach(cities.prefix(6)) { item in
                        statBar(name: item.name, count: item.count, peak: cities.map(\.count).max() ?? 1, tint: .blue)
                    }
                } header: {
                    Text("城市分布")
                }
            }

            if let top = dashboard.topRated, !top.isEmpty {
                Section {
                    ForEach(top.prefix(5)) { record in
                        Button {
                            selectedIsSummary = false
                            selected = record
                        } label: {
                            recordRow(record)
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    Text("高分演出")
                }
            }
        } else {
            Section {
                EmptyStateView(
                    symbol: "chart.bar",
                    title: "还没有统计数据",
                    message: "下拉刷新，或先在网页版补几场记录。"
                )
                .listRowBackground(Color.clear)
            }
        }
    }

    // MARK: - 行

    private func upcomingRow(_ show: Show) -> some View {
        HStack(spacing: 10) {
            MujianPoster(url: show.coverURL)
            VStack(alignment: .leading, spacing: 2) {
                Text(show.startsAt.formatted(.dateTime.month().day().weekday(.abbreviated)))
                    .zmFont(.caption2)
                    .foregroundStyle(.secondary)
                Text("《\(show.name)》")
                    .zmFont(.subheadline, weight: .medium)
                    .lineLimit(1)
                Text([show.venue, show.seat].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                    .zmFont(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            Text(show.startsAt.formatted(.dateTime.hour().minute()))
                .zmFont(.caption, monospacedDigit: true)
                .foregroundStyle(.secondary)
            Image(systemName: "chevron.right")
                .zmFont(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }

    private func recordRow(_ record: MujianRecord) -> some View {
        HStack(alignment: .top, spacing: 10) {
            MujianPoster(url: record.coverURL(baseURL: baseURL))
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(record.name)
                        .zmFont(.subheadline, weight: .medium)
                        .lineLimit(1)
                    if record.watched == true {
                        Image(systemName: "checkmark.seal.fill")
                            .zmFont(.caption2)
                            .foregroundStyle(.green)
                    }
                }
                Text(recordSubtitle(record))
                    .zmFont(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            VStack(alignment: .trailing, spacing: 2) {
                if let date = record.startsAt {
                    Text(date.formatted(.dateTime.year().month().day()))
                        .zmFont(.caption2, monospacedDigit: true)
                        .foregroundStyle(.secondary)
                } else if let text = record.dateText, !text.isEmpty {
                    Text(text)
                        .zmFont(.caption2)
                        .foregroundStyle(.secondary)
                }
                if let rating = record.rating, rating > 0 {
                    Text(String(repeating: "★", count: min(rating, 5)))
                        .zmFont(.caption2)
                        .foregroundStyle(.orange)
                }
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }

    private func recordSubtitle(_ record: MujianRecord) -> String {
        var parts: [String] = []
        if !record.categoryLabel.isEmpty { parts.append(record.categoryLabel) }
        if !record.venueLabel.isEmpty { parts.append(record.venueLabel) }
        if let seat = record.seat, !seat.isEmpty { parts.append(seat) }
        return parts.joined(separator: " · ")
    }

    private func statBar(name: String, count: Int, peak: Int, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(name).zmFont(.caption)
                Spacer()
                Text("\(count)").zmFont(.caption, monospacedDigit: true).foregroundStyle(.secondary)
            }
            GeometryReader { proxy in
                let ratio = peak > 0 ? CGFloat(count) / CGFloat(peak) : 0
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(tint.opacity(0.75))
                    .frame(width: Swift.max(4, proxy.size.width * ratio), height: 6)
            }
            .frame(height: 6)
        }
        .padding(.vertical, 1)
    }

    // MARK: - 详情与录入

    private func shareText(for record: MujianRecord) -> String {
        var lines: [String] = [record.name]
        if let date = record.dateText, !date.isEmpty { lines.append(date) }
        if !record.venueLabel.isEmpty { lines.append(record.venueLabel) }
        if let rating = record.rating, rating > 0 { lines.append("评分 \(rating)") }
        if let remark = record.remark, !remark.isEmpty { lines.append(remark) }
        return lines.joined(separator: "\n")
    }

    private func detailSheet(_ record: MujianRecord, showsDismiss: Bool = true) -> some View {
        NavigationStack {
            List {
                if selectedIsSummary || !model.network.isOnline {
                    Section {
                        Label(selectedIsSummary ? "离线摘要" : "离线浏览", systemImage: "wifi.slash")
                            .zmFont(.footnote, weight: .semibold)
                        Text(selectedIsSummary
                             ? "这是缓存中的场次信息；评分、演员、备注与照片需要联网后加载。"
                             : "正在显示本地缓存。照片需要联网查看；标记观看与评分会先存在本机，联网后自动同步。")
                            .zmFont(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Section {
                    HStack(alignment: .top, spacing: 12) {
                        MujianPoster(url: record.coverURL(baseURL: baseURL), width: 84, height: 118)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(record.name)
                                .zmFont(.headline)
                            if !selectedIsSummary {
                                Text(record.categoryLabel)
                                    .zmFont(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            if !record.venueLabel.isEmpty {
                                Text(record.venueLabel)
                                    .zmFont(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                if !selectedIsSummary {
                    Section("照片") {
                        if model.network.isOnline {
                            MujianPhotoStrip(
                                recordID: record.id,
                                baseURL: baseURL,
                                token: store.center.credential(for: "mujian")?.bearer ?? ""
                            )
                        } else {
                            Label("照片需要联网查看。", systemImage: "wifi.slash")
                                .zmFont(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Section {
                    LabeledContent("剧目", value: record.name)
                    if let date = record.startsAt {
                        LabeledContent("时间", value: date.formatted(.dateTime.year().month().day().hour().minute()))
                    } else if let text = record.dateText, !text.isEmpty {
                        LabeledContent("时间", value: text)
                    }
                    if !record.venueLabel.isEmpty {
                        LabeledContent("场馆", value: record.venueLabel)
                    }
                    if let seat = record.seat, !seat.isEmpty {
                        LabeledContent("座位", value: seat)
                    }
                    if let duration = record.duration, duration > 0 {
                        LabeledContent("时长", value: "\(duration) 分钟")
                    }
                    if let price = record.price, price > 0 {
                        LabeledContent("票价", value: "¥\(String(format: "%.0f", price))")
                    }
                }

                if let artists = record.artistNames, !artists.isEmpty {
                    Section("演员") {
                        Text(artists.joined(separator: "、"))
                            .zmFont(.callout)
                    }
                }

                if let remark = record.remark, !remark.isEmpty {
                    Section("备注") {
                        Text(remark)
                            .zmFont(.callout)
                    }
                }

                #if os(iOS)
                // 闹钟只在 iOS 有（AlarmKit 不在 macOS SDK 里），且必须知道开演时刻。
                if let startsAt = record.startsAt {
                    ShowAlarmSection(
                        showID: record.id,
                        name: record.name,
                        venue: record.venueLabel.isEmpty ? nil : record.venueLabel,
                        seat: record.seat,
                        startsAt: startsAt
                    )
                }
                #endif

                MujianQuickEditActions(
                    record: record,
                    isSummary: selectedIsSummary,
                    isOffline: !model.network.isOnline,
                    onToggleWatched: { record, value in
                        await toggleWatched(record, to: value)
                    },
                    onRate: { record, value in
                        await setRating(record, value)
                    }
                )

                Section {
                    NavigationLink {
                        MujianEditView(
                            record: record,
                            baseURL: baseURL,
                            token: store.center.credential(for: "mujian")?.bearer ?? ""
                        ) { updated in
                            selectedIsSummary = false
                            selected = updated
                            if let index = records.firstIndex(where: { $0.id == updated.id }) {
                                records[index] = updated
                            }
                            Task {
                                await MujianRecordCache.shared.upsert(updated)
                                await store.refresh()
                            }
                        }
                    } label: {
                        Label("编辑这场演出", systemImage: "square.and.pencil")
                    }
                    .disabled(selectedIsSummary || !model.network.isOnline)

                    NavigationLink {
                        ServiceScreen(service: service, initialURL: baseURL)
                    } label: {
                        Label("在网页版编辑这场演出", systemImage: "safari")
                    }
                } footer: {
                    if selectedIsSummary {
                        Text("离线摘要没有完整字段，联网后可以编辑。")
                    } else if !model.network.isOnline {
                        Text("离线时可以标记观看与评分；完整编辑需要联网。")
                    }
                }
            }
            .navigationTitle("演出详情")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                if showsDismiss {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("关闭") { selected = nil }
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    ShareLink(item: shareText(for: record), subject: Text(record.name)) {
                        Label("分享", systemImage: "square.and.arrow.up")
                    }
                }
            }
        }
    }

    private var composer: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("剧目名称", text: $draft.name)
                        .zmPlainTextInput()
                    DatePicker("演出时间", selection: $draft.date)
                    TextField("城市", text: $draft.city)
                        .zmPlainTextInput()
                    TextField("场馆", text: $draft.venue)
                        .zmPlainTextInput()
                    TextField("座位", text: $draft.seat)
                        .zmPlainTextInput()
                }

                if !categories.isEmpty {
                    Section("剧种") {
                        ForEach(categories) { category in
                            Button {
                                toggleDraftCategory(category.name)
                            } label: {
                                HStack {
                                    Text(category.name).foregroundStyle(.primary)
                                    Spacer()
                                    if draft.categoryNames.contains(category.name) {
                                        Image(systemName: "checkmark").foregroundStyle(.tint)
                                    }
                                }
                            }
                        }
                    }
                }

                Section("可选") {
                    Picker("评分", selection: $draft.rating) {
                        Text("未评分").tag(0)
                        ForEach(1...5, id: \.self) { value in
                            Text(String(repeating: "★", count: value)).tag(value)
                        }
                    }
                    TextField("备注", text: $draft.remark, axis: .vertical)
                        .lineLimit(2...4)
                    TextField("时长（分钟）", value: $draft.duration, format: .number)
                        #if os(iOS)
                        .keyboardType(.numberPad)
                        #endif
                }

                if let error = submit.error {
                    Section {
                        Text(error).zmFont(.caption).foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("录入演出")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showComposer = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(submit.isSaving ? "保存中…" : "保存") {
                        Task {
                            if await submit.run({ await saveDraft() }) {
                                showComposer = false
                            }
                        }
                    }
                    .disabled(submit.isSaving || !draft.isValid)
                }
            }
        }
    }

    // MARK: - 数据

    private var bannerState: IntegrationCenter.CredentialState? {
        let state = store.center.state(for: "mujian")
        // 离线时请求失败是预期内的，用顶部离线横幅说明即可；
        // 但凭据本身失效（过期/无效）仍要照常提示。
        if !model.network.isOnline { return state.isUsable ? nil : state }
        if state.isUsable && store.error == nil { return nil }
        return state
    }

    private var metrics: some View {
        let dashboard = store.snapshot?.dashboard
        return HStack(spacing: 10) {
            metric("记录", value: dashboard?.totalRecords.map(String.init) ?? "—", tint: .accentColor)
            metric("城市", value: dashboard?.totalCities.map(String.init) ?? "—", tint: .blue)
            metric("评分", value: dashboard?.avgRating.map { String(format: "%.1f", $0) } ?? "—", tint: .orange)
        }
    }

    private func metric(_ title: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .zmFont(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .zmFont(.title3, weight: .semibold, monospacedDigit: true)
                .foregroundStyle(tint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func client() -> MujianClient {
        MujianClient(baseURL: baseURL, token: store.center.credential(for: "mujian")?.bearer ?? "")
    }

    private func toggleRecord(_ record: MujianRecord) {
        if selectedRecordIDs.contains(record.id) {
            selectedRecordIDs.remove(record.id)
        } else {
            selectedRecordIDs.insert(record.id)
        }
    }

    private func batchDelete() async {
        guard !selectedRecordIDs.isEmpty else { return }
        isBatchBusy = true
        defer { isBatchBusy = false }
        do {
            let ids = selectedRecordIDs
            let deleted = try await client().batchDeleteRecords(ids: Array(ids))
            records.removeAll { ids.contains($0.id) }
            total = max(0, total - deleted)
            selectedRecordIDs.removeAll()
            isSelecting = false
            actionError = nil
            await MujianRecordCache.shared.remove(ids: ids)
            await loadRecords(reset: true)
        } catch {
            actionError = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }

    private func loadRecords(reset: Bool) async {
        guard !isSearching else { return }
        listError = nil

        // 断网时直接读本地镜像：分页接口只会超时，等不到任何结果。
        if !model.network.isOnline {
            await applyOfflineRecords(reset: reset)
            return
        }

        isSearching = true
        defer { isSearching = false }
        let offset = reset ? 0 : records.count
        do {
            let page = try await client().records(query: query, limit: 30, offset: offset)
            if reset {
                records = page.records
            } else {
                let known = Set(records.map(\.id))
                records += page.records.filter { !known.contains($0.id) }
            }
            total = page.total ?? records.count
            store.center.markValid(serviceID: "mujian")
            // 分页拿到的也是完整记录，顺带补进镜像，离线时能看详情。
            await MujianRecordCache.shared.upsert(page.records)
        } catch {
            // 网络比 NetworkMonitor 更早失效时，同样退回镜像，别让列表空着。
            if let apiError = error as? IntegrationAPIError, apiError.isConnectivityFailure {
                let cached = await MujianRecordCache.shared.records()
                if !cached.isEmpty {
                    await applyOfflineRecords(reset: reset, source: cached)
                    actionError = "网络不可用，正在显示离线缓存。"
                    store.center.reportError(error, for: "mujian")
                    return
                }
            }
            // 刷新失败保留已加载的那一页；列表被清空比旧数据加一条错误更糟。
            listError = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
            store.center.reportError(error, for: "mujian")
        }
    }

    /// 读取本地镜像，填满「全部」列表。默认只补充，不覆盖正在显示的线上结果。
    private func loadCachedRecords() async {
        let cached = await MujianRecordCache.shared.records()
        guard !cached.isEmpty, records.isEmpty else { return }
        let filtered = filteredRecords(cached, query: query)
        records = filtered
        total = filtered.count
    }

    /// 用镜像响应一次列表请求（离线，或在线但请求明确是网络失败）。
    private func applyOfflineRecords(reset: Bool, source: [MujianRecord]? = nil) async {
        let all: [MujianRecord]
        if let source {
            all = source
        } else {
            all = await MujianRecordCache.shared.records()
        }
        let filtered = filteredRecords(all, query: query)
        if reset {
            records = filtered
        } else {
            let known = Set(records.map(\.id))
            records += filtered.filter { !known.contains($0.id) }
        }
        total = filtered.count
        if all.isEmpty {
            listError = "当前离线，还没有缓存过演出记录。联网打开一次「全部」即可离线查看。"
        } else {
            listError = nil
        }
    }

    /// 本地搜索的匹配范围与服务端 `q` 基本一致：剧目、演员、场馆、剧种与备注。
    private func filteredRecords(_ source: [MujianRecord], query: String) -> [MujianRecord] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return source }
        return source.filter { record in
            let fields: [String?] = [
                record.name,
                record.artistNames?.joined(separator: " "),
                record.venueLabel,
                record.categoryLabel,
                record.remark
            ]
            return fields.compactMap { $0 }.contains {
                $0.localizedCaseInsensitiveContains(trimmed)
            }
        }
    }

    /// 拉一次全量记录镜像，供离线浏览全部、搜索与查看完整详情。
    /// 失败静默：镜像只是增强，线上列表自己会报错。
    private func refreshRecordMirrorIfNeeded(force: Bool = false) async {
        guard model.network.isOnline else { return }
        // 全量可能上千条，不做高频刷新：一天一次，下拉/重连/补发后再强制同步。
        if !force,
           let snapshot = await MujianRecordCache.shared.load(),
           Date().timeIntervalSince(snapshot.fetchedAt) < 86_400 {
            return
        }
        do {
            let all = try await client().allRecords()
            await MujianRecordCache.shared.save(all)
            if mode == .all, !isSearching, records.isEmpty, !all.isEmpty {
                let filtered = filteredRecords(all, query: query)
                records = filtered
                total = filtered.count
            }
        } catch {
            // 下次进入页面、下拉刷新或重连时再试。
        }
    }

    private func open(showID: String) async {
        actionError = nil
        let mirrored = await MujianRecordCache.shared.record(id: showID)
        let cached = store.snapshot?.upcoming.first { $0.id == showID }

        // 离线时优先用完整镜像，其次才退到「未来演出」摘要。
        if !model.network.isOnline {
            if let mirrored {
                selectedIsSummary = false
                selected = mirrored
            } else if let cached {
                selectedIsSummary = true
                selected = MujianRecord(show: cached)
            } else {
                actionError = "当前离线，也没有这场演出的缓存。"
            }
            return
        }

        do {
            selectedIsSummary = false
            selected = try await client().record(id: showID)
        } catch {
            // 未来场次本身就来自同一份记录：详情取不到时退回本地缓存，
            // 至少能看到已知的信息，而不是「点了没反应」。
            if let mirrored {
                selectedIsSummary = false
                selected = mirrored
            } else if let cached {
                selectedIsSummary = true
                selected = MujianRecord(show: cached)
            } else {
                actionError = (error as? IntegrationAPIError)?.userMessage
                    ?? error.localizedDescription
            }
        }
    }

    private func toggleWatched(_ record: MujianRecord, to value: Bool) async {
        actionError = nil
        // 确认离线时只改本地并入草稿，不发请求：这样不存在「服务端可能已写入」的歧义。
        if !model.network.isOnline {
            await applyLocalUpdate(id: record.id, watched: value, fallbackTitle: record.name)
            return
        }
        do {
            let updated = try await client().setWatched(id: record.id, watched: value)
            if selected?.id == updated.id {
                selectedIsSummary = false
                selected = updated
            }
            if let index = records.firstIndex(where: { $0.id == updated.id }) {
                records[index] = updated
            }
            await MujianRecordCache.shared.upsert(updated)
            await store.refresh()
        } catch {
            actionError = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
            store.center.reportError(error, for: "mujian")
        }
    }

    private func setRating(_ record: MujianRecord, _ rating: Int) async {
        actionError = nil
        if !model.network.isOnline {
            await applyLocalUpdate(id: record.id, rating: rating, fallbackTitle: record.name)
            return
        }
        do {
            let updated = try await client().update(id: record.id, rating: rating, label: "幕间更新评分")
            if selected?.id == updated.id {
                selectedIsSummary = false
                selected = updated
            }
            if let index = records.firstIndex(where: { $0.id == updated.id }) {
                records[index] = updated
            }
            await MujianRecordCache.shared.upsert(updated)
            await store.refresh()
        } catch {
            actionError = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
            store.center.reportError(error, for: "mujian")
        }
    }

    /// 离线写：同时更新列表、详情与镜像，并入队一条补发草稿。
    ///
    /// 同一场演出的多次修改会按记录合并成一条草稿，联网后只做一次读—改—写。
    private func applyLocalUpdate(
        id: String,
        watched: Bool? = nil,
        rating: Int? = nil,
        fallbackTitle: String
    ) async {
        if let index = records.firstIndex(where: { $0.id == id }) {
            if let watched { records[index].watched = watched }
            if let rating { records[index].rating = rating }
        }
        if var current = selected, current.id == id {
            if let watched { current.watched = watched }
            if let rating { current.rating = rating }
            selected = current
        }
        if var mirrored = await MujianRecordCache.shared.record(id: id) {
            if let watched { mirrored.watched = watched }
            if let rating { mirrored.rating = rating }
            await MujianRecordCache.shared.upsert(mirrored)
        }
        store.center.enqueueMujianUpdate(
            recordID: id,
            recordTitle: records.first(where: { $0.id == id })?.name ?? fallbackTitle,
            watched: watched,
            rating: rating
        )
    }

    private func prepareComposer() async {
        actionError = nil
        submit.reset()
        draft = MujianRecordDraft()
        if categories.isEmpty {
            categories = (try? await client().categories()) ?? []
        }
        showComposer = true
    }

    private func toggleDraftCategory(_ name: String) {
        if let index = draft.categoryNames.firstIndex(of: name) {
            draft.categoryNames.remove(at: index)
        } else {
            draft.categoryNames.append(name)
        }
    }

    /// 返回错误文案；nil 表示已成功录入。
    private func saveDraft() async -> String? {
        do {
            let created = try await client().create(draft)
            // 列表未筛选时直接并入新记录；筛选或分页状态下再全量刷新，避免插错位置。
            if mode == .all, query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                records.removeAll { $0.id == created.id }
                records.insert(created, at: 0)
                total += 1
            } else {
                await loadRecords(reset: true)
            }
            await MujianRecordCache.shared.upsert(created)
            await store.refresh()
            selected = created
            return nil
        } catch {
            store.center.reportError(error, for: "mujian")
            return error.localizedDescription
        }
    }
}

// MARK: - 快捷操作

/// 详情里的「已观看」与评分。离线时直接改本地并入草稿，联网后补发。
private struct MujianQuickEditActions: View {

    let record: MujianRecord
    let isSummary: Bool
    let isOffline: Bool
    let onToggleWatched: (MujianRecord, Bool) async -> Void
    let onRate: (MujianRecord, Int) async -> Void

    @State private var isBusy = false

    private var rating: Int { record.rating ?? 0 }

    var body: some View {
        Section {
            Toggle("已观看", isOn: Binding(
                get: { record.watched == true },
                set: { value in
                    guard !isBusy else { return }
                    isBusy = true
                    Task {
                        await onToggleWatched(record, value)
                        isBusy = false
                    }
                }
            ))
            .disabled(isSummary || isBusy)

            HStack(spacing: 8) {
                Text("评分")
                Spacer()
                ForEach(1...5, id: \.self) { value in
                    Button {
                        guard !isBusy else { return }
                        isBusy = true
                        Task {
                            await onRate(record, rating == value ? 0 : value)
                            isBusy = false
                        }
                    } label: {
                        Image(systemName: value <= rating ? "star.fill" : "star")
                            .zmFont(.callout)
                            .foregroundStyle(value <= rating ? Color.orange : Color.secondary)
                    }
                    .buttonStyle(.borderless)
                    .disabled(isSummary || isBusy)
                    .accessibilityLabel(value == rating ? "清除评分" : "\(value) 星")
                }
            }
        } footer: {
            if isSummary {
                Text("联网后恢复完整记录，才能标记观看状态与评分。")
            } else if isOffline {
                Text("当前离线，改动会先存在本机，联网后自动写回幕间。")
            } else {
                Text("标记会直接写回幕间，和 CalDAV 待办的完成态同源。")
            }
        }
    }
}

// MARK: - 封面

/// 幕间列表里的小海报。取不到封面时退化到剧种图标，不占额外高度。
private struct MujianPoster: View {

    let url: URL?
    var width: CGFloat = 40
    var height: CGFloat = 56

    var body: some View {
        Group {
            if let url {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFill()
                    default:
                        placeholder
                    }
                }
            } else {
                placeholder
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(.quaternary, lineWidth: 0.5)
        )
        .accessibilityHidden(true)
    }

    private var placeholder: some View {
        ZStack {
            Rectangle().fill(.quaternary.opacity(0.35))
            Image(systemName: "theatermasks.fill")
                .zmFont(.caption2)
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - 编辑

private struct MujianEditView: View {

    @Environment(\.dismiss) private var dismiss

    let record: MujianRecord
    let baseURL: URL
    let token: String
    let onSaved: (MujianRecord) -> Void

    @State private var draft: MujianRecordDraft
    @State private var priceText: String
    @State private var categories: [MujianCategory] = []
    @State private var isSaving = false
    @State private var error: String?

    init(
        record: MujianRecord,
        baseURL: URL,
        token: String,
        onSaved: @escaping (MujianRecord) -> Void
    ) {
        self.record = record
        self.baseURL = baseURL
        self.token = token
        self.onSaved = onSaved
        _draft = State(initialValue: MujianRecordDraft(record: record))
        _priceText = State(initialValue: record.price.map { String(format: "%.0f", $0) } ?? "")
    }

    var body: some View {
        Form {
            Section {
                TextField("剧目名称", text: $draft.name)
                    .zmPlainTextInput()
                DatePicker("演出时间", selection: $draft.date)
                TextField("城市", text: $draft.city)
                    .zmPlainTextInput()
                TextField("场馆", text: $draft.venue)
                    .zmPlainTextInput()
                TextField("座位", text: $draft.seat)
                    .zmPlainTextInput()
            }

            Section("评分与花费") {
                Picker("评分", selection: $draft.rating) {
                    Text("未评分").tag(0)
                    ForEach(1...5, id: \.self) { value in
                        Text(String(repeating: "★", count: value)).tag(value)
                    }
                }
                TextField("票价", text: $priceText)
                    #if os(iOS)
                    .keyboardType(.decimalPad)
                    #endif
                TextField("时长（分钟）", value: $draft.duration, format: .number)
                    #if os(iOS)
                    .keyboardType(.numberPad)
                    #endif
            }

            if !categories.isEmpty {
                Section("剧种") {
                    ForEach(categories) { category in
                        Button {
                            toggleCategory(category.name)
                        } label: {
                            HStack {
                                Text(category.name).foregroundStyle(.primary)
                                Spacer()
                                if draft.categoryNames.contains(category.name) {
                                    Image(systemName: "checkmark").foregroundStyle(.tint)
                                }
                            }
                        }
                    }
                }
            }

            Section("备注") {
                TextField("备注", text: $draft.remark, axis: .vertical)
                    .lineLimit(2...5)
            }

            if let error {
                Section {
                    Text(error).zmFont(.caption).foregroundStyle(.red)
                }
            }
        }
        .navigationTitle("编辑演出")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(isSaving ? "保存中…" : "保存") {
                    Task { await save() }
                }
                .disabled(isSaving || !draft.isValid)
            }
        }
        .task {
            if categories.isEmpty {
                categories = (try? await client().categories()) ?? []
            }
        }
    }

    private func client() -> MujianClient {
        MujianClient(baseURL: baseURL, token: token)
    }

    private func toggleCategory(_ name: String) {
        if let index = draft.categoryNames.firstIndex(of: name) {
            draft.categoryNames.remove(at: index)
        } else {
            draft.categoryNames.append(name)
        }
    }

    private func save() async {
        guard !isSaving else { return }
        isSaving = true
        error = nil
        defer { isSaving = false }
        let trimmed = priceText.trimmingCharacters(in: .whitespacesAndNewlines)
        draft.price = trimmed.isEmpty ? nil : Double(trimmed.replacingOccurrences(of: ",", with: "."))
        do {
            let updated = try await client().update(id: record.id, draft: draft)
            onSaved(updated)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: - 记录照片

private struct MujianPhotoStrip: View {

    let recordID: String
    let baseURL: URL
    let token: String

    @State private var photos: [MujianPhoto] = []
    @State private var isLoading = false
    @State private var error: String?
    @State private var picked: PhotosPickerItem?
    @State private var isUploading = false
    @State private var pendingDelete: MujianPhoto?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let error {
                Text(error).zmFont(.caption).foregroundStyle(.red)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(photos) { photo in
                        ZStack(alignment: .topTrailing) {
                            photoView(photo)
                                .frame(width: 92, height: 68)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            Button {
                                pendingDelete = photo
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.white, .black.opacity(0.55))
                            }
                            .buttonStyle(.plain)
                            .padding(4)
                            .accessibilityLabel("删除照片")
                        }
                    }

                    let uploading = isUploading
                    PhotosPicker(selection: $picked, matching: .images) {
                        VStack(spacing: 4) {
                            if uploading {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "plus")
                            }
                            Text("添加").font(.caption2)
                        }
                        .frame(width: 92, height: 68)
                        .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .disabled(isUploading)
                    .onChange(of: picked) { _, item in
                        Task { await upload(item) }
                    }
                }
            }

            if isLoading && photos.isEmpty {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text("正在读取照片…").zmFont(.caption2).foregroundStyle(.secondary)
                }
            } else if photos.isEmpty && !isLoading {
                Text("还没有票根或现场照。")
                    .zmFont(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .task { await load() }
        .confirmationDialog(
            "删除这张照片？",
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            ),
            presenting: pendingDelete
        ) { photo in
            Button("删除", role: .destructive) {
                Task { await delete(photo) }
            }
            Button("取消", role: .cancel) {}
        } message: { _ in
            Text("只解除照片与这场演出的关联，存储文件不会删除。")
        }
    }

    private func photoView(_ photo: MujianPhoto) -> some View {
        Group {
            if let url = photoURL(photo) {
                AsyncImage(url: url) { phase in
                    if case .success(let image) = phase {
                        image.resizable().scaledToFill()
                    } else {
                        placeholder
                    }
                }
            } else {
                placeholder
            }
        }
    }

    private var placeholder: some View {
        ZStack {
            Rectangle().fill(.quaternary.opacity(0.35))
            Image(systemName: "photo").foregroundStyle(.secondary)
        }
    }

    private func photoURL(_ photo: MujianPhoto) -> URL? {
        if photo.fileName.hasPrefix("http") || photo.fileName.hasPrefix("/uploads/") {
            return ServiceAssetURL.resolve(photo.fileName, baseURL: baseURL)
        }
        return ServiceAssetURL.resolve("/uploads/" + photo.fileName, baseURL: baseURL)
    }

    private func client() -> MujianClient {
        MujianClient(baseURL: baseURL, token: token)
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            photos = try await client().photos(recordID: recordID)
            error = nil
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }

    private func upload(_ item: PhotosPickerItem?) async {
        guard let item else { return }
        isUploading = true
        defer { isUploading = false }
        do {
            guard let raw = try await item.loadTransferable(type: Data.self),
                  let jpeg = ImageTranscoder.jpegData(from: raw) else {
                error = "这张图片无法转码成 JPEG"
                return
            }
            let uploaded = try await client().uploadImage(jpeg)
            _ = try await client().addPhoto(recordID: recordID, key: uploaded.key)
            picked = nil
            await load()
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }

    private func delete(_ photo: MujianPhoto) async {
        do {
            try await client().deletePhoto(recordID: recordID, photoID: photo.id)
            photos.removeAll { $0.id == photo.id }
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }
}

// MARK: - 剧种与演员

private struct MujianMasterDataView: View {

    let baseURL: URL
    let token: String

    @State private var dramas: [MujianDrama] = []
    @State private var artists: [MujianArtist] = []
    @State private var venues: [MujianVenue] = []
    @State private var isLoading = false
    @State private var error: String?
    @State private var showAddDrama = false
    @State private var showAddArtist = false
    @State private var newDramaName = ""
    @State private var newArtistName = ""
    @State private var pendingDelete: DeleteTarget?
    @State private var venueEditor: VenueEditorTarget?

    private struct VenueEditorTarget: Identifiable {
        let id = UUID()
        var venue: MujianVenue?
    }

    private enum DeleteTarget: Identifiable {
        case drama(MujianDrama)
        case artist(MujianArtist)
        case venue(MujianVenue)

        var id: String {
            switch self {
            case .drama(let drama): "drama:\(drama.id)"
            case .artist(let artist): "artist:\(artist.id)"
            case .venue(let venue): "venue:\(venue.id)"
            }
        }

        var title: String {
            switch self {
            case .drama(let drama): drama.name
            case .artist(let artist): artist.name
            case .venue(let venue): venue.name
            }
        }
    }

    var body: some View {
        List {
            if let error {
                Section {
                    Text(error).zmFont(.caption).foregroundStyle(.red)
                }
            }

            Section {
                ForEach(dramas) { drama in
                    HStack {
                        Text(drama.name).zmFont(.subheadline)
                        if let count = drama.recordCount, count > 0 {
                            Text("\(count) 场")
                                .zmFont(.caption2, monospacedDigit: true)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(role: .destructive) {
                            pendingDelete = .drama(drama)
                        } label: {
                            Image(systemName: "trash").foregroundStyle(.red)
                        }
                        .buttonStyle(.borderless)
                    }
                }
            } header: {
                Text("剧种")
            }

            Section {
                ForEach(artists) { artist in
                    HStack {
                        Text(artist.name).zmFont(.subheadline)
                        if let count = artist.recordCount, count > 0 {
                            Text("\(count) 场")
                                .zmFont(.caption2, monospacedDigit: true)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(role: .destructive) {
                            pendingDelete = .artist(artist)
                        } label: {
                            Image(systemName: "trash").foregroundStyle(.red)
                        }
                        .buttonStyle(.borderless)
                    }
                }
            } header: {
                Text("演员")
            }

            Section {
                ForEach(venues) { venue in
                    Button {
                        venueEditor = VenueEditorTarget(venue: venue)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(venue.name).zmFont(.subheadline)
                                if let city = venue.city, !city.isEmpty {
                                    Text(city)
                                        .zmFont(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            if let count = venue.recordCount, count > 0 {
                                Text("\(count) 场")
                                    .zmFont(.caption2, monospacedDigit: true)
                                    .foregroundStyle(.secondary)
                            }
                            Image(systemName: "chevron.right")
                                .zmFont(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .swipeActions {
                        Button(role: .destructive) {
                            pendingDelete = .venue(venue)
                        } label: {
                            Label("删除", systemImage: "trash")
                        }
                    }
                }
            } header: {
                Text("场馆")
            } footer: {
                Text("点一行改名或改坐标；改名会同步改写该场馆下所有演出的地址。")
            }
        }
        .navigationTitle("剧种、演员与场馆")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .overlay {
            if isLoading && dramas.isEmpty && artists.isEmpty && venues.isEmpty {
                ProgressView()
            }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button {
                        newDramaName = ""
                        showAddDrama = true
                    } label: {
                        Label("新建剧种", systemImage: "theatermasks")
                    }
                    Button {
                        newArtistName = ""
                        showAddArtist = true
                    } label: {
                        Label("新建演员", systemImage: "person")
                    }
                    Button {
                        venueEditor = VenueEditorTarget(venue: nil)
                    } label: {
                        Label("新建场馆", systemImage: "mappin.and.ellipse")
                    }
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("新建")
            }
        }
        .task { await load() }
        .refreshable { await load() }
        .alert("新建剧种", isPresented: $showAddDrama) {
            TextField("剧种名称", text: $newDramaName)
            Button("取消", role: .cancel) {}
            Button("创建") {
                Task { await createDrama() }
            }
        } message: {
            Text("之后可以在录入演出时选择它。")
        }
        .alert("新建演员", isPresented: $showAddArtist) {
            TextField("演员姓名", text: $newArtistName)
            Button("取消", role: .cancel) {}
            Button("创建") {
                Task { await createArtist() }
            }
        } message: {
            Text("之后可以在演出里填写这位演员。")
        }
        .sheet(item: $venueEditor) { target in
            MujianVenueEditorSheet(venue: target.venue) { name, city, lat, lng in
                await saveVenue(target.venue, name: name, city: city, lat: lat, lng: lng)
            }
        }
        .confirmationDialog(
            pendingDelete.map { "删除「\($0.title)」？" } ?? "删除",
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            ),
            presenting: pendingDelete
        ) { target in
            Button("删除", role: .destructive) {
                Task { await delete(target) }
            }
            Button("取消", role: .cancel) {}
        } message: { _ in
            Text("已有演出引用时服务端可能拒绝删除，可先到网页版解除关联。")
        }
    }

    private func client() -> MujianClient {
        MujianClient(baseURL: baseURL, token: token)
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            async let dramaList = client().dramas()
            async let artistList = client().artists()
            async let venueList = client().venues()
            dramas = try await dramaList.sorted { $0.name < $1.name }
            artists = try await artistList.sorted { $0.name < $1.name }
            venues = try await venueList.sorted { $0.name < $1.name }
            error = nil
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }

    private func createDrama() async {
        let name = newDramaName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        do {
            _ = try await client().createDrama(name: name)
            await load()
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }

    private func createArtist() async {
        let name = newArtistName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        do {
            _ = try await client().createArtist(name: name)
            await load()
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }

    private func saveVenue(
        _ venue: MujianVenue?,
        name: String,
        city: String,
        lat: Double,
        lng: Double
    ) async -> String? {
        do {
            if let venue {
                _ = try await client().updateVenue(id: venue.id, name: name, city: city, lat: lat, lng: lng)
            } else {
                _ = try await client().createVenue(name: name, city: city, lat: lat, lng: lng)
            }
            await load()
            return nil
        } catch {
            return (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }

    private func delete(_ target: DeleteTarget) async {
        do {
            switch target {
            case .drama(let drama):
                try await client().deleteDrama(id: drama.id)
            case .artist(let artist):
                try await client().deleteArtist(id: artist.id)
            case .venue(let venue):
                try await client().deleteVenue(id: venue.id)
            }
            await load()
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }
}

// MARK: - 场馆编辑

private struct MujianVenueEditorSheet: View {

    @Environment(\.dismiss) private var dismiss

    let venue: MujianVenue?
    let onSave: (String, String, Double, Double) async -> String?

    @State private var name: String
    @State private var city: String
    @State private var latText: String
    @State private var lngText: String
    @State private var isSaving = false
    @State private var error: String?

    init(venue: MujianVenue?, onSave: @escaping (String, String, Double, Double) async -> String?) {
        self.venue = venue
        self.onSave = onSave
        _name = State(initialValue: venue?.name ?? "")
        _city = State(initialValue: venue?.city ?? "")
        _latText = State(initialValue: venue.map { String(format: "%g", $0.lat ?? 0) } ?? "")
        _lngText = State(initialValue: venue.map { String(format: "%g", $0.lng ?? 0) } ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("场馆名称", text: $name)
                        .zmPlainTextInput()
                    TextField("城市", text: $city)
                        .zmPlainTextInput()
                } footer: {
                    if venue != nil {
                        Text("改名会同步改写该场馆下所有演出的地址。")
                    }
                }

                Section("坐标（可选）") {
                    TextField("纬度", text: $latText)
                        #if os(iOS)
                        .keyboardType(.numbersAndPunctuation)
                        #endif
                    TextField("经度", text: $lngText)
                        #if os(iOS)
                        .keyboardType(.numbersAndPunctuation)
                        #endif
                }

                if let error {
                    Section {
                        Text(error).zmFont(.caption).foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle(venue == nil ? "新建场馆" : "编辑场馆")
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
        let lat = Double(latText.replacingOccurrences(of: ",", with: ".")) ?? 0
        let lng = Double(lngText.replacingOccurrences(of: ",", with: ".")) ?? 0
        let message = await onSave(
            name.trimmingCharacters(in: .whitespacesAndNewlines),
            city.trimmingCharacters(in: .whitespacesAndNewlines),
            lat,
            lng
        )
        if let message {
            error = message
        } else {
            dismiss()
        }
    }
}

// MARK: - 日历视图

private struct MujianCalendarView: View {

    let baseURL: URL
    let token: String

    @State private var month = Date()
    @State private var events: [MujianCalendarEvent] = []
    @State private var selectedDay = Date()
    @State private var isLoading = false
    @State private var error: String?

    private var calendar: Calendar {
        var calendar = Calendar.current
        calendar.firstWeekday = 2
        return calendar
    }

    private var client: MujianClient {
        MujianClient(baseURL: baseURL, token: token)
    }

    private var monthTitle: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy 年 M 月"
        return formatter.string(from: month)
    }

    private var monthKey: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM"
        return formatter.string(from: month)
    }

    /// 以周一为起点、补齐前后空格的 42 格。
    private var gridDays: [Date?] {
        let comps = calendar.dateComponents([.year, .month], from: month)
        guard let first = calendar.date(from: comps),
              let range = calendar.range(of: .day, in: .month, for: first) else {
            return []
        }
        let weekday = calendar.component(.weekday, from: first)
        let leading = (weekday - calendar.firstWeekday + 7) % 7
        var cells: [Date?] = Array(repeating: nil, count: leading)
        for day in range {
            cells.append(calendar.date(byAdding: .day, value: day - 1, to: first))
        }
        while cells.count % 7 != 0 { cells.append(nil) }
        return cells
    }

    private var eventsByDay: [Date: [MujianCalendarEvent]] {
        var result: [Date: [MujianCalendarEvent]] = [:]
        for event in events {
            guard let date = event.startsAt else { continue }
            result[calendar.startOfDay(for: date), default: []].append(event)
        }
        return result
    }

    private var selectedEvents: [MujianCalendarEvent] {
        eventsByDay[calendar.startOfDay(for: selectedDay)] ?? []
    }

    private var monthSummary: (count: Int, cost: Double) {
        (events.count, events.reduce(0) { $0 + ($1.totalCost ?? 0) })
    }

    var body: some View {
        List {
            Section {
                HStack {
                    Button { shiftMonth(-1) } label: {
                        Image(systemName: "chevron.left")
                    }
                    .buttonStyle(.borderless)
                    Spacer()
                    Text(monthTitle)
                        .zmFont(.headline)
                    Spacer()
                    Button { shiftMonth(1) } label: {
                        Image(systemName: "chevron.right")
                    }
                    .buttonStyle(.borderless)
                }
                HStack(spacing: 4) {
                    ForEach(["一", "二", "三", "四", "五", "六", "日"], id: \.self) { title in
                        Text(title)
                            .zmFont(.caption2)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                    }
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 7), spacing: 4) {
                    ForEach(Array(gridDays.enumerated()), id: \.offset) { _, day in
                        dayCell(day)
                    }
                }
                if !events.isEmpty {
                    Text("本月 \(monthSummary.count) 场 · \(mujianCalendarMoney(monthSummary.cost))")
                        .zmFont(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            if isLoading && events.isEmpty {
                Section {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("正在加载日历…")
                            .zmFont(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            } else if let error {
                Section {
                    Text(error)
                        .zmFont(.caption)
                        .foregroundStyle(.red)
                    Button("重试") {
                        Task { await load() }
                    }
                }
            } else if selectedEvents.isEmpty {
                Section {
                    Text("这一天没有演出")
                        .zmFont(.caption)
                        .foregroundStyle(.secondary)
                } header: {
                    Text(dayTitle(selectedDay))
                }
            } else {
                Section {
                    ForEach(selectedEvents) { event in
                        HStack(spacing: 10) {
                            VStack(spacing: 2) {
                                Text(event.startsAt.map { mujianCalendarHour($0) } ?? "—")
                                    .zmFont(.caption, weight: .semibold, monospacedDigit: true)
                                if let status = event.activeStatus, status == 1 {
                                    Text("已看")
                                        .zmFont(.caption2)
                                        .foregroundStyle(.green)
                                }
                            }
                            .frame(width: 40)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(event.name)
                                    .zmFont(.subheadline)
                                    .lineLimit(1)
                                Text([event.city, event.categoryLabel]
                                    .compactMap { $0 }
                                    .filter { !$0.isEmpty }
                                    .joined(separator: " · "))
                                    .zmFont(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 6)
                            if let rating = event.rating, rating > 0 {
                                Text("★\(rating)")
                                    .zmFont(.caption2)
                                    .foregroundStyle(.orange)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                } header: {
                    Text(dayTitle(selectedDay))
                }
            }
        }
        .navigationTitle("日历")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task(id: monthKey) { await load() }
    }

    @ViewBuilder
    private func dayCell(_ day: Date?) -> some View {
        if let day {
            let isSelected = calendar.isDate(day, inSameDayAs: selectedDay)
            let isToday = calendar.isDateInToday(day)
            let hasEvents = !(eventsByDay[calendar.startOfDay(for: day)] ?? []).isEmpty
            Button {
                selectedDay = day
            } label: {
                VStack(spacing: 3) {
                    Text("\(calendar.component(.day, from: day))")
                        .zmFont(.caption, weight: isToday ? .bold : .regular, monospacedDigit: true)
                        .foregroundStyle(isSelected ? Color.white : (isToday ? Color.accentColor : Color.primary))
                    Circle()
                        .fill(hasEvents ? (isSelected ? Color.white : Color.accentColor) : Color.clear)
                        .frame(width: 4, height: 4)
                }
                .frame(maxWidth: .infinity, minHeight: 32)
                .background(
                    isSelected ? Color.accentColor : Color.clear,
                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                )
            }
            .buttonStyle(.plain)
        } else {
            Color.clear.frame(minHeight: 32)
        }
    }

    private func shiftMonth(_ delta: Int) {
        if let next = calendar.date(byAdding: .month, value: delta, to: month) {
            month = next
            selectedDay = next
        }
    }

    private func dayTitle(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M 月 d 日 EEEE"
        return formatter.string(from: date)
    }

    private func load() async {
        isLoading = true
        error = nil
        defer { isLoading = false }
        do {
            let year = calendar.component(.year, from: month)
            let monthValue = calendar.component(.month, from: month)
            events = try await client.calendar(year: year, month: monthValue)
            if selectedEvents.isEmpty, let first = events.first, let date = first.startsAt {
                selectedDay = date
            }
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }
}

private func mujianCalendarHour(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "HH:mm"
    return formatter.string(from: date)
}

private func mujianCalendarMoney(_ value: Double) -> String {
    guard value > 0 else { return "¥0" }
    return "¥" + value.formatted(.number.precision(.fractionLength(0)))
}

// MARK: - 年度分析

private struct MujianYearlyView: View {

    let baseURL: URL
    let token: String

    @State private var year = Calendar.current.component(.year, from: Date())
    @State private var report: MujianYearlyReport?
    @State private var isLoading = false
    @State private var error: String?

    private var client: MujianClient {
        MujianClient(baseURL: baseURL, token: token)
    }

    private var yearOptions: [Int] {
        if let years = report?.availableYears, !years.isEmpty {
            return years.sorted(by: >)
        }
        let current = Calendar.current.component(.year, from: Date())
        return Array((current - 4)...current).reversed()
    }

    var body: some View {
        List {
            Section {
                Picker("年份", selection: $year) {
                    ForEach(yearOptions, id: \.self) { value in
                        Text("\(value) 年").tag(value)
                    }
                }
                .pickerStyle(.menu)
            }

            if isLoading && report == nil {
                Section {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("正在生成年度报告…")
                            .zmFont(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            } else if let error {
                Section {
                    Text(error)
                        .zmFont(.caption)
                        .foregroundStyle(.red)
                    Button("重试") {
                        Task { await load() }
                    }
                }
            } else if let report {
                overviewSection(report)
                monthlySection(report)
                distributionSection("剧种分布", items: report.categoryDist ?? [], tint: .purple)
                distributionSection("城市分布", items: report.cityDist ?? [], tint: .blue)
                distributionSection("评分分布", items: report.ratingDist ?? [], tint: .orange)
                weekdaySection(report.weekdayDist ?? [])
                rankSection("最常看的演员", items: report.topArtists ?? [])
                rankSection("最常看的剧目", items: report.topDramas ?? [])
                rankSection("最常去的场馆", items: report.topVenues ?? [])
            } else {
                Section {
                    EmptyStateView(
                        symbol: "chart.bar.doc.horizontal",
                        title: "还没有年度数据",
                        message: "录入演出后，这里会汇总全年场次、开销与最常看的演员。"
                    )
                    .listRowBackground(Color.clear)
                }
            }
        }
        .navigationTitle("年度分析")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task(id: year) { await load() }
    }

    private func overviewSection(_ report: MujianYearlyReport) -> some View {
        let kpi = report.overview
        return Section {
            HStack(spacing: 12) {
                yearlyMetric("场次", value: "\(kpi?.totalRecords ?? 0)")
                yearlyMetric("开销", value: mujianCalendarMoney(kpi?.totalCost ?? 0))
                yearlyMetric("平均分", value: String(format: "%.1f", kpi?.avgRating ?? 0))
                yearlyMetric("城市", value: "\(kpi?.totalCities ?? 0)")
            }
            HStack(spacing: 12) {
                yearlyMetric("观演小时", value: String(format: "%.0f", kpi?.totalHours ?? 0))
                yearlyMetric("新演员", value: "\(kpi?.newArtists ?? 0)")
                yearlyMetric("新剧目", value: "\(kpi?.newDramas ?? 0)")
            }
        } header: {
            Text("\(report.year ?? year) 年概览")
        }
    }

    private func yearlyMetric(_ title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .zmFont(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .zmFont(.subheadline, weight: .semibold, monospacedDigit: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func monthlySection(_ report: MujianYearlyReport) -> some View {
        let points = (report.monthly ?? []).filter { ($0.count ?? 0) > 0 }
        if !points.isEmpty {
            Section {
                Chart(points) { point in
                    BarMark(
                        x: .value("月份", String(point.period.suffix(2))),
                        y: .value("场次", point.count ?? 0)
                    )
                    .foregroundStyle(Color.purple.opacity(0.7))
                }
                .frame(height: 150)
                .padding(.vertical, 4)

                ForEach(points) { point in
                    HStack {
                        Text(point.period)
                            .zmFont(.caption, monospacedDigit: true)
                        Spacer()
                        Text("\(point.count ?? 0) 场 · \(mujianCalendarMoney(point.cost ?? 0))")
                            .zmFont(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("月度分布")
            }
        }
    }

    @ViewBuilder
    private func distributionSection(
        _ title: String,
        items: [MujianYearlyReport.Distribution],
        tint: Color
    ) -> some View {
        let top = Array(items.prefix(8))
        if !top.isEmpty {
            Section {
                ForEach(top) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(item.name)
                                .zmFont(.subheadline)
                                .lineLimit(1)
                            Spacer(minLength: 8)
                            Text("\(item.count ?? 0) 场")
                                .zmFont(.caption2, monospacedDigit: true)
                                .foregroundStyle(.secondary)
                            Text("\(Int((item.pct ?? 0).rounded()))%")
                                .zmFont(.caption2, monospacedDigit: true)
                                .foregroundStyle(.tertiary)
                                .frame(width: 34, alignment: .trailing)
                        }
                        ProgressView(value: min(max((item.pct ?? 0) / 100, 0), 1))
                            .tint(tint)
                    }
                    .padding(.vertical, 2)
                }
            } header: {
                Text(title)
            }
        }
    }

    @ViewBuilder
    private func weekdaySection(_ items: [MujianYearlyReport.Weekday]) -> some View {
        if !items.isEmpty {
            Section {
                Chart(items) { item in
                    BarMark(
                        x: .value("星期", item.name),
                        y: .value("场次", item.count ?? 0)
                    )
                    .foregroundStyle(Color.teal.opacity(0.7))
                }
                .frame(height: 130)
                .padding(.vertical, 4)
            } header: {
                Text("星期分布")
            }
        }
    }

    @ViewBuilder
    private func rankSection(_ title: String, items: [MujianYearlyReport.Rank]) -> some View {
        let top = Array(items.prefix(8))
        if !top.isEmpty {
            Section {
                ForEach(Array(top.enumerated()), id: \.element.id) { index, item in
                    HStack {
                        Text("\(index + 1)")
                            .zmFont(.caption2, monospacedDigit: true)
                            .foregroundStyle(.secondary)
                            .frame(width: 18, alignment: .leading)
                        Text(item.name)
                            .zmFont(.subheadline)
                            .lineLimit(1)
                        Spacer()
                        Text("\(item.count ?? 0) 场")
                            .zmFont(.caption2, monospacedDigit: true)
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text(title)
            }
        }
    }

    private func load() async {
        isLoading = true
        error = nil
        defer { isLoading = false }
        do {
            report = try await client.yearlyReport(year: year)
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }
}
