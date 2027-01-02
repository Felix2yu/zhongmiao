import SwiftUI
import ZhongmiaoCore

struct ChaxinScreen: View {

    @Environment(AppModel.self) private var model

    let service: ServiceDefinition
    let baseURL: URL
    let definition: IntegrationDefinition

    @State private var store: IntegrationSnapshotModel<ChaxinSnapshot>
    @State private var browserTarget: BrowserTarget?
    @State private var showAddRepo = false
    @State private var isWorking = false
    @State private var actionError: String?
    @State private var actionNote: String?
    @State private var pendingDelete: ChaxinRepo?
    @State private var busyRepoIDs: Set<Int64> = []
    @State private var showSettings = false
    @State private var repoQuery = ""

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
            serviceID: "chaxin",
            baseURL: baseURL,
            center: center,
            loader: {
                let client = ChaxinClient(baseURL: baseURL)
                async let repos = client.repos()
                async let notifications = client.notifications()
                return ChaxinSnapshot(
                    repos: try await repos,
                    notifications: try await notifications
                )
            }
        ))
    }

    var body: some View {
        List {
            Section {
                metrics
                    .listRowInsets(EdgeInsets(top: 8, leading: 14, bottom: 8, trailing: 14))
            }

            if !store.center.drafts(for: "chaxin").isEmpty {
                Section {
                    IntegrationOfflineDraftBanner(drafts: store.center.drafts(for: "chaxin")) {
                        Task {
                            await store.center.flushOfflineDrafts()
                            await store.refresh()
                        }
                    }
                } footer: {
                    Text("离线期间的添加、监控开关、删除与重发先存在本机，联网后自动写回茶心。")
                }
            }

            if isWorking {
                Section {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("正在处理…").zmFont(.caption).foregroundStyle(.secondary)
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

            if let error = store.error {
                Section {
                    IntegrationStatusBanner(
                        state: store.center.state(for: "chaxin"),
                        error: error,
                        onConfigure: {},
                        onRetry: { Task { await store.refresh() } },
                        isOffline: !model.network.isOnline
                    )
                    .listRowInsets(EdgeInsets())
                }
            }

            if let notifications = store.snapshot?.notifications, !notifications.isEmpty {
                Section {
                    ForEach(notifications) { notification in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(notification.fullName ?? "仓库")
                                    .zmFont(.caption2)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                if notification.status == "failed" {
                                    CapsuleTag(text: "发送失败", tint: .red)
                                    Button {
                                        Task { await retry(notification) }
                                    } label: {
                                        Text("重发")
                                            .zmFont(.caption2, weight: .medium)
                                    }
                                    .buttonStyle(.plain)
                                    .foregroundStyle(.tint)
                                    .disabled(isWorking)
                                }
                            }
                            HStack(alignment: .firstTextBaseline) {
                                Text(notification.tag ?? "新版本")
                                    .zmFont(.subheadline, weight: .medium)
                                Spacer()
                                if let released = ChaxinDate.display(notification.releasedAt) {
                                    Text(released)
                                        .zmFont(.caption2)
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            if let urlString = notification.releaseUrl, let url = URL(string: urlString) {
                                Button {
                                    browserTarget = BrowserTarget(url: url)
                                } label: {
                                    Label("查看 Release", systemImage: "arrow.up.right.square")
                                        .zmFont(.caption)
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(.tint)
                            }
                        }
                        .padding(.vertical, 1)
                    }
                } header: {
                    Text("版本动态")
                }
            } else {
                Section {
                    EmptyStateView(
                        symbol: "shippingbox",
                        title: "还没有发布动态",
                        message: "察新监控到新的 GitHub Release 后会显示在这里。"
                    )
                    .listRowBackground(Color.clear)
                }
            }

            if let repos = store.snapshot?.repos, !repos.isEmpty {
                let filtered = filteredRepos(repos)
                Section {
                    if filtered.isEmpty {
                        Text("没有匹配的仓库")
                            .zmFont(.caption)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(filtered) { repo in
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(repo.fullName)
                                    .zmFont(.subheadline)
                                    .lineLimit(1)
                                Text(repoSubtitle(repo))
                                    .zmFont(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            if repo.monitored == true {
                                CapsuleTag(text: "监控中", tint: .green)
                            }
                            if busyRepoIDs.contains(repo.id) {
                                ProgressView().controlSize(.mini)
                            } else {
                                Menu {
                                    Button {
                                        Task { await setMonitored(repo, !(repo.monitored == true)) }
                                    } label: {
                                        Label(
                                            repo.monitored == true ? "暂停监控" : "恢复监控",
                                            systemImage: repo.monitored == true ? "pause.circle" : "play.circle"
                                        )
                                    }
                                    Button(role: .destructive) {
                                        pendingDelete = repo
                                    } label: {
                                        Label("删除仓库", systemImage: "trash")
                                    }
                                } label: {
                                    Image(systemName: "ellipsis.circle")
                                        .foregroundStyle(.secondary)
                                }
                                .accessibilityLabel("更多操作")
                            }
                        }
                        .padding(.vertical, 1)
                    }
                } header: {
                    Text("仓库（\(filtered.count)/\(repos.count)）")
                }
            }

            Section {
                NavigationLink {
                    ChaxinNotificationHistoryView(baseURL: baseURL)
                } label: {
                    Label("通知历史", systemImage: "clock.arrow.circlepath")
                }

                NavigationLink {
                    ChaxinBackupView(baseURL: baseURL) {
                        Task { await store.refresh() }
                    }
                } label: {
                    Label("备份与恢复", systemImage: "externaldrive.backup")
                }

                NavigationLink {
                    ServiceScreen(service: service, initialURL: baseURL)
                } label: {
                    Label("仓库管理与监控设置", systemImage: "safari")
                }
            } footer: {
                Text("仓库列表、通知历史、Token、备份恢复与仓库监控都可在原生完成；检查间隔等其余设置仍在网页版。")
            }
        }
        .navigationTitle(service.name)
        .integrationOfflineBanner(model.network.isOnline)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .searchable(text: $repoQuery, prompt: "搜索仓库")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button {
                        showAddRepo = true
                    } label: {
                        Label("添加监控仓库", systemImage: "plus")
                    }

                    Button {
                        Task { await runMonitor() }
                    } label: {
                        Label("立即检查全部仓库", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .disabled(isWorking)

                    Button {
                        showSettings = true
                    } label: {
                        Label("Token 与设置", systemImage: "gearshape")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("更多操作")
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
        .onChange(of: model.network.isOnline) { _, online in
            if online { Task { await store.refresh() } }
        }
        .inAppBrowser($browserTarget)
        .sheet(isPresented: $showAddRepo) {
            ChaxinAddRepoSheet { name in
                await addRepo(name)
            }
        }
        .sheet(isPresented: $showSettings) {
            ChaxinSettingsSheet(baseURL: baseURL)
        }
        .confirmationDialog(
            "删除仓库",
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            ),
            presenting: pendingDelete
        ) { repo in
            Button("删除", role: .destructive) {
                Task { await deleteRepo(repo) }
            }
            Button("取消", role: .cancel) {}
        } message: { repo in
            Text("「\(repo.fullName)」会从察新移除；配置了 GitHub Token 时还会在 GitHub 上取消 star，且不可撤销。")
        }
    }

    private var metrics: some View {
        let repos = store.snapshot?.repos ?? []
        let monitored = repos.filter { $0.monitored == true }.count
        let notifications = store.snapshot?.notifications ?? []
        return HStack(spacing: 10) {
            metric("仓库", value: "\(repos.count)", tint: .accentColor)
            metric("监控中", value: "\(monitored)", tint: .green)
            metric("动态", value: "\(notifications.count)", tint: .orange)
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

    private func filteredRepos(_ repos: [ChaxinRepo]) -> [ChaxinRepo] {
        let keyword = repoQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { return repos }
        return repos.filter { repo in
            repo.fullName.localizedCaseInsensitiveContains(keyword)
                || (repo.description ?? "").localizedCaseInsensitiveContains(keyword)
                || (repo.language ?? "").localizedCaseInsensitiveContains(keyword)
        }
    }

    private func repoSubtitle(_ repo: ChaxinRepo) -> String {
        var parts: [String] = []
        if let language = repo.language, !language.isEmpty { parts.append(language) }
        if let stars = repo.stargazersCount { parts.append("★ \(stars)") }
        if let tag = repo.latestTag, !tag.isEmpty { parts.append(tag) }
        return parts.isEmpty ? "—" : parts.joined(separator: " · ")
    }

    private func addRepo(_ fullName: String) async -> String? {
        let trimmed = fullName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "请输入 owner/repo。" }
        if !model.network.isOnline {
            store.center.enqueueDraft(OfflineDraft(
                serviceID: "chaxin",
                kind: .chaxinAddRepo,
                title: "添加仓库：\(trimmed)",
                payload: ["full_name": trimmed]
            ))
            actionError = nil
            actionNote = "当前离线，已加入待添加队列，联网后自动添加 \(trimmed)"
            return nil
        }
        isWorking = true
        actionError = nil
        actionNote = nil
        defer { isWorking = false }
        do {
            let added = try await ChaxinClient(baseURL: baseURL).addRepo(fullName: trimmed)
            actionNote = "已添加 \(added.fullName)"
            await store.refresh()
            return nil
        } catch {
            let message = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
            actionError = message
            return message
        }
    }

    private func runMonitor() async {
        isWorking = true
        actionError = nil
        actionNote = nil
        defer { isWorking = false }
        do {
            try await ChaxinClient(baseURL: baseURL).runMonitor()
            actionNote = "检查完成"
            await store.refresh()
        } catch {
            actionError = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }

    private func setMonitored(_ repo: ChaxinRepo, _ monitored: Bool) async {
        guard !busyRepoIDs.contains(repo.id) else { return }
        if !model.network.isOnline {
            model.integrations.enqueueDraft(OfflineDraft(
                serviceID: "chaxin",
                kind: .chaxinSetMonitored,
                title: "\(monitored ? "恢复监控" : "暂停监控")：\(repo.fullName)",
                payload: ["id": String(repo.id), "monitored": monitored ? "1" : "0"]
            ))
            actionNote =
                monitored
                ? "已离线保存，联网后恢复监控 \(repo.fullName)"
                : "已离线保存，联网后暂停监控 \(repo.fullName)"
            return
        }
        busyRepoIDs.insert(repo.id)
        actionError = nil
        actionNote = nil
        defer { busyRepoIDs.remove(repo.id) }
        do {
            try await ChaxinClient(baseURL: baseURL).setMonitored(id: repo.id, monitored: monitored)
            actionNote = monitored ? "已恢复监控 \(repo.fullName)" : "已暂停监控 \(repo.fullName)"
            await store.refresh()
        } catch {
            actionError = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }

    private func deleteRepo(_ repo: ChaxinRepo) async {
        guard !busyRepoIDs.contains(repo.id) else { return }
        if !model.network.isOnline {
            model.integrations.enqueueDraft(OfflineDraft(
                serviceID: "chaxin",
                kind: .chaxinDeleteRepo,
                title: "删除仓库：\(repo.fullName)",
                payload: ["id": String(repo.id)]
            ))
            actionNote = "已离线保存，联网后删除 \(repo.fullName)"
            return
        }
        busyRepoIDs.insert(repo.id)
        actionError = nil
        actionNote = nil
        defer { busyRepoIDs.remove(repo.id) }
        do {
            try await ChaxinClient(baseURL: baseURL).deleteRepo(id: repo.id)
            actionNote = "已删除 \(repo.fullName)"
            await store.refresh()
        } catch {
            actionError = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }

    private func retry(_ notification: ChaxinNotification) async {
        if !model.network.isOnline {
            model.integrations.enqueueDraft(OfflineDraft(
                serviceID: "chaxin",
                kind: .chaxinRetryNotification,
                title: "重发通知 #\(notification.id)",
                payload: ["id": String(notification.id)]
            ))
            actionNote = "已离线保存，联网后重发通知"
            return
        }
        isWorking = true
        actionError = nil
        actionNote = nil
        defer { isWorking = false }
        do {
            try await ChaxinClient(baseURL: baseURL).retryNotification(id: notification.id)
            actionNote = "已重新发送"
            await store.refresh()
        } catch {
            actionError = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }
}

/// 添加监控仓库：后端要拿 owner/repo 去 GitHub 查一次，格式错了会直接报错。
private struct ChaxinAddRepoSheet: View {

    @Environment(\.dismiss) private var dismiss

    /// 返回错误文案；nil 表示添加成功。
    let onSubmit: (String) async -> String?

    @State private var name = ""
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

                Section {
                    #if os(iOS)
                    TextField("owner/repo", text: $name)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .zmFont(.body, design: .monospaced)
                        .accessibilityIdentifier("chaxin.repoName")
                    #else
                    TextField("owner/repo", text: $name)
                        .zmFont(.body, design: .monospaced)
                        .accessibilityIdentifier("chaxin.repoName")
                    #endif
                } header: {
                    Text("仓库")
                } footer: {
                    Text("填 GitHub 仓库的 owner/repo，例如 Felix2yu/zhongmiao。服务端需要已配置 GitHub token，否则无法确认仓库信息。")
                }
            }
            .navigationTitle("添加监控仓库")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(submit.isSaving ? "添加中…" : "添加") {
                        let value = name
                        Task {
                            if await submit.run({ await onSubmit(value) }) {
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

// MARK: - 设置

private struct ChaxinSettingsSheet: View {

    @Environment(\.dismiss) private var dismiss

    let baseURL: URL

    @State private var settings: ChaxinPublicSettings?
    @State private var newToken = ""
    @State private var isLoading = false
    @State private var isSaving = false
    @State private var message: String?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if isLoading && settings == nil {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("正在读取…").foregroundStyle(.secondary)
                        }
                    } else if let settings {
                        LabeledContent("GitHub Token", value: settings.githubTokenSet ? "已配置 \(settings.githubTokenHint)" : "未配置")
                        if let interval = settings.pollInterval, !interval.isEmpty {
                            LabeledContent("检查间隔", value: interval)
                        }
                        if let max = settings.maxNotifications {
                            LabeledContent("通知上限", value: max == 0 ? "不限" : "\(max)")
                        }
                        if let notify = settings.notifyURL, !notify.isEmpty {
                            LabeledContent("通知地址", value: notify)
                                .lineLimit(1)
                        }
                        if let first = settings.notifyOnFirstRun {
                            LabeledContent("首次运行通知", value: first ? "开" : "关")
                        }
                        if let stars = settings.monitorNewStars {
                            LabeledContent("监控新 Star", value: stars ? "开" : "关")
                        }
                    }
                } header: {
                    Text("当前状态")
                } footer: {
                    Text("Token 只写不读；保存后会立即向 GitHub 校验。")
                }

                Section {
                    SecureField("粘贴新的 GitHub Token", text: $newToken)
                        .zmPlainTextInput()
                        .zmCredentialAutofill(.password)
                    Button(isSaving ? "保存中…" : "保存 Token") {
                        Task { await save(newToken) }
                    }
                    .disabled(isSaving || newToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if settings?.githubTokenSet == true {
                        Button("清除已保存的 Token", role: .destructive) {
                            Task { await save("") }
                        }
                        .disabled(isSaving)
                    }
                } header: {
                    Text("更新 Token")
                }

                if let message {
                    Section {
                        Text(message).zmFont(.caption).foregroundStyle(.secondary)
                    }
                }
                if let error {
                    Section {
                        Text(error).zmFont(.caption).foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("察新设置")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .task { await load() }
        }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            settings = try await ChaxinClient(baseURL: baseURL).publicSettings()
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }

    private func save(_ token: String) async {
        guard !isSaving else { return }
        isSaving = true
        message = nil
        error = nil
        defer { isSaving = false }
        do {
            let result = try await ChaxinClient(baseURL: baseURL)
                .setGitHubToken(token.trimmingCharacters(in: .whitespacesAndNewlines))
            newToken = ""
            if result.verify?.tokenValid == false {
                error = result.verify?.tokenError ?? "Token 校验失败"
            } else if let username = result.verify?.username {
                message = "Token 有效，GitHub 用户：\(username)"
            } else {
                message = result.githubTokenSet ? "Token 已保存" : "Token 已清除"
            }
            await load()
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }
}

// MARK: - 通知历史

private struct ChaxinNotificationHistoryView: View {

    let baseURL: URL

    private enum StatusFilter: String, CaseIterable, Identifiable {
        case all
        case sent
        case failed

        var id: String { rawValue }
        var title: String {
            switch self {
            case .all: "全部"
            case .sent: "已发送"
            case .failed: "失败"
            }
        }
        var value: String? { self == .all ? nil : rawValue }
    }

    @State private var notifications: [ChaxinNotification] = []
    @State private var filter: StatusFilter = .all
    @State private var isLoading = false
    @State private var error: String?
    @State private var message: String?
    @State private var retryingIDs: Set<Int64> = []

    private var filtered: [ChaxinNotification] {
        notifications
    }

    var body: some View {
        List {
            Section {
                Picker("状态", selection: $filter) {
                    ForEach(StatusFilter.allCases) { item in
                        Text(item.title).tag(item)
                    }
                }
                .pickerStyle(.segmented)
            }

            if let error {
                Section {
                    Text(error)
                        .zmFont(.caption)
                        .foregroundStyle(.red)
                }
            }
            if let message {
                Section {
                    Text(message)
                        .zmFont(.caption)
                        .foregroundStyle(.green)
                }
            }

            if isLoading && filtered.isEmpty {
                Section {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("正在加载通知历史…")
                            .zmFont(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            } else if filtered.isEmpty {
                Section {
                    EmptyStateView(
                        symbol: "bell.slash",
                        title: "没有通知记录",
                        message: "察新发现新版本并推送后，会在这里留下发送结果。"
                    )
                    .listRowBackground(Color.clear)
                }
            } else {
                Section {
                    ForEach(filtered) { notification in
                        notificationRow(notification)
                    }
                } footer: {
                    Text("失败的通知可以重试；已发送的记录只做留档。")
                }
            }
        }
        .navigationTitle("通知历史")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task(id: filter) { await load() }
        .refreshable { await load() }
    }

    private func notificationRow(_ notification: ChaxinNotification) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(notification.fullName ?? "未知仓库")
                    .zmFont(.subheadline, weight: .medium)
                    .lineLimit(1)
                if let tag = notification.tag, !tag.isEmpty {
                    Text(tag)
                        .zmFont(.caption2, monospacedDigit: true)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                statusBadge(notification.status)
            }
            if let body = notification.releaseBody, !body.isEmpty {
                Text(body)
                    .zmFont(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            HStack(spacing: 10) {
                if let sent = ChaxinDate.display(notification.sentAt) {
                    Text("发送于 \(sent)")
                        .zmFont(.caption2)
                        .foregroundStyle(.tertiary)
                } else if let released = ChaxinDate.display(notification.releasedAt) {
                    Text("发布于 \(released)")
                        .zmFont(.caption2)
                        .foregroundStyle(.tertiary)
                }
                Spacer()
                if notification.status == "failed" {
                    Button {
                        Task { await retry(notification) }
                    } label: {
                        if retryingIDs.contains(notification.id) {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("重发")
                                .zmFont(.caption2)
                        }
                    }
                    .buttonStyle(.borderless)
                    .disabled(retryingIDs.contains(notification.id))
                }
            }
            if let error = notification.error, !error.isEmpty {
                Text(error)
                    .zmFont(.caption2)
                    .foregroundStyle(.red)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 2)
    }

    private func statusBadge(_ status: String?) -> some View {
        let title = status == "failed" ? "失败" : (status == "sent" ? "已发送" : "待定")
        let tint: Color = status == "failed" ? .red : (status == "sent" ? .green : .secondary)
        return Text(title)
            .zmFont(.caption2, weight: .medium)
            .foregroundStyle(tint)
    }

    private func load() async {
        isLoading = true
        error = nil
        defer { isLoading = false }
        do {
            notifications = try await ChaxinClient(baseURL: baseURL)
                .notifications(limit: 100, status: filter.value)
            message = nil
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }

    private func retry(_ notification: ChaxinNotification) async {
        retryingIDs.insert(notification.id)
        message = nil
        defer { retryingIDs.remove(notification.id) }
        do {
            try await ChaxinClient(baseURL: baseURL).retryNotification(id: notification.id)
            message = "已重新发送 \(notification.fullName ?? "通知")"
            await load()
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }
}
