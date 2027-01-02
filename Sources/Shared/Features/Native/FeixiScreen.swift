import SwiftUI
import ZhongmiaoCore

/// 飞檄原生看板：检查项状态、心跳记录与暂停/恢复。
struct FeixiScreen: View {

    @Environment(AppModel.self) private var model

    let service: ServiceDefinition
    let baseURL: URL
    let definition: IntegrationDefinition

    @State private var store: IntegrationSnapshotModel<FeixiSnapshot>
    @State private var showCredential = false
    @State private var query = ""
    @State private var filter: StatusFilter = .all

    private enum StatusFilter: String, CaseIterable, Identifiable {
        case all
        case failing
        case healthy
        case paused

        var id: String { rawValue }

        var title: String {
            switch self {
            case .all: "全部"
            case .failing: "异常"
            case .healthy: "正常"
            case .paused: "已暂停"
            }
        }

        func matches(_ check: FeixiCheck) -> Bool {
            switch self {
            case .all: true
            case .failing: check.isFailing
            case .healthy: check.isHealthy
            case .paused: check.isPaused
            }
        }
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
        _store = State(
            initialValue: IntegrationSnapshotModel(
                serviceID: "feixi",
                baseURL: baseURL,
                center: center,
                loader: {
                    let client = FeixiClient(baseURL: baseURL, token: center.credential(for: "feixi")?.token)
                    return FeixiSnapshot(checks: try await client.checks())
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
                        state: store.center.state(for: "feixi"),
                        error: error,
                        onConfigure: { showCredential = true },
                        onRetry: { Task { await store.refresh() } },
                        isOffline: !model.network.isOnline
                    )
                    .listRowInsets(EdgeInsets())
                }
            }

            if !store.center.drafts(for: "feixi").isEmpty {
                Section {
                    IntegrationOfflineDraftBanner(drafts: store.center.drafts(for: "feixi")) {
                        Task {
                            await store.center.flushOfflineDrafts()
                            await store.refresh()
                        }
                    }
                } footer: {
                    Text("离线期间的暂停/恢复先存在本机，联网后自动提交。")
                }
            }

