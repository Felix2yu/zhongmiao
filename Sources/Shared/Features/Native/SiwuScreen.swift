import SwiftUI
import ZhongmiaoCore

/// 司寤原生看板：统计、监控源、条目浏览、运行记录与手动运行。
struct SiwuScreen: View {

    @Environment(AppModel.self) private var model

    let service: ServiceDefinition
    let baseURL: URL
    let definition: IntegrationDefinition

    @State private var store: IntegrationSnapshotModel<SiwuSnapshot>
    @State private var showCredential = false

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
                serviceID: "siwu",
                baseURL: baseURL,
                center: center,
                loader: {
                    let client = SiwuClient(
                        baseURL: baseURL,
                        cookie: center.credential(for: "siwu")?.cookieHeader
                    )
                    async let stats = client.stats()
                    async let sources = client.sources()
                    async let runs = client.runs(limit: 15)
                    async let notifications = client.notifications(limit: 20)
                    return SiwuSnapshot(
                        stats: try await stats,
                        sources: try await sources,
                        runs: try await runs,
                        notifications: try? await notifications
                    )
                }
            ))
    }

    var body: some View {
        List {
            Section {
                metricsRow
                    .listRowInsets(EdgeInsets(top: 8, leading: 14, bottom: 8, trailing: 14))
            }

            if let error = store.error {
                Section {
                    IntegrationStatusBanner(
                        state: store.center.state(for: "siwu"),
                        error: error,
                        onConfigure: { showCredential = true },
                        onRetry: { Task { await store.refresh() } },
                        isOffline: !model.network.isOnline
                    )
                    .listRowInsets(EdgeInsets())
                }
            }

            if !store.center.drafts(for: "siwu").isEmpty {
                Section {
                    IntegrationOfflineDraftBanner(drafts: store.center.drafts(for: "siwu")) {
                        Task {
                            await store.center.flushOfflineDrafts()
                            await store.refresh()
                        }
                    }
                } footer: {
                    Text("离线期间的运行与删除先存在本机，联网后自动提交。")
                }
            }

            sourcesSection
            runsSection
            notificationsSection

            Section {
                Text("原生页覆盖统计、源与条目浏览、运行记录及手动运行/删除条目；新建与编辑源、抽取规则、探针、通知目标和备份仍在网页版。")
                    .zmFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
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
        .refreshWhenIntegrationReady(center: store.center, serviceID: "siwu") {
            Task { await store.refresh() }
        }
        .onChange(of: model.network.isOnline) { _, online in
            if online { Task { await store.refresh() } }
        }
        .sheet(isPresented: $showCredential) {
            CredentialSheet(definition: definition, service: service)
        }
    }

    // MARK: - 概览

    private var metricsRow: some View {
        let stats = store.snapshot?.stats
        return HStack(spacing: 10) {
            metric(
                "监控源",
                value: stats.map { "\($0.enabled)/\($0.sources)" } ?? "—",
                tint: .accentColor
            )
            metric("条目", value: stats.map { "\($0.entries)" } ?? "—", tint: .blue)
            metric("今日新增", value: stats.map { "\($0.newToday)" } ?? "—", tint: .green)
            metric(
                "24h 错误",
                value: stats.map { "\($0.errors24h)" } ?? "—",
                tint: (stats?.errors24h ?? 0) > 0 ? .red : .secondary
            )
        }
    }

    private func metric(_ title: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .zmFont(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(value)
                .zmFont(.title3, weight: .semibold, monospacedDigit: true)
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: - 监控源

    @ViewBuilder
    private var sourcesSection: some View {
        let sources = store.snapshot?.sources ?? []
        Section {
            if store.snapshot == nil, store.isLoading {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在加载监控源…")
                        .zmFont(.caption)
                        .foregroundStyle(.secondary)
                }
            } else if sources.isEmpty {
                EmptyStateView(
                    symbol: "dot.radiowaves.left.and.right",
                    title: "还没有监控源",
                    message: "在司寤网页版新建监控源后，这里会显示调度状态与条目。"
                )
                .listRowBackground(Color.clear)
            } else {
                ForEach(sources) { source in
                    NavigationLink {
                        SiwuSourceDetailScreen(
                            sourceID: source.id,
                            service: service,
                            baseURL: baseURL,
                            definition: definition,
                            store: store
                        )
                    } label: {
                        sourceRow(source)
                    }
                }
            }
        } header: {
            Text("监控源")
        } footer: {
            if let stats = store.snapshot?.stats, let next = stats.nextRunDate {
                Text(
                    "共 \(stats.sources) 个源（\(stats.enabled) 个启用），\(stats.targets) 个通知目标；下一次定时运行 \(IntegrationDate.display(next))。"
                )
            }
        }
    }

    private func sourceRow(_ source: SiwuSource) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: source.kindSymbol)
                .zmFont(.subheadline)
                .foregroundStyle(.tint)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(source.name)
                        .zmFont(.subheadline, weight: .medium)
                        .lineLimit(1)
                    CapsuleTag(
                        text: source.enabled ? "启用" : "停用",
                        tint: source.enabled ? .green : .secondary
                    )
                    if source.failures > 0 {
                        CapsuleTag(text: "失败 \(source.failures)", tint: .red)
                    }
                }
                Text("\(source.kindTitle) · \(source.engineTitle) · \(source.scheduleText)")
                    .zmFont(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text("\(source.entryCount) 条")
                        .zmFont(.caption2, monospacedDigit: true)
                        .foregroundStyle(.secondary)
                    if let last = source.lastRunDate {
                        Text("· 上次 \(RelativeTime.short(last))")
                            .zmFont(.caption2)
                            .foregroundStyle(.tertiary)
                    } else {
                        Text("· 尚未运行")
                            .zmFont(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    Spacer(minLength: 0)
                    Text(source.host)
                        .zmFont(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
        }
        .padding(.vertical, 1)
    }

    // MARK: - 运行记录

    @ViewBuilder
    private var notificationsSection: some View {
        let rows = store.snapshot?.notifications ?? []
        Section {
            if rows.isEmpty {
                Text(store.snapshot == nil ? "正在加载投递记录…" : "还没有通知投递记录")
                    .zmFont(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(rows.prefix(8)) { delivery in
                    notifyRow(delivery)
                }
            }
        } header: {
            Text("投递记录 · 最近 8 条")
        } footer: {
            Text("每次实际发送通知（含系统汇总与逐条内容）都会留痕；服务器保留最近 500 条。")
        }
    }

    private func notifyRow(_ delivery: SiwuNotifyDelivery) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            CapsuleTag(
                text: delivery.statusTitle,
                tint: delivery.status == "ok" ? .green : .red
            )
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(delivery.kindTitle)
                        .zmFont(.subheadline, weight: .medium)
                    Spacer(minLength: 0)
                    if let date = delivery.createdDate {
                        Text(RelativeTime.short(date))
                            .zmFont(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
                Text(delivery.title.isEmpty ? "（无标题）" : delivery.title)
                    .zmFont(.caption, monospacedDigit: true)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                if !delivery.error.isEmpty {
                    Text(delivery.error)
                        .zmFont(.caption2)
                        .foregroundStyle(.red)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.vertical, 1)
    }

    @ViewBuilder
    private var runsSection: some View {
        let runs = store.snapshot?.runs ?? []
        Section {
            if runs.isEmpty {
                Text(store.snapshot == nil ? "正在加载运行记录…" : "还没有运行记录")
                    .zmFont(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(runs.prefix(10)) { run in
                    runRow(run)
                }
            }
        } header: {
            Text("最近运行")
        } footer: {
            Text("最近 10 次运行；更早的记录可在网页版的运行日志里查看。")
        }
    }

    private func runRow(_ run: SiwuRun) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                CapsuleTag(text: run.statusTitle, tint: runStatusTint(run.status))
                Text(sourceName(for: run.sourceID))
                    .zmFont(.subheadline)
                    .lineLimit(1)
                Spacer()
                if let started = run.startedDate {
                    Text(RelativeTime.short(started))
                        .zmFont(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            HStack(spacing: 6) {
                Text(run.triggerTitle)
                    .zmFont(.caption2)
                    .foregroundStyle(.secondary)
                Text("发现 \(run.itemsFound) · 新增 \(run.itemsNew) · 更新 \(run.itemsUpdated)")
                    .zmFont(.caption2, monospacedDigit: true)
                    .foregroundStyle(.secondary)
                Spacer()
                if run.durationMS > 0 {
                    Text(String(format: "%.1f 秒", Double(run.durationMS) / 1000))
                        .zmFont(.caption2, monospacedDigit: true)
                        .foregroundStyle(.tertiary)
                }
            }
            if !run.error.isEmpty {
                Text(run.error)
                    .zmFont(.caption2)
                    .foregroundStyle(.red)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 1)
    }

    private func runStatusTint(_ status: String) -> Color {
        switch status {
        case "ok": .green
        case "empty": .teal
        case "error": .red
        case "running": .blue
        default: .secondary
        }
    }

    private func sourceName(for id: Int64) -> String {
        store.snapshot?.sources.first { $0.id == id }?.name ?? "源 #\(id)"
    }
}

// MARK: - 源详情

private struct SiwuSourceDetailScreen: View {

    @Environment(AppModel.self) private var model

    let sourceID: Int64
    let service: ServiceDefinition
    let baseURL: URL
    let definition: IntegrationDefinition
    let store: IntegrationSnapshotModel<SiwuSnapshot>

    @State private var entries: [SiwuEntry] = []
    @State private var total = 0
    @State private var isLoadingEntries = false
    @State private var entriesError: String?
    @State private var isRunning = false
    @State private var actionError: String?
    @State private var actionNote: String?
    @State private var browserTarget: BrowserTarget?
    @State private var pendingDelete: SiwuEntry?

    private var source: SiwuSource? {
        store.snapshot?.sources.first { $0.id == sourceID }
    }

    private var client: SiwuClient {
        SiwuClient(
            baseURL: baseURL,
            cookie: store.center.credential(for: "siwu")?.cookieHeader
        )
    }

    var body: some View {
        List {
            if let source {
                headerSection(source)
                actionSection(source)
                feedSection(source)
            } else if let error = store.error {
                Section {
                    IntegrationStatusBanner(
                        state: store.center.state(for: "siwu"),
                        error: error,
                        onConfigure: {},
                        onRetry: { Task { await store.refresh() } },
                        isOffline: !model.network.isOnline
                    )
                    .listRowInsets(EdgeInsets())
                }
            } else {
                Section {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("正在加载…")
                            .zmFont(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            entriesSection
        }
        .navigationTitle(source?.name ?? "监控源")
        #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
        #endif
        .refreshable {
            await store.refresh()
            await loadEntries()
        }
        .task {
            if entries.isEmpty { await loadEntries() }
        }
        .inAppBrowser($browserTarget)
        .confirmationDialog(
            "删除这条条目？",
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("删除", role: .destructive) {
                if let entry = pendingDelete {
                    pendingDelete = nil
                    Task { await deleteEntry(entry) }
                }
            }
            Button("取消", role: .cancel) {
                pendingDelete = nil
            }
        } message: {
            Text("删除后它不会再出现在该源的条目与订阅输出里。")
        }
    }

    // MARK: - 源信息

    private func headerSection(_ source: SiwuSource) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Image(systemName: source.kindSymbol)
                        .zmFont(.title3)
                        .foregroundStyle(.tint)
                    Text(source.name)
                        .zmFont(.title3, weight: .semibold)
                    CapsuleTag(
                        text: source.enabled ? "启用" : "停用",
                        tint: source.enabled ? .green : .secondary
                    )
                    if source.failures > 0 {
                        CapsuleTag(text: "连续失败 \(source.failures)", tint: .red)
                    }
                }
                Text(source.url)
                    .zmFont(.caption, design: .monospaced)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .lineLimit(2)
            }
            .padding(.vertical, 2)

            infoRow("标识", source.slug)
            infoRow("类型", "\(source.kindTitle) · \(source.engineTitle)")
            infoRow("调度", source.scheduleText)
            infoRow("条目数", "\(source.entryCount)")
            infoRow("上次运行", source.lastRunDate.map { IntegrationDate.display($0) } ?? "尚未运行")
            infoRow("上次结果", lastRunSummary)
        } header: {
            Text("源信息")
        }
    }

    private var lastRunSummary: String {
        guard let run = store.snapshot?.runs.first(where: { $0.sourceID == sourceID }) else {
            return "—"
        }
        return "\(run.statusTitle) · 发现 \(run.itemsFound) · 新增 \(run.itemsNew)"
    }

    private func actionSection(_ source: SiwuSource) -> some View {
        Section {
            if let actionError {
                Text(actionError)
                    .zmFont(.caption)
                    .foregroundStyle(.red)
            } else if let actionNote {
                Text(actionNote)
                    .zmFont(.caption)
                    .foregroundStyle(.secondary)
            }

            Button {
                Task { await runSource(source) }
            } label: {
                HStack(spacing: 8) {
                    if isRunning {
                        ProgressView().controlSize(.small)
                        Text("正在运行…")
                    } else {
                        Label("立即运行", systemImage: "play.circle")
                    }
                }
            }
            .disabled(isRunning)
        } header: {
            Text("操作")
        } footer: {
            Text("手动运行会抓取一次并把新条目写入该源；运行可能需要数秒到一分钟。")
        }
    }

    private func feedSection(_ source: SiwuSource) -> some View {
        Section {
            feedRow("RSS", source.feedRss)
            feedRow("Atom", source.feedAtom)
            feedRow("JSON Feed", source.feedJson)
        } header: {
            Text("订阅地址")
        } footer: {
            Text("订阅地址由司寤拼接；若服务端配置了订阅令牌，地址里会自带访问参数。")
        }
    }

    private func feedRow(_ title: String, _ link: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .zmFont(.caption)
                .foregroundStyle(.secondary)
            Text(link)
                .zmFont(.caption2, design: .monospaced)
                .textSelection(.enabled)
                .lineLimit(2)
        }
        .padding(.vertical, 1)
    }

    // MARK: - 条目

    @ViewBuilder
    private var entriesSection: some View {
        Section {
            if isLoadingEntries {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在加载条目…")
                        .zmFont(.caption)
                        .foregroundStyle(.secondary)
                }
            } else if let entriesError {
                Text(entriesError)
                    .zmFont(.caption)
                    .foregroundStyle(.red)
            } else if entries.isEmpty {
                Text("这个源还没有条目")
                    .zmFont(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(entries) { entry in
                    entryRow(entry)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                pendingDelete = entry
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                        .contextMenu {
                            if let url = URL(string: entry.link) {
                                Button {
                                    browserTarget = BrowserTarget(url: url)
                                } label: {
                                    Label("打开链接", systemImage: "safari")
                                }
                            }
                            Button(role: .destructive) {
                                pendingDelete = entry
                            } label: {
                                Label("删除条目", systemImage: "trash")
                            }
                        }
                }
            }
        } header: {
            HStack {
                Text("最近条目")
                Spacer()
                if total > 0 {
                    Text("共 \(total) 条")
                        .zmFont(.caption2, monospacedDigit: true)
                        .foregroundStyle(.tertiary)
                }
            }
        } footer: {
            Text("最多展示最近 50 条；点击条目在应用内打开原链接，左滑或长按可删除。完整历史与正文抽取仍在网页版。")
        }
    }

    private func entryRow(_ entry: SiwuEntry) -> some View {
        Button {
            if let url = URL(string: entry.link) {
                browserTarget = BrowserTarget(url: url)
            }
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.title.isEmpty ? "（无标题）" : entry.title)
                    .zmFont(.subheadline, weight: .medium)
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if !entry.summary.isEmpty {
                    Text(entry.summary)
                        .zmFont(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                HStack(spacing: 6) {
                    if let published = entry.publishedDate {
                        Text(IntegrationDate.display(published))
                            .zmFont(.caption2, monospacedDigit: true)
                            .foregroundStyle(.tertiary)
                    }
                    if !entry.linkHost.isEmpty {
                        Text(entry.linkHost)
                            .zmFont(.caption2)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if !entry.category.isEmpty {
                        Text(entry.category)
                            .zmFont(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            .padding(.vertical, 1)
        }
        .buttonStyle(.plain)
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

    // MARK: - 动作

    private func loadEntries() async {
        guard !isLoadingEntries else { return }
        isLoadingEntries = true
        entriesError = nil
        do {
            let page = try await client.entries(sourceID: sourceID, limit: 50)
            entries = page.items
            total = page.total
        } catch {
            entriesError = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
        isLoadingEntries = false
    }

    private func runSource(_ source: SiwuSource) async {
        guard !isRunning else { return }
        if !model.network.isOnline {
            store.center.enqueueDraft(OfflineDraft(
                serviceID: "siwu",
                kind: .siwuRunSource,
                title: "运行监控源：\(source.name)",
                payload: ["id": String(source.id)]
            ))
            actionNote = "已离线保存，联网后自动运行"
            return
        }
        isRunning = true
        actionError = nil
        actionNote = nil
        defer { isRunning = false }
        do {
            let result = try await client.runSource(id: source.id)
            if let error = result.error, !error.isEmpty {
                actionError = "运行失败：\(error)"
            } else {
                actionNote =
                    "运行完成：发现 \(result.items ?? 0) 条，新增 \(result.run?.itemsNew ?? 0) 条，更新 \(result.updated ?? 0) 条"
            }
            await store.refresh()
            await loadEntries()
        } catch {
            actionError = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }

    private func deleteEntry(_ entry: SiwuEntry) async {
        actionError = nil
        actionNote = nil
        if !model.network.isOnline {
            store.center.enqueueDraft(OfflineDraft(
                serviceID: "siwu",
                kind: .siwuDeleteEntry,
                title: "删除条目：\(entry.title)",
                payload: ["id": String(entry.id)]
            ))
            entries.removeAll { $0.id == entry.id }
            total = max(total - 1, 0)
            actionNote = "已离线保存，联网后删除条目「\(entry.title)」"
            return
        }
        do {
            try await client.deleteEntry(id: entry.id)
            entries.removeAll { $0.id == entry.id }
            total = max(total - 1, 0)
            actionNote = "已删除条目「\(entry.title)」"
            await store.refresh()
        } catch {
            actionError = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }
}
