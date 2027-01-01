import SwiftUI
import ZhongmiaoCore

/// 蜂巢：RSS 规则管理与文件管理（批量重命名预览/应用、审计回退）。
struct QbhiveToolsView: View {

    let baseURL: URL
    let token: String
    let torrents: [QbhiveTorrent]
    let onChanged: () -> Void

    @State private var config = QbhiveRSSConfig()
    @State private var isLoadingConfig = true
    @State private var audit: QbhiveFileAuditPage?
    @State private var isLoadingAudit = true
    @State private var error: String?
    @State private var status: String?

    @State private var renameHash: String?
    @State private var template = ""
    @State private var renamePlan: QbhiveBatchRenamePlan?
    @State private var isRenaming = false
    @State private var rollbackTarget: QbhiveFileAuditEntry?

    @State private var editingFeedID: String?
    @State private var editingRule: QbhiveRSSRule?
    @State private var showRuleEditor = false
    @State private var deleteRuleTarget: (feedID: String, ruleID: String, name: String)?
    @State private var resetFeedID: String?

    private let client: QbhiveClient

    init(
        baseURL: URL,
        token: String,
        torrents: [QbhiveTorrent],
        onChanged: @escaping () -> Void
    ) {
        self.baseURL = baseURL
        self.token = token
        self.torrents = torrents
        self.onChanged = onChanged
        self.client = QbhiveClient(baseURL: baseURL, token: token)
    }

