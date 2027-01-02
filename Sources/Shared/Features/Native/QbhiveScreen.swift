import SwiftUI
import ZhongmiaoCore

struct QbhiveScreen: View {

    @Environment(AppModel.self) private var model
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    let service: ServiceDefinition
    let baseURL: URL
    let definition: IntegrationDefinition

    @State private var store: QbhiveModel
    @State private var showCredential = false
    @State private var showAddTorrent = false
    @State private var detailTorrent: QbhiveTorrent?

    init(
        service: ServiceDefinition,
        baseURL: URL,
        definition: IntegrationDefinition,
        center: IntegrationCenter
    ) {
        self.service = service
        self.baseURL = baseURL
        self.definition = definition
        _store = State(initialValue: QbhiveModel(service: service, baseURL: baseURL, center: center))
    }

    var body: some View {
        IntegrationSplitLayout(
            sidebar: {
                if isExpanded {
                    sidebarContent
                } else {
                    sidebarContent
                        .sheet(item: $detailTorrent) { torrent in
                            QbhiveTorrentDetailView(
                                torrent: torrent,
                                baseURL: baseURL,
                                center: store.center
                            ) {
                                detailTorrent = nil
                                Task { await store.refresh() }
                            }
                        }
                }
            },
            detail: {
                if let torrent = detailTorrent {
                    QbhiveTorrentDetailView(
                        torrent: torrent,
                        baseURL: baseURL,
                        center: store.center,
                        showsDismiss: false
                    ) {
                        detailTorrent = nil
                        Task { await store.refresh() }
                    }
                    .id(torrent.hash)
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
                speedCard
                    .listRowInsets(EdgeInsets(top: 8, leading: 14, bottom: 8, trailing: 14))
            }

            if !store.center.drafts(for: "qbhive").isEmpty {
                Section {
                    IntegrationOfflineDraftBanner(drafts: store.center.drafts(for: "qbhive")) {
                        Task {
                            await store.center.flushOfflineDrafts()
                            await store.refresh()
                        }
                    }
                } footer: {
                    Text("离线期间的添加、暂停/继续、限速与删除先存在本机，联网后自动提交。")
                }
            }

            if let state = bannerState {
                Section {
                    IntegrationStatusBanner(
                        state: state,
                        error: store.error ?? store.center.lastErrors["qbhive"],
                        onConfigure: { showCredential = true },
                        onRetry: { Task { await store.refresh() } },
                        isOffline: !model.network.isOnline
                    )
                    .listRowInsets(EdgeInsets())
                }
            }

            Section {
                counts
                    .listRowInsets(EdgeInsets(top: 6, leading: 14, bottom: 6, trailing: 14))
            }

            Section {
                chips
                    .listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12))

                HStack(spacing: 10) {
                    Picker("排序", selection: Binding(
                        get: { store.sort },
                        set: { newValue in
                            store.sort = newValue
                            Task { await store.refresh() }
                        }
                    )) {
                        ForEach(QbhiveModel.Sort.allCases) { item in
                            Text(item.title).tag(item)
                        }
                    }
                    .pickerStyle(.menu)

                    Button {
                        store.sortAscending.toggle()
                        Task { await store.refresh() }
                    } label: {
                        Label(
                            store.sortAscending ? "升序" : "降序",
                            systemImage: store.sortAscending ? "arrow.up" : "arrow.down"
                        )
                        .zmFont(.caption)
                    }
                    .buttonStyle(.borderless)
                }
            }

            if store.torrents.isEmpty {
                Section {
                    EmptyStateView(
                        symbol: "arrow.down.circle",
                        title: "没有符合条件的种子",
                        message: "换个筛选条件，或到网页版添加下载。"
                    )
                    .listRowBackground(Color.clear)
                }
            } else {
                Section {
                    ForEach(store.torrents) { torrent in
                        torrentRow(torrent)
                    }
                } header: {
                    Text("种子")
                }
            }

            if let feeds = store.snapshot?.feeds, !feeds.isEmpty {
                Section {
                    ForEach(feeds) { feed in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(feed.feedName ?? feed.feedId ?? "RSS")
                                    .zmFont(.subheadline)
                                if let error = feed.lastError, !error.isEmpty {
                                    Text(error).zmFont(.caption2).foregroundStyle(.red)
                                } else {
                                    Text("匹配 \(feed.matched ?? 0) · 下载 \(feed.downloaded ?? 0) · 失败 \(feed.failed ?? 0)")
                                        .zmFont(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            if feed.enabled == true {
                                CapsuleTag(text: "启用", tint: .green)
                            }
                        }
                    }
                } header: {
                    Text("RSS")
                }
            }

            Section {
                NavigationLink {
                    QbhiveLimiterView(store: store)
                } label: {
                    Label("全局限速", systemImage: "speedometer")
                }

                NavigationLink {
                    QbhiveToolsView(
                        baseURL: baseURL,
                        token: store.center.credential(for: "qbhive")?.bearer ?? "",
                        torrents: store.torrents
                    ) {
                        Task { await store.refresh() }
                    }
                } label: {
                    Label("RSS 规则与文件管理", systemImage: "folder.badge.gearshape")
                }

                NavigationLink {
                    ServiceScreen(service: service, initialURL: baseURL)
                } label: {
                    Label("高级设置与文件管理", systemImage: "safari")
                }
            } footer: {
                Text("原生支持添加下载、暂停/继续、校验、删除任务、单任务与全局限速、排序、种子详情、RSS 规则与批量重命名；qB 高级设置仍在网页版。")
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
                    showAddTorrent = true
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("添加下载")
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
        }
        .refreshWhenIntegrationReady(center: store.center, serviceID: "qbhive") {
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
        .sheet(isPresented: $showAddTorrent) {
            QbhiveAddTorrentSheet { urls, savePath, category, tags, stopped in
                await store.addTorrent(
                    urls: urls,
                    savePath: savePath,
                    category: category,
                    tags: tags,
                    stopped: stopped,
                    isOffline: !model.network.isOnline
                )
            }
        }
    }

    private var bannerState: IntegrationCenter.CredentialState? {
        let state = store.center.state(for: "qbhive")
        if state.isUsable && store.error == nil { return nil }
        return state
    }

    private var speedCard: some View {
        let stats = store.snapshot?.stats
        return HStack(spacing: 10) {
            speedMetric("下载", value: stats?.dlSpeed ?? 0, symbol: "arrow.down", tint: .blue)
            speedMetric("上传", value: stats?.upSpeed ?? 0, symbol: "arrow.up", tint: .green)
        }
    }

    private func speedMetric(_ title: String, value: Double, symbol: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Label(title, systemImage: symbol)
                .zmFont(.caption2)
                .foregroundStyle(.secondary)
            Text(bytesPerSecond(value))
                .zmFont(.title3, weight: .semibold, monospacedDigit: true)
                .foregroundStyle(tint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var counts: some View {
        let stats = store.snapshot?.stats
        return HStack(spacing: 14) {
            countItem("下载中", stats?.downloadingCount ?? 0, .blue)
            countItem("做种", stats?.seedingCount ?? 0, .green)
            countItem("错误", stats?.erroredCount ?? 0, .red)
            countItem("活动", stats?.activeCount ?? 0, .accentColor)
        }
    }

    private func countItem(_ title: String, _ value: Int, _ tint: Color) -> some View {
        VStack(spacing: 2) {
            Text("\(value)")
                .zmFont(.subheadline, weight: .semibold, monospacedDigit: true)
                .foregroundStyle(tint)
            Text(title)
                .zmFont(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(QbhiveModel.Filter.allCases) { filter in
                    Button {
                        store.filter = filter
                    } label: {
                        Text(filter.title)
                            .zmFont(.caption, weight: .medium)
                            .padding(.horizontal, 10)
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

    private func torrentRow(_ torrent: QbhiveTorrent) -> some View {
        let expanded = store.expandedHash == torrent.hash
        return VStack(alignment: .leading, spacing: 7) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) {
                    store.expandedHash = expanded ? nil : torrent.hash
                }
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(torrent.name)
                            .zmFont(.subheadline)
                            .lineLimit(2)
                        Spacer(minLength: 6)
                        Text("\(Int((torrent.progress ?? 0) * 100))%")
                            .zmFont(.caption2, monospacedDigit: true)
                            .foregroundStyle(.secondary)
                    }

                    ProgressView(value: min(max(torrent.progress ?? 0, 0), 1))
                        .tint(torrent.isErrored ? .red : (torrent.isSeeding ? .green : .accentColor))

                    HStack(spacing: 8) {
                        Text(torrent.state ?? "未知")
                            .zmFont(.caption2)
                            .foregroundStyle(torrent.isErrored ? .red : .secondary)
                        if let size = torrent.size {
                            Text(formatBytes(size))
                                .zmFont(.caption2, monospacedDigit: true)
                                .foregroundStyle(.secondary)
                        }
                        if let down = torrent.dlspeed, down > 0 {
                            Text("↓" + bytesPerSecond(down))
                                .zmFont(.caption2, monospacedDigit: true)
                                .foregroundStyle(.blue)
                        }
                        if let up = torrent.upspeed, up > 0 {
                            Text("↑" + bytesPerSecond(up))
                                .zmFont(.caption2, monospacedDigit: true)
                                .foregroundStyle(.green)
                        }
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded {
                HStack(spacing: 8) {
                    if store.busyHashes.contains(torrent.hash) {
                        ProgressView().controlSize(.small)
                    }
                    if torrent.isStopped || torrent.isErrored {
                        actionButton("继续", action: "resume", torrent: torrent)
                    } else {
                        actionButton("暂停", action: "pause", torrent: torrent)
                    }
                    actionButton("校验", action: "recheck", torrent: torrent)
                    Button("详情") {
                        detailTorrent = torrent
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    Menu("限速") {
                        Button("不限速") {
                            Task {
                                await store.setUploadLimit(0, on: torrent, isOffline: !model.network.isOnline)
                            }
                        }
                        ForEach([128, 512, 1024, 2048, 5120], id: \.self) { kb in
                            Button("上传 \(kb) KB/s") {
                                Task {
                                    await store.setUploadLimit(
                                        kb,
                                        on: torrent,
                                        isOffline: !model.network.isOnline
                                    )
                                }
                            }
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private func actionButton(_ title: String, action: String, torrent: QbhiveTorrent) -> some View {
        Button(title) {
            Task { await store.perform(action, on: torrent, isOffline: !model.network.isOnline) }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
    }
}

private func bytesPerSecond(_ value: Double) -> String {
    guard value > 0 else { return "0 B/s" }
    return formatBytes(Int64(value)) + "/s"
}

private func formatBytes(_ value: Int64) -> String {
    let units = ["B", "KB", "MB", "GB", "TB"]
    var amount = Double(value)
    var index = 0
    while amount >= 1024, index < units.count - 1 {
        amount /= 1024
        index += 1
    }
    return String(format: amount >= 100 ? "%.0f %@" : "%.1f %@", amount, units[index])
}

// MARK: - 添加下载

private struct QbhiveAddTorrentSheet: View {

    @Environment(\.dismiss) private var dismiss

    let onSubmit: (String, String, String, String, Bool) async -> String?

    @State private var urls = ""
    @State private var savePath = ""
    @State private var category = ""
    @State private var tags = ""
    @State private var stopped = false
    @State private var isSaving = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("磁力链接或种子地址（可多行）", text: $urls, axis: .vertical)
                        .lineLimit(3...8)
                        .zmPlainTextInput()
                } footer: {
                    Text("只接受 magnet: 与 http(s) 链接，多行会一次提交多个任务。")
                }

                Section("可选") {
                    TextField("保存路径（留空用 qB 默认）", text: $savePath)
                        .zmPlainTextInput()
                    TextField("分类", text: $category)
                        .zmPlainTextInput()
                    TextField("标签（逗号分隔）", text: $tags)
                        .zmPlainTextInput()
                    Toggle("添加后暂停", isOn: $stopped)
                }

                if let error {
                    Section {
                        Text(error).zmFont(.caption).foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("添加下载")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isSaving ? "提交中…" : "添加") {
                        Task { await submit() }
                    }
                    .disabled(isSaving || urls.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func submit() async {
        guard !isSaving else { return }
        isSaving = true
        error = nil
        defer { isSaving = false }
        let message = await onSubmit(
            urls.trimmingCharacters(in: .whitespacesAndNewlines),
            savePath.trimmingCharacters(in: .whitespacesAndNewlines),
            category.trimmingCharacters(in: .whitespacesAndNewlines),
            tags.trimmingCharacters(in: .whitespacesAndNewlines),
            stopped
        )
        if let message {
            error = message
        } else {
            dismiss()
        }
    }
}

// MARK: - 种子详情

/// 单个种子的详情。字段全部来自列表接口，限速单独读取；文件列表蜂巢未开放，仍走网页版。
private struct QbhiveTorrentDetailView: View {

    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model

    let torrent: QbhiveTorrent
    let baseURL: URL
    let center: IntegrationCenter

    /// 窄屏 sheet 呈现（需要关闭按钮）；双栏右栏传 false——右栏里 dismiss
    /// 会把整个服务页从外层栈 pop 掉，且不需要手动关闭。
    var showsDismiss = true

    let onDeleted: () -> Void

    @State private var limitText = ""
    @State private var isLoadingLimit = true
    @State private var isSavingLimit = false
    @State private var limitError: String?
    @State private var copied = false
    @State private var showDeleteConfirm = false
    @State private var deleteFiles = false
    @State private var isDeleting = false
    @State private var deleteError: String?

    private var client: QbhiveClient {
        QbhiveClient(baseURL: baseURL, token: center.credential(for: "qbhive")?.bearer ?? "")
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(torrent.name)
                        .zmFont(.headline)
                    ProgressView(value: min(max(torrent.progress ?? 0, 0), 1))
                        .tint(torrent.isErrored ? .red : (torrent.isSeeding ? .green : .accentColor))
                    LabeledContent("进度", value: "\(Int((torrent.progress ?? 0) * 100))%")
                    LabeledContent("状态", value: torrent.state ?? "未知")
                    if let size = torrent.size {
                        LabeledContent("大小", value: formatBytes(size))
                    }
                    if let downloaded = torrent.downloaded {
                        LabeledContent("已下载", value: formatBytes(downloaded))
                    }
                    if let uploaded = torrent.uploaded {
                        LabeledContent("已上传", value: formatBytes(uploaded))
                    }
                    if let ratio = torrent.ratio {
                        LabeledContent("分享率", value: String(format: "%.2f", ratio))
                    }
                    if let down = torrent.dlspeed, down > 0 {
                        LabeledContent("下载速度", value: bytesPerSecond(down))
                    }
                    if let up = torrent.upspeed, up > 0 {
                        LabeledContent("上传速度", value: bytesPerSecond(up))
                    }
                    LabeledContent(
                        "连接",
                        value: "种子 \(torrent.numSeeds ?? 0) · 用户 \(torrent.numLeechs ?? 0)"
                    )
                } header: {
                    Text("概览")
                }

                Section("路径") {
                    pathRow("保存路径", value: torrent.savePath)
                    pathRow("内容路径", value: torrent.contentPath)
                }

                Section("分类与标签") {
                    LabeledContent("分类", value: torrent.category.flatMap { $0.isEmpty ? nil : $0 } ?? "未设置")
                    LabeledContent("标签", value: torrent.tags.flatMap { $0.isEmpty ? nil : $0 } ?? "未设置")
                }

                Section {
                    HStack(spacing: 8) {
                        TextField("KB/s，0 表示不限速", text: $limitText)
                            #if os(iOS)
                            .keyboardType(.numberPad)
                            #endif
                            .zmPlainTextInput()
                        Button(isSavingLimit ? "保存中…" : "保存") {
                            Task { await saveLimit() }
                        }
                        .disabled(isSavingLimit || isLoadingLimit)
                    }
                    Button("不限速") {
                        Task { await saveLimit(kb: 0) }
                    }
                    .disabled(isSavingLimit || isLoadingLimit)

                    if let limitError {
                        Text(limitError)
                            .zmFont(.caption)
                            .foregroundStyle(.red)
                    }
                } header: {
                    Text("上传限速")
                } footer: {
                    Text(isLoadingLimit ? "正在读取当前限速…" : "只影响这一个种子；保存后立即生效。")
                }

                Section {
                    if let added = date(from: torrent.addedOn) {
                        LabeledContent("添加时间", value: added.formatted(.dateTime.year().month().day().hour().minute()))
                    }
                    if let completed = date(from: torrent.completionOn) {
                        LabeledContent("完成时间", value: completed.formatted(.dateTime.year().month().day().hour().minute()))
                    }
                    if let activity = date(from: torrent.lastActivity) {
                        LabeledContent("最近活动", value: activity.formatted(.dateTime.month().day().hour().minute()))
                    }
                } header: {
                    Text("时间")
                }

                Section {
                    if let tracker = torrent.tracker, !tracker.isEmpty {
                        Text(tracker)
                            .zmFont(.caption2, design: .monospaced)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    if let magnet = torrent.magnet {
                        Button {
                            Pasteboard.copy(magnet)
                            copied = true
                        } label: {
                            Label(copied ? "磁力链接已复制" : "复制磁力链接", systemImage: copied ? "checkmark" : "link")
                        }
                    }
                } header: {
                    Text("链接")
                } footer: {
                    Text("文件列表仍在网页版。")
                }

                Section {
                    Toggle("同时删除磁盘文件", isOn: $deleteFiles)
                    Button(role: .destructive) {
                        showDeleteConfirm = true
                    } label: {
                        HStack {
                            if isDeleting { ProgressView().controlSize(.small) }
                            Text(isDeleting ? "正在删除…" : "删除任务")
                        }
                    }
                    .disabled(isDeleting)
                    if let deleteError {
                        Text(deleteError)
                            .zmFont(.caption)
                            .foregroundStyle(.red)
                    }
                } header: {
                    Text("删除")
                } footer: {
                    Text("删除任务会从 qBittorrent 移除；勾选「同时删除磁盘文件」后不可恢复。")
                }
            }
            .navigationTitle("种子详情")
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
            .task {
                await loadLimit()
            }
            .confirmationDialog(
                "确认删除任务？",
                isPresented: $showDeleteConfirm,
                titleVisibility: .visible
            ) {
                Button(deleteFiles ? "删除任务与文件" : "删除任务", role: .destructive) {
                    Task { await delete() }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text(deleteFiles ? "任务和磁盘文件都会被删除，无法恢复。" : "任务会被移除，磁盘文件保留。")
            }
        }
    }

    private func delete() async {
        if !model.network.isOnline {
            center.enqueueDraft(OfflineDraft(
                serviceID: "qbhive",
                kind: .qbhiveDeleteTorrent,
                title: "删除下载：\(torrent.name)",
                payload: ["hash": torrent.hash, "delete_files": deleteFiles ? "1" : "0"]
            ))
            onDeleted()
            if showsDismiss { dismiss() }
            return
        }
        isDeleting = true
        deleteError = nil
        defer { isDeleting = false }
        do {
            try await client.deleteTorrent(hash: torrent.hash, deleteFiles: deleteFiles)
            onDeleted()
            if showsDismiss { dismiss() }
        } catch {
            deleteError = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }

    private func pathRow(_ title: String, value: String?) -> some View {
        Group {
            if let value, !value.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .zmFont(.caption2)
                        .foregroundStyle(.secondary)
                    Text(value)
                        .zmFont(.caption, design: .monospaced)
                        .textSelection(.enabled)
                }
            } else {
                LabeledContent(title, value: "未提供")
            }
        }
    }

    private func date(from seconds: Int64?) -> Date? {
        guard let seconds, seconds > 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(seconds))
    }

    private func loadLimit() async {
        isLoadingLimit = true
        defer { isLoadingLimit = false }
        do {
            let kb = try await client.uploadLimit(hash: torrent.hash)
            limitText = String(kb)
        } catch {
            limitError = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }

    private func saveLimit(kb override: Int? = nil) async {
        guard !isSavingLimit else { return }
        let kb = max(0, override ?? Int(limitText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0)
        if !model.network.isOnline {
            center.enqueueDraft(OfflineDraft(
                serviceID: "qbhive",
                kind: .qbhiveUploadLimit,
                title: "上传限速 \(kb == 0 ? "不限" : "\(kb) KB/s")：\(torrent.name)",
                payload: ["hash": torrent.hash, "kb": String(kb)]
            ))
            limitText = String(kb)
            return
        }
        isSavingLimit = true
        limitError = nil
        defer { isSavingLimit = false }
        do {
            try await client.setUploadLimit(hash: torrent.hash, kb: max(0, kb))
            limitText = String(max(0, kb))
        } catch {
            limitError = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }
}

// MARK: - 全局限速

private struct QbhiveLimiterView: View {

    @Environment(AppModel.self) private var model

    let store: QbhiveModel

    @State private var enabled = false
    @State private var interval = 300
    @State private var rules: [QbhiveLimitRule] = []
    @State private var isSaving = false
    @State private var message: String?
    @State private var messageIsError = false

    var body: some View {
        Form {
            Section {
                Toggle("启用限速规则", isOn: $enabled)
                Stepper(value: $interval, in: 30...3600, step: 30) {
                    Text("刷新间隔：\(interval) 秒")
                        .zmFont(.caption, monospacedDigit: true)
                }
            } header: {
                Text("全局开关")
            } footer: {
                Text("蜂巢会按间隔把规则里的上传限速应用到匹配的种子；规则为空时不做任何限速。")
            }

            if rules.isEmpty {
                Section {
                    Text("还没有限速规则。可以在网页版添加按名称匹配的规则，或在这里调整已有规则。")
                        .zmFont(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                Section {
                    ForEach($rules) { $rule in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Toggle(isOn: Binding(
                                    get: { rule.enabled ?? true },
                                    set: { $rule.wrappedValue.enabled = $0 }
                                )) {
                                    Text(rule.name.isEmpty ? "未命名规则" : rule.name)
                                        .zmFont(.subheadline)
                                }
                            }
                            if let match = rule.match, !match.isEmpty {
                                Text(match)
                                    .zmFont(.caption2, design: .monospaced)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            HStack {
                                Text("上传限速")
                                    .zmFont(.caption2)
                                    .foregroundStyle(.secondary)
                                TextField("KB/s，0 为不限", text: Binding(
                                    get: { String(rule.uploadLimit ?? 0) },
                                    set: { $rule.wrappedValue.uploadLimit = Int($0.trimmingCharacters(in: .whitespaces)) ?? 0 }
                                ))
                                #if os(iOS)
                                .keyboardType(.numberPad)
                                #endif
                                .zmPlainTextInput()
                                Text("KB/s")
                                    .zmFont(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                } header: {
                    Text("规则")
                }
            }

            if let message {
                Section {
                    Text(message)
                        .zmFont(.caption)
                        .foregroundStyle(messageIsError ? .red : .green)
                }
            }

            if store.isLoadingLimiter && rules.isEmpty {
                Section {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("正在读取配置…")
                            .zmFont(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            } else if let error = store.limiterError, rules.isEmpty {
                Section {
                    Text(error)
                        .zmFont(.caption)
                        .foregroundStyle(.red)
                    Button("重试") {
                        Task { await load() }
                    }
                }
            }
        }
        .navigationTitle("全局限速")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    Task { await save() }
                } label: {
                    if isSaving {
                        ProgressView().controlSize(.small)
                    } else {
                        Text("保存")
                    }
                }
                .disabled(isSaving)
            }
        }
        .task { await load() }
    }

    private func load() async {
        await store.loadLimiter()
        guard let limiter = store.limiter else { return }
        enabled = limiter.enabled ?? false
        interval = limiter.interval ?? 300
        rules = limiter.rules ?? []
    }

    private func save() async {
        isSaving = true
        message = nil
        defer { isSaving = false }
        let config = QbhiveLimiterConfig(
            enabled: enabled,
            interval: max(30, interval),
            rules: rules.map { rule in
                var copy = rule
                copy.uploadLimit = max(0, rule.uploadLimit ?? 0)
                return copy
            }
        )
        if let error = await store.saveLimiter(config, isOffline: !model.network.isOnline) {
            message = error
            messageIsError = true
        } else {
            message = "全局限速已保存"
            messageIsError = false
        }
    }
}
