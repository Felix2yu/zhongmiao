import SwiftUI
import ZhongmiaoCore

struct BiliHistoryScreen: View {

    @Environment(AppModel.self) private var model
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    let service: ServiceDefinition
    let baseURL: URL
    let definition: IntegrationDefinition

    @State private var store: IntegrationSnapshotModel<BiliHistorySnapshot>
    /// 搜索关键词。非空时列表切到搜索结果。
    @State private var query = ""
    @State private var searchResults: [BiliHistoryRecord] = []
    @State private var searchTotal: Int64 = 0
    @State private var searchPage = 1
    @State private var isSearching = false
    @State private var searchError: String?
    /// 主分类，用于筛选「最近观看」。
    @State private var categories: [BiliMainCategory] = []
    @State private var selectedCategory: String?
    @State private var filteredRecords: [BiliHistoryRecord] = []
    @State private var selectedRecord: BiliHistoryRecord?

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
            serviceID: "bili-history",
            baseURL: baseURL,
            center: center,
            loader: {
                let client = BiliHistoryClient(baseURL: baseURL)
                async let daily = client.dailyCount()
                async let records = client.recentRecords()
                async let monthly = client.monthlyStats()
                return BiliHistorySnapshot(
                    daily: try? await daily,
                    records: try await records,
                    monthly: try? await monthly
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
                            BiliVideoDetailSheet(record: record, baseURL: baseURL) {
                                selectedRecord = nil
                                filteredRecords.removeAll { $0.id == record.id }
                                searchResults.removeAll { $0.id == record.id }
                                if model.network.isOnline { Task { await store.refresh() } }
                            }
                        }
                }
            },
            detail: {
                if let record = selectedRecord {
                    BiliVideoDetailSheet(
                        record: record,
                        baseURL: baseURL,
                        showsDismiss: false
                    ) {
                        selectedRecord = nil
                        filteredRecords.removeAll { $0.id == record.id }
                        searchResults.removeAll { $0.id == record.id }
                        if model.network.isOnline { Task { await store.refresh() } }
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
                metrics
                    .listRowInsets(EdgeInsets(top: 8, leading: 14, bottom: 8, trailing: 14))
            }

            if !store.center.drafts(for: "bili-history").isEmpty {
                Section {
                    IntegrationOfflineDraftBanner(drafts: store.center.drafts(for: "bili-history")) {
                        Task {
                            await store.center.flushOfflineDrafts()
                            await store.refresh()
                        }
                    }
                } footer: {
                    Text("离线期间的删除与备注先存在本机，联网后自动提交到哔哩。")
                }
            }

            if let error = store.error {
                Section {
                    IntegrationStatusBanner(
                        state: store.center.state(for: "bili-history"),
                        error: error,
                        onConfigure: {},
                        onRetry: { Task { await store.refresh() } },
                        isOffline: !model.network.isOnline
                    )
                    .listRowInsets(EdgeInsets())
                }
            }

            Section {
                IntegrationSearchField(
                    text: $query,
                    placeholder: "搜索标题或 UP 主",
                    onSubmit: { Task { await runSearch(reset: true) } },
                    onChange: { Task { await runSearch(reset: true) } }
                )
                .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
            }

            if !categories.isEmpty {
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            categoryChip(title: "全部", name: nil)
                            ForEach(categories.prefix(12)) { category in
                                categoryChip(title: category.name, name: category.name)
                            }
                        }
                    }
                    .listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12))
                } header: {
                    Text("按主分类筛选")
                }
            }

            if let tags = store.snapshot?.monthly?.tagRanking, !tags.isEmpty {
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(Array(tags.prefix(8).enumerated()), id: \.offset) { _, tag in
                                CapsuleTag(text: "\(tag.tagName ?? "标签") \(tag.count ?? 0)", tint: .pink)
                            }
                        }
                    }
                    .listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12))
                } header: {
                    Text("本月偏好")
                }
            }

            if isSearching {
                Section {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("正在搜索…").zmFont(.caption).foregroundStyle(.secondary)
                    }
                }
            } else if let searchError {
                Section {
                    Text(searchError).zmFont(.caption).foregroundStyle(.red)
                }
            } else if !query.isEmpty {
                Section {
                    if searchResults.isEmpty {
                        EmptyStateView(
                            symbol: "magnifyingglass",
                            title: "没有匹配的视频",
                            message: "换个关键词试试。"
                        )
                        .listRowBackground(Color.clear)
                    } else {
                        ForEach(searchResults) { record in
                            recordButton(record)
                        }
                        if searchResults.count < Int(searchTotal) {
                            Button {
                                Task { await loadMore() }
                            } label: {
                                Label("加载更多", systemImage: "arrow.down.circle")
                                    .zmFont(.caption)
                            }
                            .disabled(isSearching)
                        }
                    }
                } header: {
                    Text("搜索结果 \(searchResults.count) / \(searchTotal)")
                }
            } else if !filteredRecords.isEmpty {
                Section {
                    ForEach(filteredRecords) { record in
                        recordButton(record)
                    }
                } header: {
                    Text(selectedCategory.map { "「\($0)」的观看记录" } ?? "最近观看")
                }
            } else {
                Section {
                    EmptyStateView(
                        symbol: "play.rectangle",
                        title: "还没有观看记录",
                        message: "拾帧集同步 Bilibili 历史后会显示在这里。"
                    )
                    .listRowBackground(Color.clear)
                }
            }

            Section {
                NavigationLink {
                    BiliHistoryAnalysisView(baseURL: baseURL)
                } label: {
                    Label("观看分析与热力图", systemImage: "chart.bar.xaxis")
                }
                NavigationLink {
                    ServiceScreen(service: service, initialURL: baseURL)
                } label: {
                    Label("搜索、导出与详情", systemImage: "safari")
                }
            } footer: {
                Text("年度热力图可下钻到单日统计；导出与视频详情仍在网页版或详情页。")
            }
        }
        .navigationTitle(service.name)
        .integrationOfflineBanner(model.network.isOnline)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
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
            if model.network.isOnline {
                await store.refreshIfNeeded()
                await loadCategories()
            }
            filteredRecords = store.snapshot?.records ?? []
        }
        .onChange(of: store.lastUpdated) { _, _ in
            if query.isEmpty {
                Task { await applyCategory() }
            }
        }
        .onChange(of: model.network.isOnline) { _, online in
            guard online else { return }
            Task {
                await store.center.flushOfflineDrafts()
                await store.refresh()
                filteredRecords = store.snapshot?.records ?? []
            }
        }
    }

    private var metrics: some View {
        let daily = store.snapshot?.daily
        let monthly = store.snapshot?.monthly
        return HStack(spacing: 10) {
            metric("今日", value: daily?.totalCount.map(String.init) ?? "—", tint: .accentColor)
            metric("今日时长", value: watchTime(daily?.totalWatchSeconds ?? 0), tint: .blue)
            metric("本月视频", value: monthly?.totalVideos.map(String.init) ?? "—", tint: .pink)
        }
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
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func watchTime(_ seconds: Int) -> String {
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        if hours > 0 { return "\(hours) 小时 \(minutes) 分" }
        return "\(minutes) 分钟"
    }

    private func recordButton(_ record: BiliHistoryRecord) -> some View {
        Button {
            selectedRecord = record
        } label: {
            recordRow(record)
        }
        .buttonStyle(.plain)
    }

    private func recordRow(_ record: BiliHistoryRecord) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top) {
                Text(record.title)
                    .zmFont(.subheadline)
                    .lineLimit(2)
                Spacer(minLength: 6)
                if record.isCompleted {
                    CapsuleTag(text: "看完", tint: .green)
                }
            }
            HStack(spacing: 8) {
                if let author = record.authorName, !author.isEmpty {
                    Text(author)
                }
                if let date = record.watchedDate {
                    Text(date.formatted(.dateTime.month().day().hour().minute()))
                }
                if let duration = record.duration, duration > 0 {
                    Text("\(duration / 60) 分钟")
                }
            }
            .zmFont(.caption2)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 1)
    }

    private func categoryChip(title: String, name: String?) -> some View {
        let selected = selectedCategory == name
        return Button {
            selectedCategory = name
            Task { await applyCategory() }
        } label: {
            Text(title)
                .zmFont(.caption, weight: selected ? .semibold : .regular)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .foregroundStyle(selected ? Color.white : Color.secondary)
                .background(
                    selected ? Color.accentColor : Color.secondary.opacity(0.12),
                    in: Capsule()
                )
        }
        .buttonStyle(.plain)
    }

    // MARK: - 搜索与筛选

    private func runSearch(reset: Bool) async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            searchResults = []
            searchTotal = 0
            searchError = nil
            return
        }
        if reset {
            searchPage = 1
            searchResults = []
        }
        isSearching = true
        searchError = nil
        defer { isSearching = false }
        do {
            let page = try await BiliHistoryClient(baseURL: baseURL).search(
                query: trimmed,
                page: searchPage,
                size: 30
            )
            searchResults = reset ? page.records : searchResults + page.records
            searchTotal = page.total ?? Int64(searchResults.count)
        } catch {
            searchError = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }

    private func loadMore() async {
        searchPage += 1
        await runSearch(reset: false)
    }

    private func applyCategory() async {
        let client = BiliHistoryClient(baseURL: baseURL)
        do {
            if let selectedCategory {
                // 分类筛选走列表接口：它支持 main_category，搜索接口不支持。
                let data = try await client.records(mainCategory: selectedCategory, size: 60)
                filteredRecords = data
            } else {
                filteredRecords = store.snapshot?.records ?? []
            }
        } catch {
            searchError = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
            filteredRecords = store.snapshot?.records ?? []
        }
    }

    private func loadCategories() async {
        guard categories.isEmpty else { return }
        if let loaded = try? await BiliHistoryClient(baseURL: baseURL).mainCategories() {
            categories = loaded
        }
    }
}