    var body: some View {
        List {
            if let error {
                Section {
                    Text(error).zmFont(.caption).foregroundStyle(.red)
                }
            }
            if let status {
                Section {
                    Text(status).zmFont(.caption).foregroundStyle(.green)
                }
            }

            // MARK: RSS 规则
            Section {
                if isLoadingConfig {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("正在加载 RSS 规则…").zmFont(.caption).foregroundStyle(.secondary)
                    }
                } else if let feeds = config.feeds, !feeds.isEmpty {
                    ForEach(feeds) { feed in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(feed.name ?? feed.id ?? "订阅源")
                                    .zmFont(.subheadline, weight: .medium)
                                Spacer()
                                if feed.enabled == true {
                                    CapsuleTag(text: "启用", tint: .green)
                                }
                            }
                            ForEach(feed.rules ?? []) { rule in
                                HStack(spacing: 6) {
                                    Button {
                                        toggleRule(feedID: feed.identity, ruleID: rule.identity)
                                    } label: {
                                        Image(systemName: rule.enabled == true ? "checkmark.square.fill" : "square")
                                            .foregroundStyle(.blue)
                                    }
                                    .buttonStyle(.plain)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(rule.name ?? "未命名规则")
                                            .zmFont(.caption, weight: .medium)
                                        Text("\(rule.mode ?? "keyword")：\(rule.include ?? "—")")
                                            .zmFont(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    Button {
                                        editingFeedID = feed.identity
                                        editingRule = rule
                                        showRuleEditor = true
                                    } label: {
                                        Image(systemName: "pencil")
                                    }
                                    .buttonStyle(.borderless)
                                    .accessibilityLabel("编辑规则")
                                }
                                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                    Button(role: .destructive) {
                                        deleteRuleTarget = (feed.identity, rule.identity, rule.name ?? "未命名规则")
                                    } label: {
                                        Label("删除", systemImage: "trash")
                                    }
                                }
                            }
                            HStack(spacing: 8) {
                                Button {
                                    editingFeedID = feed.identity
                                    editingRule = nil
                                    showRuleEditor = true
                                } label: {
                                    Label("新建规则", systemImage: "plus")
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                Button("重置已见") {
                                    resetFeedID = feed.identity
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                } else {
                    Text("还没有订阅源。").zmFont(.caption).foregroundStyle(.secondary)
                }

                Button {
                    Task { await forceFetch() }
                } label: {
                    Label("立即拉取 RSS", systemImage: "arrow.triangle.2.circlepath")
                }
            } header: {
                Text("RSS 规则")
            } footer: {
                Text("规则修改通过 ?only=rss 局部保存，不影响其他配置；重置已见会让规则重新评估历史条目。")
            }

            // MARK: 批量重命名
            Section {
                Picker("种子", selection: $renameHash) {
                    Text("选择种子").tag(nil as String?)
                    ForEach(torrents) { tor in
                        Text(tor.name).tag(tor.hash as String?)
                    }
                }
                TextField("重命名模板", text: $template)
                    .zmPlainTextInput()
                HStack(spacing: 8) {
                    Button("预览") {
                        Task { await previewRename() }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(isRenaming || renameHash == nil || template.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    if let plan = renamePlan {
                        Button("应用 \(plan.plan?.count ?? 0) 项") {
                            Task { await applyRename() }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(isRenaming)
                    }
                }
                if isRenaming {
                    ProgressView().controlSize(.small)
                }
                if let plan = renamePlan {
                    ForEach(plan.plan ?? []) { item in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.old).zmFont(.caption2).foregroundStyle(.secondary)
                                .lineLimit(1)
                            Text("→ \(item.new)").zmFont(.caption2, design: .monospaced)
                                .lineLimit(1)
                        }
                    }
                }
            } header: {
                Text("批量重命名")
            } footer: {
                Text("先预览文件名变化再提交；所有重命名都会写入审计日志，可回退。")
            }

            // MARK: 审计日志
            Section {
                if isLoadingAudit {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("正在加载审计日志…").zmFont(.caption).foregroundStyle(.secondary)
                    }
                } else if let entries = audit?.entries, !entries.isEmpty {
                    ForEach(entries) { entry in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(entry.torrent ?? entry.hash ?? "任务")
                                    .zmFont(.caption, weight: .medium)
                                    .lineLimit(1)
                                Spacer()
                                if let status = entry.status {
                                    CapsuleTag(text: status, tint: .blue)
                                }
                            }
                            Text("\(entry.old ?? "") → \(entry.new ?? "")")
                                .zmFont(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            if entry.status == "ok" || entry.status == "applied" {
                                Button("回退") {
                                    rollbackTarget = entry
                                }
                                .buttonStyle(.borderless)
                                .controlSize(.small)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                } else {
                    Text("暂无文件管理审计记录。").zmFont(.caption).foregroundStyle(.secondary)
                }
            } header: {
                Text("文件管理审计")
            }
        }
        .navigationTitle("文件管理与 RSS")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task { await load() }
        .sheet(isPresented: $showRuleEditor) {
            QbhiveRSSRuleEditor(
                rule: editingRule,
                onSave: { rule in
                    await saveRule(feedID: editingFeedID ?? "", rule: rule)
                    showRuleEditor = false
                }
            )
        }
        .confirmationDialog(
            "确认删除规则「\(deleteRuleTarget?.name ?? "")」？",
            isPresented: Binding(
                get: { deleteRuleTarget != nil },
                set: { if !$0 { deleteRuleTarget = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("删除", role: .destructive) {
                if let target = deleteRuleTarget {
                    Task { await deleteRule(feedID: target.feedID, ruleID: target.ruleID) }
                }
            }
            Button("取消", role: .cancel) {}
        }
        .confirmationDialog(
            "回退这条重命名？",
            isPresented: Binding(
                get: { rollbackTarget != nil },
                set: { if !$0 { rollbackTarget = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("回退", role: .destructive) {
                if let target = rollbackTarget { Task { await rollback(target) } }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("会把文件名改回重命名之前的路径。")
        }
        .confirmationDialog(
            "重置该订阅源的已见记录并立即拉取？",
            isPresented: Binding(
                get: { resetFeedID != nil },
                set: { if !$0 { resetFeedID = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("重置并拉取", role: .destructive) {
                if let feedID = resetFeedID { Task { await resetSeen(feedID: feedID) } }
            }
            Button("取消", role: .cancel) {}
        }
    }

    private func load() async {
        async let cfg = loadConfig()
        async let logs = loadAudit()
        _ = await (cfg, logs)
    }

    private func loadConfig() async {
        isLoadingConfig = true
        defer { isLoadingConfig = false }
        do {
            config = try await client.rssConfig()
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }

    private func loadAudit() async {
        isLoadingAudit = true
        defer { isLoadingAudit = false }
        do {
            audit = try await client.fileAudit(limit: 50)
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }

    private func persistConfig() async -> Bool {
        do {
            try await client.saveRSSConfig(config)
            status = "RSS 规则已保存。"
            onChanged()
            return true
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
            return false
        }
    }

    private func toggleRule(feedID: String, ruleID: String) {
        guard var feeds = config.feeds,
              let feedIndex = feeds.firstIndex(where: { $0.identity == feedID }),
              var rules = feeds[feedIndex].rules,
              let ruleIndex = rules.firstIndex(where: { $0.identity == ruleID })
        else { return }
        rules[ruleIndex].enabled = !(rules[ruleIndex].enabled ?? false)
        feeds[feedIndex].rules = rules
        config.feeds = feeds
        Task {
            _ = await persistConfig()
            await loadConfig()
        }
    }

    private func saveRule(feedID: String, rule: QbhiveRSSRule) async {
        guard let feedIndex = config.feeds?.firstIndex(where: { $0.identity == feedID }) else { return }
        if config.feeds?[feedIndex].rules == nil { config.feeds?[feedIndex].rules = [] }
        if let ruleIndex = config.feeds?[feedIndex].rules?.firstIndex(where: { $0.identity == rule.identity }) {
            config.feeds?[feedIndex].rules?[ruleIndex] = rule
        } else {
            var created = rule
            if created.id == nil { created.id = UUID().uuidString }
            created.enabled = true
            config.feeds?[feedIndex].rules?.append(created)
        }
        if await persistConfig() { await loadConfig() }
    }

    private func deleteRule(feedID: String, ruleID: String) async {
        guard let feedIndex = config.feeds?.firstIndex(where: { $0.identity == feedID }) else { return }
        config.feeds?[feedIndex].rules?.removeAll { $0.identity == ruleID }
        if await persistConfig() { await loadConfig() }
    }

    private func forceFetch() async {
        error = nil
        do {
            try await client.forceRSS()
            status = "已触发 RSS 拉取。"
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }

    private func resetSeen(feedID: String) async {
        resetFeedID = nil
        error = nil
        do {
            try await client.resetRSS(feedID: feedID == "__all__" ? nil : feedID)
            status = "已重置并立即拉取。"
            await loadConfig()
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }

    private func previewRename() async {
        guard let hash = renameHash else { return }
        isRenaming = true
        error = nil
        renamePlan = nil
        defer { isRenaming = false }
        do {
            renamePlan = try await client.batchRenamePreview(hash: hash, template: template)
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }

    private func applyRename() async {
        guard let hash = renameHash else { return }
        isRenaming = true
        error = nil
        defer { isRenaming = false }
        do {
            let count = try await client.batchRenameApply(hash: hash, template: template)
            status = "已提交 \(count) 项重命名，稍后可在审计日志确认或回退。"
            renamePlan = nil
            await loadAudit()
            onChanged()
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }

    private func rollback(_ entry: QbhiveFileAuditEntry) async {
        rollbackTarget = nil
        error = nil
        do {
            try await client.fileAuditRollback(id: entry.id)
            status = "已提交回退。"
            await loadAudit()
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }
}

// MARK: - 规则编辑

private struct QbhiveRSSRuleEditor: View {

    @Environment(\.dismiss) private var dismiss

    let rule: QbhiveRSSRule?
    let onSave: (QbhiveRSSRule) async -> Void

    @State private var name = ""
    @State private var mode = "keyword"
    @State private var include = ""
    @State private var exclude = ""
    @State private var savePath = ""
    @State private var category = ""
    @State private var tags = ""
    @State private var uploadLimit = ""
    @State private var stopped = false
    @State private var isSaving = false

    init(rule: QbhiveRSSRule?, onSave: @escaping (QbhiveRSSRule) async -> Void) {
        self.rule = rule
        self.onSave = onSave
        _name = State(initialValue: rule?.name ?? "")
        _mode = State(initialValue: rule?.mode ?? "keyword")
        _include = State(initialValue: rule?.include ?? "")
        _exclude = State(initialValue: rule?.exclude ?? "")
        _savePath = State(initialValue: rule?.savePath ?? "")
        _category = State(initialValue: rule?.category ?? "")
        _tags = State(initialValue: rule?.tags ?? "")
        _uploadLimit = State(initialValue: rule?.uploadLimit.map(String.init) ?? "")
        _stopped = State(initialValue: rule?.stopped ?? false)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("匹配") {
                    TextField("规则名称", text: $name).zmPlainTextInput()
                    Picker("模式", selection: $mode) {
                        Text("关键词").tag("keyword")
                        Text("正则").tag("regex")
                    }
                    .pickerStyle(.segmented)
                    TextField("包含（逗号分隔关键词或正则）", text: $include).zmPlainTextInput()
                    TextField("排除（可选）", text: $exclude).zmPlainTextInput()
                }
                Section("下载参数") {
                    TextField("保存路径（可选）", text: $savePath).zmPlainTextInput()
                    TextField("分类（可选）", text: $category).zmPlainTextInput()
                    TextField("标签（逗号分隔，可选）", text: $tags).zmPlainTextInput()
                    TextField("上传限速 KB/s（0 为不限）", text: $uploadLimit)
                        .zmPlainTextInput()
                        #if os(iOS)
                        .keyboardType(.numberPad)
                        #endif
                    Toggle("添加后保持暂停", isOn: $stopped)
                }
            }
            .navigationTitle(rule == nil ? "新建 RSS 规则" : "编辑 RSS 规则")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isSaving ? "保存中…" : "保存") {
                        Task {
                            isSaving = true
                            defer { isSaving = false }
                            let edited = QbhiveRSSRule(
                                id: rule?.id,
                                name: name.isEmpty ? nil : name,
                                enabled: rule?.enabled ?? true,
                                mode: mode,
                                include: include.isEmpty ? nil : include,
                                exclude: exclude.isEmpty ? nil : exclude,
                                savePath: savePath.isEmpty ? nil : savePath,
                                category: category.isEmpty ? nil : category,
                                tags: tags.isEmpty ? nil : tags,
                                uploadLimit: Int(uploadLimit),
                                stopped: stopped
                            )
                            await onSave(edited)
                        }
                    }
                    .disabled(isSaving || include.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}
