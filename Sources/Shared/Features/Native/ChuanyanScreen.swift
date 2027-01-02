import SwiftUI
import ZhongmiaoCore

struct ChuanyanScreen: View {

    @Environment(AppModel.self) private var model
    @Environment(\.nativeTarget) private var nativeTarget

    let service: ServiceDefinition
    let baseURL: URL
    let definition: IntegrationDefinition

    @State private var store: ChuanyanModel
    @State private var showCredential = false
    @State private var browserTarget: BrowserTarget?
    @State private var detailMessage: ChuanyanMessage?
    @State private var showBatchDeleteConfirm = false
    @State private var showComposer = false

    init(
        service: ServiceDefinition,
        baseURL: URL,
        definition: IntegrationDefinition,
        center: IntegrationCenter
    ) {
        self.service = service
        self.baseURL = baseURL
        self.definition = definition
        _store = State(initialValue: ChuanyanModel(service: service, baseURL: baseURL, center: center))
    }

    var body: some View {
        @Bindable var store = store

        ScrollViewReader { proxy in
            List {
                if let state = bannerState {
                    Section {
                        IntegrationStatusBanner(
                            state: state,
                            error: store.error ?? store.center.lastErrors["chuanyan"],
                            onConfigure: { showCredential = true },
                            onRetry: { Task { await store.refresh() } },
                            isOffline: !model.network.isOnline
                        )
                        .listRowInsets(EdgeInsets())
                    }
                }

                if !store.center.drafts(for: "chuanyan").isEmpty {
                    Section {
                        IntegrationOfflineDraftBanner(drafts: store.center.drafts(for: "chuanyan")) {
                            Task {
                                await store.center.flushOfflineDrafts()
                                await store.refresh()
                            }
                        }
                    } footer: {
                        Text("离线期间的已读、删除与发布先存在本机，联网后自动提交。")
                    }
                }

                Section {
                    topicChips
                        .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
                }

                if store.visibleMessages.isEmpty {
                    Section {
                        EmptyStateView(
                            symbol: "tray",
                            title: store.query.isEmpty ? "这个主题还没有消息" : "没有搜索结果",
                            message: store.query.isEmpty ? "传言里没有可显示的消息。" : "换个关键词试试。"
                        )
                        .listRowBackground(Color.clear)
                    }
                } else {
                    Section {
                        ForEach(store.visibleMessages, id: \.id) { message in
                            messageRow(message)
                                .id(message.id)
                        }
                    } header: {
                        HStack {
                            Text(store.query.isEmpty ? (store.selectedTopic ?? "消息") : "搜索结果")
                            Spacer()
                            if store.query.isEmpty, store.messages.contains(where: { !$0.isRead }) {
                                Button("全部标记已读") {
                                    Task { await store.markAllRead(isOffline: !model.network.isOnline) }
                                }
                                .zmFont(.caption)
                                .buttonStyle(.borderless)
                            }
                        }
                    }
                }

                if let overview = store.overview {
                    Section {
                        overviewGrid(overview)
                            .listRowInsets(EdgeInsets(top: 8, leading: 14, bottom: 8, trailing: 14))
                    } header: {
                        Text("中枢概览")
                    } footer: {
                        overviewFooter(overview)
                    }
                }

                if !store.deliveries.isEmpty {
                    Section {
                        ForEach(store.deliveries.prefix(8)) { delivery in
                            deliveryRow(delivery)
                        }
                    } header: {
                        Text("投递记录 · 最近 8 条")
                    } footer: {
                        Text("规则的投递结果；失败重试与完整列表仍在网页版。")
                    }
                }

                if !store.rules.isEmpty {
                    Section {
                        ForEach(store.rules.prefix(5)) { rule in
                            ruleRow(rule)
                        }
                    } header: {
                        Text("转发规则 · 共 \(store.rules.count) 条")
                    } footer: {
                        Text("规则为只读展示；新建、编辑与启停在网页版。")
                    }
                }

                Section {
                    NavigationLink {
                        ChuanyanTokensView(baseURL: baseURL, token: store.center.credential(for: "chuanyan")?.bearer) {
                            Task { await store.refresh() }
                        }
                    } label: {
                        Label("令牌管理", systemImage: "key")
                    }
                    NavigationLink {
                        ServiceScreen(service: service, initialURL: baseURL)
                    } label: {
                        Label("打开网页版", systemImage: "safari")
                    }
                } footer: {
                    Text("发布增强、浏览、搜索、标记已读、删除与令牌管理都可在原生完成。")
                }
            }
            .onChange(of: store.expandedID) { _, newValue in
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
        .searchable(text: $store.query, prompt: "搜索传言消息")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Picker(
                        "优先级",
                        selection: Binding(
                            get: { store.priorityFilter },
                            set: { store.priorityFilter = $0 }
                        )
                    ) {
                        ForEach(ChuanyanModel.PriorityFilter.allCases) { item in
                            Text(item.title).tag(item)
                        }
                    }
                    Divider()
                    Button(store.isSelecting ? "退出批量选择" : "批量选择") {
                        store.isSelecting.toggle()
                        if !store.isSelecting {
                            store.selectedIDs.removeAll()
                        }
                    }
                } label: {
                    Image(systemName: "line.3.horizontal.decrease.circle")
                }
                .accessibilityLabel("筛选与批量选择")
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showComposer = true
                } label: {
                    Image(systemName: "paperplane")
                }
                .accessibilityLabel("发布消息")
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
        .safeAreaInset(edge: .bottom) {
            if store.isSelecting {
                HStack(spacing: 12) {
                    Button("全选") {
                        store.selectAllVisible()
                    }
                    Spacer()
                    Text("已选 \(store.selectedIDs.count)")
                        .zmFont(.caption, monospacedDigit: true)
                    Spacer()
                    Button("标记已读") {
                        Task { await store.markReadSelected(isOffline: !model.network.isOnline) }
                    }
                    .disabled(store.selectedIDs.isEmpty || store.isBatchBusy)
                    Button("删除", role: .destructive) {
                        showBatchDeleteConfirm = true
                    }
                    .disabled(store.selectedIDs.isEmpty || store.isBatchBusy)
                }
                .padding(.horizontal)
                .padding(.vertical, 8)
                .background(.bar)
            }
        }
        .task(id: nativeTarget?.identifier) {
            await store.loadCache()
            // 离线时缓存就是数据源；present 会触发 refresh，跳过以免报错。
            if model.network.isOnline {
                await store.present(nativeTarget)
            }
        }
        .task(id: store.query) {
            await store.search()
        }
        .refreshWhenIntegrationReady(center: store.center, serviceID: "chuanyan") {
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
        .sheet(isPresented: $showComposer) {
            ChuanyanComposeView(
                topics: store.topics,
                selectedTopic: store.selectedTopic
            ) { draft in
                await store.publish(draft, isOffline: !model.network.isOnline)
            }
        }
        .inAppBrowser($browserTarget)
        .sheet(
            isPresented: Binding(
                get: { detailMessage != nil },
                set: { if !$0 { detailMessage = nil } }
            )
        ) {
            if let message = detailMessage {
                ChuanyanMessageDetailSheet(
                    message: message,
                    onOpenLink: { url in
                        detailMessage = nil
                        browserTarget = BrowserTarget(url: url)
                    }
                )
            }
        }
        .confirmationDialog(
            "删除选中的 \(store.selectedIDs.count) 条消息？",
            isPresented: $showBatchDeleteConfirm,
            titleVisibility: .visible
        ) {
            Button("删除", role: .destructive) {
                Task { await store.deleteSelected(isOffline: !model.network.isOnline) }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("删除后无法恢复；服务端也会同步移除这些消息。")
        }
    }

    private var bannerState: IntegrationCenter.CredentialState? {
        let state = store.center.state(for: "chuanyan")
        if state.isUsable && store.error == nil { return nil }
        return state
    }

    private var topicChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(store.topics, id: \.self) { topic in
                    Button {
                        Task { await store.selectTopic(topic) }
                    } label: {
                        Text(topic)
                            .zmFont(.caption, weight: .medium)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .foregroundStyle(store.selectedTopic == topic ? Color.white : Color.secondary)
                            .background(
                                store.selectedTopic == topic ? Color.accentColor : Color.secondary.opacity(0.12),
                                in: Capsule()
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func overviewFooter(_ overview: ChuanyanOverview) -> Text {
        var parts: [String] = []
        if overview.pendingDeliveries > 0 {
            parts.append("待投递 \(overview.pendingDeliveries) 条")
        }
        if let version = overview.version, !version.isEmpty {
            parts.append("服务端 \(version)")
        }
        return Text(parts.isEmpty ? "消息与主题总量来自传言中枢。" : parts.joined(separator: " · "))
    }

    private func overviewGrid(_ overview: ChuanyanOverview) -> some View {
        LazyVGrid(
            columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
            spacing: 10
        ) {
            overviewCell("主题", "\(overview.topics)", "square.stack.3d.up", .accentColor)
            overviewCell("消息", formatCount(overview.messages), "bubble.left.and.bubble.right", .blue)
            overviewCell("未读", formatCount(overview.unread), "envelope.badge", .orange)
            overviewCell("附件", formatCount(overview.attachments), "paperclip", .purple)
        }
    }

    private func formatCount(_ value: Int) -> String {
        value >= 10000 ? String(format: "%.1f 万", Double(value) / 10000) : "\(value)"
    }

    private func overviewCell(_ title: String, _ value: String, _ symbol: String, _ tint: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .zmFont(.subheadline)
                .foregroundStyle(tint)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .zmFont(.caption2)
                    .foregroundStyle(.secondary)
                Text(value)
                    .zmFont(.subheadline, weight: .semibold, monospacedDigit: true)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func deliveryRow(_ delivery: ChuanyanDelivery) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                CapsuleTag(text: delivery.statusTitle, tint: delivery.statusTint)
                Text(delivery.ruleName.isEmpty ? "规则 #\(delivery.ruleID)" : delivery.ruleName)
                    .zmFont(.subheadline, weight: .medium)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let date = delivery.createdDate {
                    Text(RelativeTime.short(date))
                        .zmFont(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            HStack(spacing: 6) {
                Text("第 \(delivery.attempts)/\(delivery.maxAttempts) 次")
                    .zmFont(.caption2, monospacedDigit: true)
                    .foregroundStyle(.secondary)
                if let status = delivery.lastHTTPStatus {
                    Text("HTTP \(status)")
                        .zmFont(.caption2, monospacedDigit: true)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            if let error = delivery.lastError, !error.isEmpty {
                Text(error)
                    .zmFont(.caption2)
                    .foregroundStyle(.red)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 1)
    }

    private func ruleRow(_ rule: ChuanyanRule) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(rule.name)
                    .zmFont(.subheadline, weight: .medium)
                    .lineLimit(1)
                CapsuleTag(text: rule.enabled ? "启用" : "停用", tint: rule.enabled ? .green : .secondary)
                Spacer(minLength: 0)
            }
            HStack(spacing: 6) {
                Text(rule.actionTitle)
                    .zmFont(.caption2)
                    .foregroundStyle(.secondary)
                if let topic = rule.targetTopic, !topic.isEmpty {
                    Text("→ \(topic)")
                        .zmFont(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if rule.minPriority > 0 {
                    Text("优先级 ≥ \(rule.minPriority)")
                        .zmFont(.caption2, monospacedDigit: true)
                        .foregroundStyle(.tertiary)
                }
                Spacer(minLength: 0)
            }
            if !rule.sourcePattern.isEmpty {
                Text(rule.sourcePattern)
                    .zmFont(.caption2, monospacedDigit: true)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 1)
    }

    private func messageRow(_ message: ChuanyanMessage) -> some View {
        let expanded = store.expandedID == message.id
        return VStack(alignment: .leading, spacing: 7) {
            Button {
                if store.isSelecting {
                    store.toggleSelection(message)
                } else {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        store.expandedID = expanded ? nil : message.id
                    }
                }
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        if store.isSelecting {
                            Image(
                                systemName: store.selectedIDs.contains(message.id)
                                    ? "checkmark.circle.fill"
                                    : "circle"
                            )
                            .foregroundStyle(
                                store.selectedIDs.contains(message.id)
                                    ? Color.accentColor
                                    : Color.secondary
                            )
                        } else if !message.isRead {
                            Circle()
                                .fill(Color.accentColor)
                                .frame(width: 6, height: 6)
                                .accessibilityLabel("未读")
                        }
                        Text(message.title?.isEmpty == false ? message.title! : (message.topic ?? "消息"))
                            .zmFont(.subheadline, weight: .medium)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        if let time = message.time {
                            Text(Date(timeIntervalSince1970: TimeInterval(time)), style: .time)
                                .zmFont(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                    }
                    MarkdownText(source: message.message ?? "", style: expanded ? .full : .compact)
                        .zmFont(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(expanded ? nil : 3)
                    if let tags = message.tags, !tags.isEmpty {
                        Text(tags.map { "#\($0)" }.joined(separator: " "))
                            .zmFont(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded {
                HStack(spacing: 10) {
                    if let priority = message.priority, priority >= 4 {
                        CapsuleTag(text: "高优先级", systemImage: "exclamationmark", tint: .orange)
                    }
                    if let click = message.click, let url = URL(string: click) {
                        Button {
                            browserTarget = BrowserTarget(url: url)
                        } label: {
                            Label("打开链接", systemImage: "arrow.up.right.square")
                                .zmFont(.caption)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.tint)
                    }
                    Spacer()
                    Button {
                        detailMessage = message
                    } label: {
                        Label("详情", systemImage: "info.circle")
                            .zmFont(.caption)
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.tint)
                    Button("删除", role: .destructive) {
                        Task { await store.delete(message, isOffline: !model.network.isOnline) }
                    }
                    .zmFont(.caption)
                    .buttonStyle(.borderless)
                }
            }
        }
        .padding(.vertical, 2)
    }
}

// MARK: - 发布

private struct ChuanyanComposeView: View {

    @Environment(\.dismiss) private var dismiss

    let topics: [String]
    let onSubmit: (ChuanyanPublishDraft) async -> String?

    @State private var topic: String
    @State private var title = ""
    @State private var message = ""
    @State private var priority = 3
    @State private var kind = "event"
    @State private var tagsText = ""
    @State private var click = ""
    @State private var idempotencyKey = ""
    @State private var isSending = false
    @State private var error: String?

    init(
        topics: [String],
        selectedTopic: String?,
        onSubmit: @escaping (ChuanyanPublishDraft) async -> String?
    ) {
        self.topics = topics
        self.onSubmit = onSubmit
        _topic = State(initialValue: selectedTopic ?? topics.first ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("主题", selection: $topic) {
                        ForEach(topics, id: \.self) { name in
                            Text(name).tag(name)
                        }
                    }
                    TextField("标题（可选）", text: $title)
                        .zmPlainTextInput()
                }

                Section("内容") {
                    TextField("消息正文", text: $message, axis: .vertical)
                        .lineLimit(4...10)
                }

                Section("类型与优先级") {
                    Picker("类型", selection: $kind) {
                        Text("事件").tag("event")
                        Text("状态").tag("state")
                        Text("指令").tag("command")
                        Text("结果").tag("result")
                    }
                    Picker("优先级", selection: $priority) {
                        Text("默认").tag(3)
                        Text("高").tag(4)
                        Text("紧急").tag(5)
                    }
                    .pickerStyle(.segmented)
                }

                Section("可选字段") {
                    TextField("标签（逗号分隔）", text: $tagsText)
                        .zmPlainTextInput()
                    TextField("点击链接（可选）", text: $click)
                        .zmPlainTextInput()
                    #if os(iOS)
                        .keyboardType(.URL)
                    #endif
                    TextField("幂等键（可选，防重复发送）", text: $idempotencyKey)
                        .zmPlainTextInput()
                }

                if let error {
                    Section {
                        Text(error).zmFont(.caption).foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("发布消息")
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isSending ? "发送中…" : "发送") {
                        Task { await send() }
                    }
                    .disabled(isSending || message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func send() async {
        guard !isSending else { return }
        isSending = true
        error = nil
        defer { isSending = false }
        let tags = tagsText.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let draft = ChuanyanPublishDraft(
            topic: topic,
            title: title,
            message: message,
            priority: priority,
            kind: kind,
            tags: tags,
            click: click,
            idempotencyKey: idempotencyKey
        )
        let failure = await onSubmit(draft)
        if let failure {
            error = failure
        } else {
            dismiss()
        }
    }
}

// MARK: - 消息详情

private struct ChuanyanMessageDetailSheet: View {

    @Environment(\.dismiss) private var dismiss

    let message: ChuanyanMessage
    let onOpenLink: (URL) -> Void

    private var detailBody: String {
        guard let text = message.message, !text.isEmpty else { return "（无正文）" }
        return text
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if let title = message.title, !title.isEmpty {
                        Text(title)
                            .zmFont(.headline)
                    }
                    MarkdownText(source: detailBody)
                        .zmFont(.subheadline)
                        .textSelection(.enabled)
                } header: {
                    Text("内容")
                }

                Section {
                    if let topic = message.topic {
                        LabeledContent("主题", value: topic)
                    }
                    if let time = message.time {
                        LabeledContent(
                            "时间",
                            value: Date(timeIntervalSince1970: TimeInterval(time))
                                .formatted(date: .abbreviated, time: .standard)
                        )
                    }
                    if let priority = message.priority {
                        LabeledContent("优先级", value: "\(priority)")
                    }
                    LabeledContent("状态", value: message.isRead ? "已读" : "未读")
                    if let tags = message.tags, !tags.isEmpty {
                        LabeledContent("标签", value: tags.map { "#\($0)" }.joined(separator: " "))
                    }
                    LabeledContent("消息 ID", value: message.id)
                        .textSelection(.enabled)
                } header: {
                    Text("元数据")
                }

                if let click = message.click, let url = URL(string: click) {
                    Section {
                        Button {
                            onOpenLink(url)
                        } label: {
                            Label("打开链接", systemImage: "arrow.up.right.square")
                        }
                    } footer: {
                        Text(click)
                    }
                }

                if message.attachment != nil {
                    Section {
                        Text("这条消息带附件，附件详情仍在网页版查看。")
                            .zmFont(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("消息详情")
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}