            Section {
                filterBar
                    .listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12))
            }

            checksSection

            Section {
                Text("原生页覆盖检查项看板、心跳记录与暂停/恢复；新建/编辑/删除检查项、通知渠道与项目设置仍在网页版。")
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
        .refreshWhenIntegrationReady(center: store.center, serviceID: "feixi") {
            Task { await store.refresh() }
        }
        .onChange(of: model.network.isOnline) { _, online in
            if online { Task { await store.refresh() } }
        }
        .sheet(isPresented: $showCredential) {
            CredentialSheet(definition: definition, service: service)
        }
    }

    // MARK: - 概要

    private var metricsRow: some View {
        let checks = store.snapshot?.checks ?? []
        let failing = checks.filter(\.isFailing).count
        let healthy = checks.filter(\.isHealthy).count
        let paused = checks.filter(\.isPaused).count
        return HStack(spacing: 10) {
            metric("异常", value: "\(failing)", tint: failing > 0 ? .red : .secondary)
            metric("正常", value: "\(healthy)", tint: .green)
            metric("已暂停", value: "\(paused)", tint: .orange)
            metric("总数", value: "\(checks.count)", tint: .accentColor)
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

    // MARK: - 筛选与搜索

    private var filterBar: some View {
        VStack(spacing: 8) {
            IntegrationSearchField(text: $query, placeholder: "搜索名称、标识或标签")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(StatusFilter.allCases) { item in
                        Button {
                            filter = item
                        } label: {
                            Text(item.title)
                                .zmFont(.caption, weight: filter == item ? .semibold : .regular)
                                .foregroundStyle(filter == item ? Color.accentColor : .secondary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(
                                    filter == item
                                        ? Color.accentColor.opacity(0.14)
                                        : Color.secondary.opacity(0.1),
                                    in: Capsule()
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var checksSection: some View {
        let checks = store.snapshot?.checks ?? []
        let filtered = filteredChecks(checks)
        return Section {
            if store.snapshot == nil, store.isLoading {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在加载检查项…")
                        .zmFont(.caption)
                        .foregroundStyle(.secondary)
                }
            } else if checks.isEmpty {
                EmptyStateView(
                    symbol: "heart.text.square",
                    title: "还没有检查项",
                    message: "飞檄里新建检查项后会在这里显示状态与心跳记录。"
                )
                .listRowBackground(Color.clear)
            } else if filtered.isEmpty {
                Text("没有匹配的检查项")
                    .zmFont(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(filtered) { check in
                    NavigationLink {
                        FeixiCheckDetailScreen(
                            uuid: check.uuid,
                            service: service,
                            baseURL: baseURL,
                            definition: definition,
                            store: store
                        )
                    } label: {
                        checkRow(check)
                    }
                }
            }
        } header: {
            Text("检查项")
        }
    }

    private func checkRow(_ check: FeixiCheck) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: check.statusSymbol)
                .zmFont(.subheadline, weight: .semibold)
                .foregroundStyle(statusColor(check.status))
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(check.name)
                        .zmFont(.subheadline, weight: .medium)
                        .lineLimit(1)
                    if check.flapping == true {
                        CapsuleTag(text: "抖动", systemImage: "waveform.path.ecg", tint: .orange)
                    }
                }
                HStack(spacing: 6) {
                    CapsuleTag(text: check.statusTitle, tint: statusColor(check.status))
                    if let last = check.lastPingDate {
                        Text("上次 \(RelativeTime.short(last))")
                            .zmFont(.caption2)
                            .foregroundStyle(.secondary)
                    } else if let next = check.nextPingDate, !check.isPaused {
                        Text("下次 \(IntegrationDate.display(next))")
                            .zmFont(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Text("\(check.nPings) 次")
                        .zmFont(.caption2, monospacedDigit: true)
                        .foregroundStyle(.tertiary)
                }
                if !check.tagsList.isEmpty {
                    Text(check.tagsList.map { "#\($0)" }.joined(separator: " "))
                        .zmFont(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
        }
        .padding(.vertical, 1)
    }

    private func filteredChecks(_ checks: [FeixiCheck]) -> [FeixiCheck] {
        let keyword = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return checks.filter { check in
            guard filter.matches(check) else { return false }
            guard !keyword.isEmpty else { return true }
            return check.name.localizedCaseInsensitiveContains(keyword)
                || check.slug.localizedCaseInsensitiveContains(keyword)
                || check.tags.localizedCaseInsensitiveContains(keyword)
                || check.desc.localizedCaseInsensitiveContains(keyword)
        }
    }

    private func statusColor(_ status: String) -> Color {
        switch status {
        case "up": .green
        case "grace", "new": .orange
        case "down": .red
        case "paused": .secondary
        case "started": .blue
        default: .secondary
        }
    }
}

// MARK: - 检查项详情

private struct FeixiCheckDetailScreen: View {

    @Environment(AppModel.self) private var model

    let uuid: String
    let service: ServiceDefinition
    let baseURL: URL
    let definition: IntegrationDefinition
    let store: IntegrationSnapshotModel<FeixiSnapshot>

    @State private var pings: [FeixiPing] = []
    @State private var flips: [FeixiFlip] = []
    @State private var isLoadingHistory = false
    @State private var historyError: String?
    @State private var isWorking = false
    @State private var actionError: String?
    @State private var actionNote: String?

    private var check: FeixiCheck? {
        store.snapshot?.checks.first { $0.uuid == uuid }
    }

    private var client: FeixiClient {
        FeixiClient(baseURL: baseURL, token: store.center.credential(for: "feixi")?.token)
    }

    var body: some View {
        List {
            if let check {
                headerSection(check)
                actionSection(check)
                infoSection(check)
                historySection
            } else if let error = store.error {
                Section {
                    IntegrationStatusBanner(
                        state: store.center.state(for: "feixi"),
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
        }
        .navigationTitle(check?.name ?? "检查项")
        #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
        #endif
        .refreshable {
            await store.refresh()
            await loadHistory()
        }
        .task {
            await loadHistory()
        }
    }

    // MARK: - 分区

    private func headerSection(_ check: FeixiCheck) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Image(systemName: check.statusSymbol)
                        .zmFont(.title3, weight: .semibold)
                        .foregroundStyle(statusColor(check.status))
                    Text(check.statusTitle)
                        .zmFont(.title3, weight: .semibold)
                        .foregroundStyle(statusColor(check.status))
                    if check.flapping == true {
                        CapsuleTag(text: "抖动中", systemImage: "waveform.path.ecg", tint: .orange)
                    }
                    Spacer()
                }
                if !check.desc.isEmpty {
                    Text(check.desc)
                        .zmFont(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !check.tagsList.isEmpty {
                    Text(check.tagsList.map { "#\($0)" }.joined(separator: " "))
                        .zmFont(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func actionSection(_ check: FeixiCheck) -> some View {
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
                Task { await togglePause(check) }
            } label: {
                HStack {
                    if isWorking { ProgressView().controlSize(.small) }
                    Label(
                        check.isPaused ? "恢复监控" : "暂停监控",
                        systemImage: check.isPaused ? "play.circle" : "pause.circle"
                    )
                }
            }
            .disabled(isWorking)
        } footer: {
            Text(
                check.isPaused
                    ? "恢复后按原有周期继续检查；下一次到期时间由飞檄重新计算。"
                    : "暂停期间不再累计宽限期，也不会触发通知；可随时恢复。"
            )
        }
    }

    private func infoSection(_ check: FeixiCheck) -> some View {
        Section {
            infoRow("标识", check.slug)
            infoRow("监控周期", check.scheduleDescription)
            infoRow("宽限期", IntegrationDuration.compact(check.grace))
            infoRow("最近心跳", check.lastPingDate.map { IntegrationDate.display($0) } ?? "—")
            infoRow("下次心跳", check.nextPingDate.map { IntegrationDate.display($0) } ?? "—")
            infoRow("心跳次数", "\(check.nPings)")
            infoRow(
                "最近耗时",
                check.lastDuration.map { "\(IntegrationDuration.compact($0))（\($0) 秒）" } ?? "—"
            )
            infoRow(
                "失败计数",
                "\(check.failureCount ?? 0) / 容忍 \(check.failureTolerance ?? 0)"
            )
            infoRow(
                "通知通道",
                check.channelList.isEmpty ? "未配置" : check.channelList.joined(separator: "、")
            )
            if let manualResume = check.manualResume, manualResume {
                infoRow("恢复方式", "需手动恢复")
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("心跳地址")
                    .zmFont(.caption)
                    .foregroundStyle(.secondary)
                Text(check.pingUrl)
                    .zmFont(.caption, design: .monospaced)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 2)
        } header: {
            Text("配置")
        }
    }

    private var historySection: some View {
        Group {
            Section {
                if isLoadingHistory {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("正在读取心跳记录…")
                            .zmFont(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else if let historyError {
                    Text(historyError)
                        .zmFont(.caption)
                        .foregroundStyle(.red)
                } else if pings.isEmpty {
                    Text("暂无心跳记录")
                        .zmFont(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(pings.prefix(20)) { ping in
                        pingRow(ping)
                    }
                }
            } header: {
                Text("最近心跳")
            }

            Section {
                if isLoadingHistory {
                    Text("正在读取状态翻转…")
                        .zmFont(.caption)
                        .foregroundStyle(.secondary)
                } else if flips.isEmpty {
                    Text("近 7 天没有状态翻转")
                        .zmFont(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(flips.prefix(30)) { flip in
                        flipRow(flip)
                    }
                }
            } header: {
                Text("状态翻转（近 7 天）")
            }
        }
    }

    // MARK: - 行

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

    private func pingRow(_ ping: FeixiPing) -> some View {
        HStack(spacing: 8) {
            CapsuleTag(
                text: ping.typeTitle,
                tint: ping.type == "failure" ? .red : (ping.type == "start" ? .blue : .green)
            )
            VStack(alignment: .leading, spacing: 1) {
                if let date = IntegrationDate.parse(ping.date) {
                    Text(IntegrationDate.display(date))
                        .zmFont(.caption)
                }
                Text("#\(ping.n)\(ping.method.map { " · \($0)" } ?? "")")
                    .zmFont(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if let duration = ping.duration {
                Text(String(format: "%.2f 秒", duration))
                    .zmFont(.caption2, monospacedDigit: true)
                    .foregroundStyle(.secondary)
            }
            if let exit = ping.exitStatus {
                Text("exit \(exit)")
                    .zmFont(.caption2, monospacedDigit: true)
                    .foregroundStyle(exit == 0 ? Color.secondary : Color.red)
            }
        }
        .padding(.vertical, 1)
    }

    private func flipRow(_ flip: FeixiFlip) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Image(systemName: flip.isUp ? "arrow.up.circle.fill" : "arrow.down.circle.fill")
                    .zmFont(.caption)
                    .foregroundStyle(flip.isUp ? .green : .red)
                Text("\(FeixiCheck.statusTitle(for: flip.oldStatus)) → \(FeixiCheck.statusTitle(for: flip.newStatus))")
                    .zmFont(.subheadline)
                Spacer()
                if let date = flip.date {
                    Text(IntegrationDate.display(date))
                        .zmFont(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            if let reason = flip.reasonTitle {
                Text("原因：\(reason)")
                    .zmFont(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 1)
    }

    // MARK: - 动作

    private func loadHistory() async {
        guard !isLoadingHistory else { return }
        isLoadingHistory = true
        historyError = nil
        do {
            async let fetchedPings = client.pings(uuid: uuid)
            async let fetchedFlips = client.flips(uuid: uuid)
            pings = try await fetchedPings
            flips = try await fetchedFlips
        } catch {
            historyError = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
        isLoadingHistory = false
    }

    private func togglePause(_ check: FeixiCheck) async {
        guard !isWorking else { return }
        if !model.network.isOnline {
            store.center.enqueueDraft(OfflineDraft(
                serviceID: "feixi",
                kind: check.isPaused ? .feixiResume : .feixiPause,
                title: "\(check.isPaused ? "恢复" : "暂停")监控：\(check.name)",
                payload: ["uuid": check.uuid]
            ))
            actionNote =
                check.isPaused ? "已离线保存，联网后恢复监控" : "已离线保存，联网后暂停监控"
            return
        }
        isWorking = true
        actionError = nil
        actionNote = nil
        do {
            _ =
                check.isPaused
                ? try await client.resume(uuid: check.uuid)
                : try await client.pause(uuid: check.uuid)
            actionNote = check.isPaused ? "已恢复监控" : "已暂停监控"
            await store.refresh()
        } catch {
            actionError = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
        isWorking = false
    }

    private func statusColor(_ status: String) -> Color {
        switch status {
        case "up": .green
        case "grace", "new": .orange
        case "down": .red
        case "paused": .secondary
        case "started": .blue
        default: .secondary
        }
    }
}

extension FeixiCheck {
    fileprivate static func statusTitle(for raw: String) -> String {
        switch raw {
        case "up": "正常"
        case "grace": "宽限期"
        case "down": "异常"
        case "paused": "已暂停"
        case "new": "待首次心跳"
        case "started": "运行中"
        default: raw
        }
    }
}