// MARK: - 视频详情

private struct BiliVideoDetailSheet: View {

    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model

    let record: BiliHistoryRecord
    let baseURL: URL

    /// 窄屏 sheet 呈现（需要关闭按钮）；双栏右栏传 false——右栏里 dismiss
    /// 会把整个服务页从外层栈 pop 掉，且删除后直接回占位。
    var showsDismiss = true

    let onDeleted: () -> Void

    @State private var info: BiliVideoInfo?
    @State private var isLoading = false
    @State private var error: String?
    @State private var confirmDelete = false
    @State private var isDeleting = false
    @State private var remark = ""
    @State private var isSavingRemark = false
    @State private var remarkNote: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(alignment: .top, spacing: 12) {
                        cover
                        VStack(alignment: .leading, spacing: 5) {
                            Text(info?.title ?? record.title)
                                .zmFont(.headline)
                            if let author = info?.ownerName ?? record.authorName, !author.isEmpty {
                                Label(author, systemImage: "person.crop.circle")
                                    .zmFont(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            if let watched = record.watchedDate {
                                Text("观看于 " + watched.formatted(.dateTime.year().month().day().hour().minute()))
                                    .zmFont(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            if let duration = info?.duration ?? record.duration, duration > 0 {
                                Text("时长 \(duration / 60) 分钟")
                                    .zmFont(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }

                if isLoading {
                    Section {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("正在读取详情…").zmFont(.caption).foregroundStyle(.secondary)
                        }
                    }
                } else if let error {
                    Section {
                        Text(error).zmFont(.caption).foregroundStyle(.red)
                    }
                }

                if let info {
                    Section("数据") {
                        if let views = info.statView {
                            LabeledContent("播放", value: compact(views))
                        }
                        if let likes = info.statLike {
                            LabeledContent("点赞", value: compact(likes))
                        }
                    }
                    if let desc = info.desc, !desc.isEmpty {
                        Section("简介") {
                            Text(desc)
                                .zmFont(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                if let bvid = record.bvid ?? info?.bvid {
                    Section("备注") {
                        TextField("写点备注…", text: $remark, axis: .vertical)
                            .lineLimit(2...5)
                        HStack {
                            if let remarkNote {
                                Text(remarkNote)
                                    .zmFont(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(isSavingRemark ? "保存中…" : "保存备注") {
                                Task { await saveRemark(bvid: bvid) }
                            }
                            .disabled(isSavingRemark || record.viewAt == nil)
                        }
                    }

                    Section {
                        if let url = videoURL(bvid: bvid, info: info) {
                            Link(destination: url) {
                                Label("在 B 站打开", systemImage: "arrow.up.right.square")
                            }
                        }
                        Button(role: .destructive) {
                            confirmDelete = true
                        } label: {
                            if isDeleting {
                                ProgressView().controlSize(.small)
                            } else {
                                Label("删除这条观看记录", systemImage: "trash")
                            }
                        }
                        .disabled(isDeleting)
                    } footer: {
                        Text("删除是软删除，服务端没有恢复接口；B 站上的视频不会被删除。")
                    }
                }
            }
            .navigationTitle("视频详情")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                if showsDismiss {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("关闭") { dismiss() }
                    }
                }
            }
            .task { await load() }
            .confirmationDialog("删除这条观看记录？", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("删除", role: .destructive) {
                    Task { await delete() }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("删除后不会出现在拾帧集的浏览记录里，且无法从 App 恢复。")
            }
        }
    }

    private var cover: some View {
        Group {
            if let url = coverURL {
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
        .frame(width: 104, height: 66)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    private var placeholder: some View {
        ZStack {
            Rectangle().fill(.quaternary.opacity(0.35))
            Image(systemName: "play.rectangle")
                .foregroundStyle(.secondary)
        }
    }

    private var coverURL: URL? {
        guard let raw = info?.pic ?? record.cover, !raw.isEmpty else { return nil }
        if raw.hasPrefix("//") { return URL(string: "https:" + raw) }
        return URL(string: raw)
    }

    private func load() async {
        remark = record.remark ?? ""
        guard let bvid = record.bvid, !bvid.isEmpty else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            info = try await BiliHistoryClient(baseURL: baseURL).videoInfo(bvid: bvid)
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }

    private func saveRemark(bvid: String) async {
        guard let viewAt = record.viewAt, viewAt > 0, !isSavingRemark else { return }
        let trimmed = remark.trimmingCharacters(in: .whitespacesAndNewlines)
        if !model.network.isOnline {
            model.integrations.enqueueDraft(OfflineDraft(
                serviceID: "bili-history",
                kind: .biliHistoryRemark,
                title: "保存备注：\(record.title)",
                payload: ["bvid": bvid, "view_at": String(viewAt), "remark": trimmed]
            ))
            remarkNote = "已离线保存，联网后自动提交"
            return
        }
        isSavingRemark = true
        remarkNote = nil
        defer { isSavingRemark = false }
        do {
            try await BiliHistoryClient(baseURL: baseURL).updateRemark(
                bvid: bvid,
                viewAt: viewAt,
                remark: trimmed
            )
            remarkNote = "已保存"
        } catch {
            remarkNote = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }

    private func delete() async {
        guard let bvid = record.bvid, !bvid.isEmpty, !isDeleting else { return }
        if !model.network.isOnline {
            model.integrations.enqueueDraft(OfflineDraft(
                serviceID: "bili-history",
                kind: .biliHistoryDelete,
                title: "删除观看记录：\(record.title)",
                payload: ["bvid": bvid]
            ))
            onDeleted()
            if showsDismiss { dismiss() }
            return
        }
        isDeleting = true
        defer { isDeleting = false }
        do {
            try await BiliHistoryClient(baseURL: baseURL).deleteHistory(bvids: [bvid])
            onDeleted()
            if showsDismiss { dismiss() }
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }

    private func videoURL(bvid: String, info: BiliVideoInfo?) -> URL? {
        if let raw = info?.originalURL, let url = URL(string: raw) { return url }
        return URL(string: "https://www.bilibili.com/video/\(bvid)")
    }

    private func compact(_ value: Int64) -> String {
        if value >= 10_000 {
            return String(format: "%.1f 万", Double(value) / 10_000)
        }
        return "\(value)"
    }
}
