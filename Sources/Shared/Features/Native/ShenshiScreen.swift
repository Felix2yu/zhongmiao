import SwiftUI
import ZhongmiaoCore

struct ShenshiScreen: View {

    @Environment(AppModel.self) private var model
    /// 点通知进来时要直达的那条任务。
    @Environment(\.nativeTarget) private var nativeTarget

    let service: ServiceDefinition
    let baseURL: URL
    let definition: IntegrationDefinition

    @State private var store: ShenshiModel
    @State private var showCredential = false
    /// 要滚动过去的那条任务。
    @State private var focusID: String?
    @State private var editor: TaskEditorRequest?
    @State private var pendingDelete: ShenshiTask?
    @State private var actionError: String?
    @State private var showBatchDeleteConfirm = false

    private struct TaskEditorRequest: Identifiable {
        let id = UUID()
        var task: ShenshiTask?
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
        _store = State(initialValue: ShenshiModel(service: service, baseURL: baseURL, center: center))
    }

    var body: some View {
        ScrollViewReader { proxy in
            List {
                Section {
                    metrics
                        .listRowInsets(EdgeInsets(top: 8, leading: 14, bottom: 8, trailing: 14))
                }

                if let state = bannerState {
                    Section {
                        IntegrationStatusBanner(
                            state: state,
                            error: store.error ?? store.center.lastErrors["shenshi"],
                            onConfigure: { showCredential = true },
                            onRetry: { Task { await store.refresh() } },
                            isOffline: !model.network.isOnline
                        )
                        .listRowInsets(EdgeInsets())
                    }
                }

                if let actionError {
                    Section {
                        Text(actionError)
                            .zmFont(.caption)
                            .foregroundStyle(.red)
                    }
                }

                if !store.center.drafts(for: "shenshi").isEmpty {
                    Section {
                        IntegrationOfflineDraftBanner(drafts: store.center.drafts(for: "shenshi")) {
                            Task { await store.center.flushOfflineDrafts() }
                        }
                    } footer: {
                        Text("离线期间的任务、编辑、完成与打卡先存在本机，联网后自动补发。")
                    }
                }

                taskSection("今天", tasks: store.snapshot?.today ?? [])
                taskSection("逾期", tasks: store.snapshot?.overdue ?? [], highlight: true)

                if let habits = store.snapshot?.habits, !habits.isEmpty {
                    Section {
                        ForEach(habits) { habit in
                            habitRow(habit)
                        }
                    } header: {
                        Text("习惯")
                    }
                }

                if let focus = store.snapshot?.focus, !focus.isEmpty {
                    Section {
                        ForEach(focus.prefix(5)) { session in
                            focusRow(session)
                        }
                    } header: {
                        Text("最近专注")
                    } footer: {
                        Text("显示最近 5 次；专注计时的新建与停止仍在网页版。")
                    }
                }

                if let activities = store.snapshot?.activities, !activities.isEmpty {
                    Section {
                        ForEach(activities.prefix(6)) { activity in
                            activityRow(activity)
                        }
                    } header: {
                        Text("最近动态")
                    } footer: {
                        Text("任务变更的操作历史，来源标注 web / CalDAV / 导入 / API。")
                    }
                }

                if let reminders = store.snapshot?.reminders, !reminders.isEmpty {
                    Section {
                        ForEach(reminders, id: \.ackId) { hit in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(hit.task.title)
                                    .zmFont(.subheadline)
                                HStack(spacing: 6) {
                                    if let label = hit.dueLabel {
                                        Text(label)
                                            .zmFont(.caption2)
                                            .foregroundStyle(hit.overdue == true ? .red : .secondary)
                                    }
                                    if let fire = ShenshiDate.parse(hit.fireAt) {
                                        Text(fire.formatted(.dateTime.month().day().hour().minute()))
                                            .zmFont(.caption2)
                                            .foregroundStyle(.tertiary)
                                    }
                                }
                            }
                            .padding(.vertical, 1)
                            .id("task:\(hit.task.id)")
                        }
                    } header: {
                        Text("到期提醒")
                    }
                }

                Section {
                    NavigationLink {
                        ShenshiTaskBrowserView(baseURL: baseURL, center: store.center)
                    } label: {
                        Label("全部任务与搜索", systemImage: "magnifyingglass")
                    }

                    NavigationLink {
                        ShenshiOrgView(
                            baseURL: baseURL,
                            token: store.center.credential(for: "shenshi")?.bearer ?? ""
                        )
                    } label: {
                        Label("清单、分组与标签", systemImage: "folder")
                    }

                    NavigationLink {
                        ShenshiReviewView(
                            baseURL: baseURL,
                            token: store.center.credential(for: "shenshi")?.bearer ?? ""
                        )
                    } label: {
                        Label("每日复盘", systemImage: "text.book.closed")
                    }

                    NavigationLink {
                        ServiceScreen(service: service, initialURL: baseURL)
                    } label: {
                        Label("完整任务与项目管理", systemImage: "safari")
                    }
                } footer: {
                    Text("搜索、筛选、子任务、任务详情、清单/分组/标签、每日复盘与批量完成/删除已可在原生完成；CalDAV 与导入导出仍在网页版。")
                }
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
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    store.isSelecting.toggle()
                    if !store.isSelecting {
                        store.selectedIDs.removeAll()
                    }
                } label: {
                    Image(systemName: store.isSelecting ? "checkmark.circle.fill" : "checkmark.circle")
                }
                .accessibilityLabel(store.isSelecting ? "退出批量选择" : "批量选择")
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    editor = TaskEditorRequest(task: nil)
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("新建任务")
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
                IntegrationSelectionBar(
                    count: store.selectedIDs.count,
                    onSelectAll: {
                        store.selectAll((store.snapshot?.today ?? []) + (store.snapshot?.overdue ?? []))
                    },
                    onDone: {
                        store.clearSelection()
                    }
                ) {
                    Button("完成") {
                        Task {
                            actionError = await store.batch("complete", isOffline: !model.network.isOnline)
                        }
                    }
                    .zmFont(.caption)
                    .disabled(store.selectedIDs.isEmpty || store.isBatchBusy)
                    Button("删除", role: .destructive) {
                        showBatchDeleteConfirm = true
                    }
                    .zmFont(.caption)
                    .disabled(store.selectedIDs.isEmpty || store.isBatchBusy)
                }
            }
        }
        .confirmationDialog(
            "删除选中的 \(store.selectedIDs.count) 个任务？",
            isPresented: $showBatchDeleteConfirm,
            titleVisibility: .visible
        ) {
            Button("删除", role: .destructive) {
                Task {
                    actionError = await store.batch("delete", isOffline: !model.network.isOnline)
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("批量删除后只能通过服务端撤销槽位恢复最近一次操作。")
        }
        .task(id: nativeTarget?.identifier) {
            await store.loadCache()
            if model.network.isOnline {
                await store.refreshIfNeeded()
            }
            focusTarget()
        }
        .onChange(of: store.center.reminderRevision) {
            Task { await store.rescheduleReminders() }
        }
        .refreshWhenIntegrationReady(center: store.center, serviceID: "shenshi") {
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
        .sheet(item: $editor) { request in
            ShenshiTaskEditorView(task: request.task) { title, notes, due, priority in
                await store.saveTask(
                    request.task,
                    title: title,
                    notes: notes,
                    dueDate: due,
                    priority: priority,
                    isOffline: !model.network.isOnline
                )
            }
        }
        .confirmationDialog(
            "删除任务",
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            ),
            presenting: pendingDelete
        ) { task in
            Button("删除", role: .destructive) {
                Task {
                    actionError = await store.delete(task, isOffline: !model.network.isOnline)
                }
            }
            Button("取消", role: .cancel) {}
        } message: { task in
            Text("「\(task.title)」会从慎始的任务列表移除。")
        }
    }

    private var bannerState: IntegrationCenter.CredentialState? {
        let state = store.center.state(for: "shenshi")
        if state.isUsable && store.error == nil { return nil }
        return state
    }

    /// 点通知进来时展开并滚到那条任务。
    private func focusTarget() {
        guard let target = nativeTarget, target.kind == "task" else { return }
        guard let taskID = Int64(target.identifier) else { return }
        let snapshot = store.snapshot
        let listed = (snapshot?.today ?? []) + (snapshot?.overdue ?? [])
        guard listed.contains(where: { $0.id == taskID }) else { return }
        store.expandedTaskID = taskID
        focusID = "task:\(taskID)"
    }

    private var metrics: some View {
        HStack(spacing: 10) {
            metric(
                "待办", value: store.snapshot?.stats?.totalOpen ?? store.snapshot?.today.count ?? 0, tint: .accentColor)
            metric("逾期", value: store.snapshot?.stats?.overdue ?? store.snapshot?.overdue.count ?? 0, tint: .red)
            metric("连续", value: store.snapshot?.stats?.streakDays ?? 0, tint: .orange)
            metric(
                "今日专注",
                value: store.snapshot?.stats?.focusMinutes ?? 0,
                suffix: "分",
                tint: .purple
            )
        }
    }

    private func metric(_ title: String, value: Int, suffix: String = "", tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .zmFont(.caption2)
                .foregroundStyle(.secondary)
            Text(suffix.isEmpty ? "\(value)" : "\(value) \(suffix)")
                .zmFont(.title3, weight: .semibold, monospacedDigit: true)
                .foregroundStyle(tint)
                .minimumScaleFactor(0.7)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    @ViewBuilder
    private func taskSection(_ title: String, tasks: [ShenshiTask], highlight: Bool = false) -> some View {
        if !tasks.isEmpty {
            Section {
                ForEach(tasks) { task in
                    taskRow(task)
                        .id("task:\(task.id)")
                }
            } header: {
                HStack(spacing: 5) {
                    if highlight { Circle().fill(Color.red).frame(width: 6, height: 6) }
                    Text(title)
                }
            }
        }
    }

    private func taskRow(_ task: ShenshiTask) -> some View {
        let expanded = store.expandedTaskID == task.id
        return VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .top, spacing: 10) {
                if store.isSelecting {
                    Button {
                        store.toggleSelection(task)
                    } label: {
                        IntegrationSelectionMark(isSelected: store.selectedIDs.contains(task.id))
                            .zmFont(.title3)
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    Task { await store.complete(task, completed: !task.isDone, isOffline: !model.network.isOnline) }
                } label: {
                    if store.busyTaskIDs.contains(task.id) {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: task.isDone ? "checkmark.circle.fill" : "circle")
                            .zmFont(.title3)
                            .foregroundStyle(task.isDone ? .green : .secondary)
                    }
                }
                .buttonStyle(.plain)

                Button {
                    if store.isSelecting {
                        store.toggleSelection(task)
                    } else {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            store.expandedTaskID = expanded ? nil : task.id
                        }
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(task.title)
                            .zmFont(.subheadline)
                            .strikethrough(task.isDone)
                            .foregroundStyle(task.isDone ? .secondary : .primary)
                        HStack(spacing: 6) {
                            if let due = task.dueDate {
                                Text(due + (task.dueTime.map { " \($0)" } ?? ""))
                                    .zmFont(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            if let list = task.listName {
                                Text(list)
                                    .zmFont(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                            if let priority = task.priority, priority > 0 {
                                CapsuleTag(text: priorityTitle(priority), tint: .orange)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            if expanded {
                VStack(alignment: .leading, spacing: 6) {
                    if let notes = task.notes, !notes.isEmpty {
                        Text(notes)
                            .zmFont(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if let done = task.subtaskDone, let open = task.subtaskOpen, done + open > 0 {
                        Text("子任务：\(done)/\(done + open)")
                            .zmFont(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    HStack(spacing: 16) {
                        Button {
                            editor = TaskEditorRequest(task: task)
                        } label: {
                            Label("编辑", systemImage: "square.and.pencil")
                                .zmFont(.caption)
                        }
                        Button(role: .destructive) {
                            pendingDelete = task
                        } label: {
                            Label("删除", systemImage: "trash")
                                .zmFont(.caption)
                        }
                    }
                    .buttonStyle(.plain)
                }
                .padding(.leading, 34)
                .transition(.opacity)
            }
        }
        .padding(.vertical, 2)
    }

    private func focusRow(_ session: ShenshiFocusSession) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "timer")
                .zmFont(.subheadline)
                .foregroundStyle(.purple)
            VStack(alignment: .leading, spacing: 2) {
                Text(session.taskTitle.flatMap { $0.isEmpty ? nil : $0 } ?? "未关联任务")
                    .zmFont(.subheadline)
                    .lineLimit(1)
                if let date = session.startDate {
                    Text("开始 \(IntegrationDate.time(date))")
                        .zmFont(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            Spacer(minLength: 4)
            Text("\(session.minutes) 分钟")
                .zmFont(.subheadline, weight: .semibold, monospacedDigit: true)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 1)
    }

    private func activityRow(_ activity: ShenshiActivity) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            CapsuleTag(text: activity.kindTitle, tint: .secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(activity.title)
                    .zmFont(.subheadline)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    if let source = activity.source, !source.isEmpty {
                        Text(source)
                            .zmFont(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    if let date = activity.createdDate {
                        Text(RelativeTime.short(date))
                            .zmFont(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.vertical, 1)
    }

    private func habitRow(_ habit: ShenshiHabit) -> some View {
        let stat = store.habitStat(for: habit.id)
        return HStack(spacing: 10) {
            Button {
                Task { await store.check(habit, isOffline: !model.network.isOnline) }
            } label: {
                if store.busyHabitIDs.contains(habit.id) {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: (stat?.today ?? 0) > 0 ? "checkmark.circle.fill" : "circle")
                        .zmFont(.title3)
                        .foregroundStyle((stat?.today ?? 0) > 0 ? .green : .secondary)
                }
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 2) {
                Text(habit.name)
                    .zmFont(.subheadline)
                HStack(spacing: 6) {
                    if let streak = stat?.streak, streak > 0 {
                        Text("连续 \(streak) 天")
                    }
                    if let today = stat?.today, today > 0 {
                        Text("今天 \(today)")
                    }
                }
                .zmFont(.caption2)
                .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.vertical, 1)
    }

    private func priorityTitle(_ priority: Int) -> String {
        switch priority {
        case 3: "高"
        case 2: "中"
        default: "低"
        }
    }
}

// MARK: - 任务编辑

struct ShenshiTaskEditorView: View {

    @Environment(\.dismiss) private var dismiss

    let task: ShenshiTask?
    let onSubmit: (String, String, Date?, Int) async -> String?

    @State private var title: String
    @State private var notes: String
    @State private var hasDueDate: Bool
    @State private var dueDate: Date
    @State private var priority: Int
    @State private var isSaving = false
    @State private var error: String?

    init(
        task: ShenshiTask?,
        onSubmit: @escaping (String, String, Date?, Int) async -> String?
    ) {
        self.task = task
        self.onSubmit = onSubmit
        _title = State(initialValue: task?.title ?? "")
        _notes = State(initialValue: task?.notes ?? "")
        let due = ShenshiDate.day(from: task?.dueDate)
        _hasDueDate = State(initialValue: due != nil)
        _dueDate = State(initialValue: due ?? .now)
        _priority = State(initialValue: task?.priority ?? 0)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("任务标题", text: $title)
                        .zmPlainTextInput()
                    TextField("备注", text: $notes, axis: .vertical)
                        .lineLimit(2...5)
                }

                Section("时间与优先级") {
                    Toggle("设置截止日期", isOn: $hasDueDate)
                    if hasDueDate {
                        DatePicker("截止日期", selection: $dueDate, displayedComponents: .date)
                    }
                    Picker("优先级", selection: $priority) {
                        Text("低").tag(0)
                        Text("中").tag(2)
                        Text("高").tag(3)
                    }
                }

                if let error {
                    Section {
                        Text(error).zmFont(.caption).foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle(task == nil ? "新建任务" : "编辑任务")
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
        }
    }

    private func save() async {
        guard !isSaving else { return }
        isSaving = true
        error = nil
        defer { isSaving = false }
        let message = await onSubmit(
            title.trimmingCharacters(in: .whitespacesAndNewlines),
            notes.trimmingCharacters(in: .whitespacesAndNewlines),
            hasDueDate ? dueDate : nil,
            priority
        )
        if let message {
            error = message
        } else {
            dismiss()
        }
    }
}

// MARK: - 全部任务与筛选

/// 慎始全部任务的搜索与筛选页。
///
/// 原生首页只放「今天 / 逾期」两个高频清单；找不到的任务到这里按关键词、
/// 状态、优先级与日期筛。结果点开进详情，可在原生里勾选、增删子任务。
struct ShenshiTaskBrowserView: View {

    let baseURL: URL
    let center: IntegrationCenter

    @State private var store: ShenshiTaskBrowserModel
    @State private var selected: ShenshiTask?

    init(baseURL: URL, center: IntegrationCenter) {
        self.baseURL = baseURL
        self.center = center
        _store = State(initialValue: ShenshiTaskBrowserModel(baseURL: baseURL, center: center))
    }

    var body: some View {
        List {
            Section {
                IntegrationSearchField(
                    text: Binding(
                        get: { store.query },
                        set: { store.query = $0 }
                    ),
                    placeholder: "搜索标题或备注",
                    onSubmit: { Task { await store.search() } },
                    onChange: { store.scheduleSearch() }
                )
                .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
            }

            Section {
                Picker("状态", selection: $store.status) {
                    ForEach(ShenshiTaskBrowserModel.StatusFilter.allCases) { filter in
                        Text(filter.title).tag(filter)
                    }
                }
                .pickerStyle(.segmented)

                Picker("优先级", selection: $store.priority) {
                    Text("不限").tag(Int?.none)
                    Text("低").tag(Int?.some(0))
                    Text("中").tag(Int?.some(2))
                    Text("高").tag(Int?.some(3))
                }
                .pickerStyle(.segmented)

                Toggle(
                    "只看某天",
                    isOn: Binding(
                        get: { store.dateFilter != nil },
                        set: { store.dateFilter = $0 ? (store.dateFilter ?? .now) : nil }
                    ))
                if let date = store.dateFilter {
                    DatePicker(
                        "日期",
                        selection: Binding(
                            get: { date },
                            set: { store.dateFilter = $0 }
                        ),
                        displayedComponents: .date
                    )
                }
            } header: {
                Text("筛选")
            } footer: {
                Text("筛选条件变化后自动重新搜索，最多返回 100 条。")
            }

            if let error = store.error {
                Section {
                    Text(error)
                        .zmFont(.caption)
                        .foregroundStyle(.red)
                }
            }

            Section {
                if store.isLoading && store.tasks.isEmpty {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("正在搜索…")
                            .zmFont(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else if store.tasks.isEmpty {
                    Text(store.hasLoaded ? "没有符合条件的任务" : "输入关键词或选择筛选条件")
                        .zmFont(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(store.tasks) { task in
                        Button {
                            selected = task
                        } label: {
                            taskRow(task)
                        }
                        .buttonStyle(.plain)
                    }
                }
            } header: {
                HStack {
                    Text("结果")
                    Spacer()
                    if !store.tasks.isEmpty {
                        Text("\(store.tasks.count) 条")
                            .zmFont(.caption2, monospacedDigit: true)
                            .foregroundStyle(.secondary)
                    }
                }
            } footer: {
                Text("详情里可查看子任务与关联，并直接勾选、新增或删除子任务；附件与批量操作仍在网页版。")
            }
        }
        .navigationTitle("全部任务")
        #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
        #endif
        .task {
            if !store.hasLoaded {
                await store.search()
            }
        }
        .refreshable {
            await store.search()
        }
        .sheet(item: $selected) { task in
            ShenshiTaskDetailView(
                taskID: task.id,
                baseURL: baseURL,
                center: center
            ) {
                Task { await store.search() }
            }
        }
    }

    private func taskRow(_ task: ShenshiTask) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: task.isDone ? "checkmark.circle.fill" : "circle")
                    .zmFont(.footnote)
                    .foregroundStyle(task.isDone ? .green : .secondary)
                Text(task.title)
                    .zmFont(.subheadline)
                    .strikethrough(task.isDone)
                    .foregroundStyle(task.isDone ? .secondary : .primary)
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .zmFont(size: 10, weight: .semibold)
                    .foregroundStyle(.tertiary)
            }
            HStack(spacing: 6) {
                if let due = task.dueDate {
                    Text(due + (task.dueTime.map { " \($0)" } ?? ""))
                }
                if let list = task.listName {
                    Text(list)
                        .foregroundStyle(.tertiary)
                }
                if let priority = task.priority, priority > 0 {
                    CapsuleTag(text: priorityTitle(priority), tint: .orange)
                }
                if let done = task.subtaskDone, let open = task.subtaskOpen, done + open > 0 {
                    Text("子任务 \(done)/\(done + open)")
                        .foregroundStyle(.tertiary)
                }
            }
            .zmFont(.caption2)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }

    private func priorityTitle(_ priority: Int) -> String {
        switch priority {
        case 3: "高"
        case 2: "中"
        default: "低"
        }
    }
}

// MARK: - 搜索模型

@MainActor
@Observable
final class ShenshiTaskBrowserModel {

    enum StatusFilter: String, CaseIterable, Identifiable {
        case all
        case open
        case done

        var id: String { rawValue }

        var title: String {
            switch self {
            case .all: "全部"
            case .open: "未完成"
            case .done: "已完成"
            }
        }

        /// 服务端接受 all / open / done；`all` 显式下发，避免被智能清单的默认口径覆盖。
        var queryValue: String { rawValue }
    }

    let baseURL: URL
    let center: IntegrationCenter

    var query = ""
    var status: StatusFilter = .all
    /// nil = 不限；0 = 低（服务端把未设优先级存成 0）。
    var priority: Int?
    var dateFilter: Date?

    private(set) var tasks: [ShenshiTask] = []
    private(set) var isLoading = false
    private(set) var hasLoaded = false
    private(set) var error: String?

    /// 连续输入会并发多次请求，只让最后一次的结果落地。
    private var generation = 0
    private var pendingSearch: Task<Void, Never>?

    init(baseURL: URL, center: IntegrationCenter) {
        self.baseURL = baseURL
        self.center = center
    }

    private var client: ShenshiClient {
        ShenshiClient(baseURL: baseURL, token: center.credential(for: "shenshi")?.bearer ?? "")
    }

    /// 输入即搜时先等 300ms，别每敲一个字都打一次接口。
    func scheduleSearch() {
        pendingSearch?.cancel()
        pendingSearch = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled, let self else { return }
            await self.search()
        }
    }

    func search() async {
        generation += 1
        let current = generation
        isLoading = true
        error = nil
        do {
            let result = try await client.tasks(
                smart: "all",
                query: query,
                status: status.queryValue,
                priority: priority,
                date: dateFilter.map(ShenshiDate.dayString(from:)),
                limit: 100
            )
            guard current == generation else { return }
            tasks = result
            hasLoaded = true
        } catch {
            guard current == generation else { return }
            let message = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
            self.error = message
            center.reportError(error, for: "shenshi")
        }
        if current == generation {
            isLoading = false
        }
    }
}

// MARK: - 任务详情

struct ShenshiTaskDetailView: View {

    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model

    let taskID: Int64
    let baseURL: URL
    let center: IntegrationCenter
    var onChanged: () -> Void

    @State private var store: ShenshiTaskDetailModel
    @State private var isEditing = false
    @State private var newSubtask = ""
    @State private var pendingDelete: ShenshiSubtask?
    @State private var actionError: String?

    init(
        taskID: Int64,
        baseURL: URL,
        center: IntegrationCenter,
        onChanged: @escaping () -> Void
    ) {
        self.taskID = taskID
        self.baseURL = baseURL
        self.center = center
        self.onChanged = onChanged
        _store = State(
            initialValue: ShenshiTaskDetailModel(
                taskID: taskID,
                baseURL: baseURL,
                center: center
            ))
    }

    var body: some View {
        NavigationStack {
            List {
                if let detail = store.detail {
                    overview(detail)
                    subtaskSection(detail)
                    linkSection(detail)
                    tagSection(detail)
                } else if store.isLoading {
                    Section {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("正在读取任务…")
                                .zmFont(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                } else if let error = store.error {
                    if model.network.isOnline {
                        Section {
                            Text(error)
                                .zmFont(.caption)
                                .foregroundStyle(.red)
                            Button("重试") {
                                Task { await store.load() }
                            }
                        }
                    } else {
                        Section {
                            Label("当前离线", systemImage: "wifi.slash")
                                .zmFont(.caption, weight: .medium)
                            Text("任务详情需要联网；列表里的标题、截止时间和优先级仍可离线查看。")
                                .zmFont(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                if let actionError {
                    Section {
                        Text(actionError)
                            .zmFont(.caption)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("任务详情")
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("编辑") {
                        isEditing = true
                    }
                    .disabled(store.detail == nil)
                }
            }
            .task {
                guard model.network.isOnline else { return }
                await store.load()
            }
            .refreshable {
                guard model.network.isOnline else { return }
                await store.load()
            }
            .sheet(isPresented: $isEditing) {
                if let detail = store.detail {
                    ShenshiTaskEditorView(task: editableTask(detail)) { title, notes, due, priority in
                        let message = await store.update(
                            title: title,
                            notes: notes,
                            dueDate: due,
                            priority: priority
                        )
                        if message == nil {
                            onChanged()
                        }
                        return message
                    }
                }
            }
            .confirmationDialog(
                "删除子任务",
                isPresented: Binding(
                    get: { pendingDelete != nil },
                    set: { if !$0 { pendingDelete = nil } }
                ),
                presenting: pendingDelete
            ) { subtask in
                Button("删除", role: .destructive) {
                    Task { await delete(subtask) }
                }
                Button("取消", role: .cancel) {}
            } message: { subtask in
                Text("「\(subtask.title)」会从这条任务移除。")
            }
        }
    }

    private func overview(_ detail: ShenshiTaskDetail) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(detail.title)
                        .zmFont(.headline)
                    if detail.isDone {
                        CapsuleTag(text: "已完成", tint: .green)
                    }
                }
                if let notes = detail.notes, !notes.isEmpty {
                    Text(notes)
                        .zmFont(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if let due = detail.dueDate {
                LabeledContent("截止", value: due + (detail.dueTime.map { " \($0)" } ?? ""))
            }
            if let list = detail.listName {
                LabeledContent("清单", value: list)
            }
            if let priority = detail.priority, priority > 0 {
                LabeledContent("优先级", value: priorityTitle(priority))
            }
            if let progress = detail.progress, progress > 0 {
                LabeledContent("进度", value: "\(progress)%")
            }
            if let raw = detail.url, let url = URL(string: raw), !raw.isEmpty {
                LabeledContent("链接") {
                    Link(raw, destination: url)
                        .lineLimit(1)
                }
            }
        } header: {
            Text("概览")
        }
    }

    private func subtaskSection(_ detail: ShenshiTaskDetail) -> some View {
        let nodes = (detail.subtasks ?? []).flatMap { $0.flattened() }
        return Section {
            if nodes.isEmpty {
                Text("还没有子任务")
                    .zmFont(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(nodes, id: \.node.id) { item in
                    subtaskRow(item.node, depth: item.depth)
                }
            }

            HStack(spacing: 8) {
                TextField("新增子任务", text: $newSubtask)
                    .zmPlainTextInput()
                    .onSubmit { Task { await addSubtask() } }
                Button("添加") {
                    Task { await addSubtask() }
                }
                .disabled(newSubtask.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        } header: {
            Text("子任务")
        } footer: {
            Text("点圆圈切换完成状态，右侧可删除。")
        }
    }

    private func subtaskRow(_ subtask: ShenshiSubtask, depth: Int) -> some View {
        HStack(spacing: 8) {
            Button {
                Task { await toggle(subtask) }
            } label: {
                Image(systemName: subtask.done ? "checkmark.circle.fill" : "circle")
                    .zmFont(.title3)
                    .foregroundStyle(subtask.done ? .green : .secondary)
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 2) {
                Text(subtask.title)
                    .zmFont(.subheadline)
                    .strikethrough(subtask.done)
                    .foregroundStyle(subtask.done ? .secondary : .primary)
                if let due = subtask.dueDate {
                    Text(due)
                        .zmFont(.caption2, monospacedDigit: true)
                        .foregroundStyle(.tertiary)
                }
            }
            Spacer(minLength: 4)
            Button(role: .destructive) {
                pendingDelete = subtask
            } label: {
                Image(systemName: "trash")
                    .zmFont(.caption)
                    .foregroundStyle(.red)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("删除子任务 \(subtask.title)")
        }
        .padding(.leading, CGFloat(depth) * 14)
    }

    private func linkSection(_ detail: ShenshiTaskDetail) -> some View {
        Group {
            if let links = detail.links, !links.isEmpty {
                Section("关联") {
                    ForEach(links) { link in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                CapsuleTag(
                                    text: link.kindTitle,
                                    tint: link.kind == "blocked_by" ? .orange : .blue
                                )
                                Text(link.title ?? "任务")
                                    .zmFont(.subheadline)
                                    .lineLimit(1)
                            }
                            HStack(spacing: 6) {
                                if let list = link.listName {
                                    Text(list)
                                }
                                if let status = link.status {
                                    Text(status == "done" ? "已完成" : "未完成")
                                }
                            }
                            .zmFont(.caption2)
                            .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 1)
                    }
                }
            }
        }
    }

    private func tagSection(_ detail: ShenshiTaskDetail) -> some View {
        Group {
            if let tags = detail.tags, !tags.isEmpty {
                Section("标签") {
                    HStack(spacing: 6) {
                        ForEach(tags) { tag in
                            CapsuleTag(text: tag.name, tint: .purple)
                        }
                    }
                }
            }
        }
    }

    private func editableTask(_ detail: ShenshiTaskDetail) -> ShenshiTask {
        ShenshiTask(
            id: detail.id,
            title: detail.title,
            notes: detail.notes,
            status: detail.status,
            priority: detail.priority,
            dueDate: detail.dueDate,
            dueTime: detail.dueTime,
            remindAt: nil,
            listName: detail.listName,
            completedAt: detail.completedAt,
            subtaskDone: nil,
            subtaskOpen: nil
        )
    }

    private func toggle(_ subtask: ShenshiSubtask) async {
        actionError = await store.toggle(subtask)
        if actionError == nil { onChanged() }
    }

    private func addSubtask() async {
        let title = newSubtask.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        actionError = await store.addSubtask(title: title)
        if actionError == nil {
            newSubtask = ""
            onChanged()
        }
    }

    private func delete(_ subtask: ShenshiSubtask) async {
        actionError = await store.delete(subtask)
        if actionError == nil { onChanged() }
    }

    private func priorityTitle(_ priority: Int) -> String {
        switch priority {
        case 3: "高"
        case 2: "中"
        default: "低"
        }
    }
}

@MainActor
@Observable
final class ShenshiTaskDetailModel {

    let taskID: Int64
    let baseURL: URL
    let center: IntegrationCenter

    private(set) var detail: ShenshiTaskDetail?
    private(set) var isLoading = false
    private(set) var error: String?

    init(taskID: Int64, baseURL: URL, center: IntegrationCenter) {
        self.taskID = taskID
        self.baseURL = baseURL
        self.center = center
    }

    private var client: ShenshiClient {
        ShenshiClient(baseURL: baseURL, token: center.credential(for: "shenshi")?.bearer ?? "")
    }

    func load() async {
        isLoading = true
        error = nil
        do {
            detail = try await client.taskDetail(id: taskID)
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
            center.reportError(error, for: "shenshi")
        }
        isLoading = false
    }

    /// 返回错误文案；nil 表示已保存并刷新。
    func update(title: String, notes: String, dueDate: Date?, priority: Int) async -> String? {
        do {
            _ = try await client.updateTask(
                id: taskID,
                title: title,
                notes: notes,
                dueDate: dueDate.map(ShenshiDate.dayString(from:)),
                priority: priority
            )
            await load()
            return nil
        } catch {
            return failure(error, label: "慎始编辑任务")
        }
    }

    func toggle(_ subtask: ShenshiSubtask) async -> String? {
        do {
            try await client.setSubtaskDone(id: subtask.id, done: !subtask.done)
            await load()
            return nil
        } catch {
            return failure(error, label: "慎始于任务")
        }
    }

    func addSubtask(title: String) async -> String? {
        do {
            try await client.addSubtask(taskID: taskID, title: title)
            await load()
            return nil
        } catch {
            return failure(error, label: "慎始新增子任务")
        }
    }

    func delete(_ subtask: ShenshiSubtask) async -> String? {
        do {
            try await client.deleteSubtask(id: subtask.id)
            await load()
            return nil
        } catch {
            return failure(error, label: "慎始删除子任务")
        }
    }

    private func failure(_ error: any Error, label: String) -> String {
        let message = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        center.reportError(error, for: "shenshi")
        return "\(label)：\(message)"
    }
}

// MARK: - 清单、分组与标签

private struct ShenshiOrgView: View {

    let baseURL: URL
    let token: String

    private enum DeleteTarget: Identifiable {
        case folder(ShenshiFolder)
        case list(ShenshiList)
        case tag(ShenshiTagSummary)

        var id: String {
            switch self {
            case .folder(let folder): "folder-\(folder.id)"
            case .list(let list): "list-\(list.id)"
            case .tag(let tag): "tag-\(tag.id)"
            }
        }

        var title: String {
            switch self {
            case .folder(let folder): folder.name
            case .list(let list): list.name
            case .tag(let tag): tag.name
            }
        }

        var kindTitle: String {
            switch self {
            case .folder: "分组"
            case .list: "清单"
            case .tag: "标签"
            }
        }
    }

    @State private var folders: [ShenshiFolder] = []
    @State private var lists: [ShenshiList] = []
    @State private var tags: [ShenshiTagSummary] = []
    @State private var isLoading = false
    @State private var error: String?
    @State private var message: String?
    @State private var newFolderName = ""
    @State private var newListName = ""
    @State private var newTagName = ""
    @State private var pendingDelete: DeleteTarget?

    private var client: ShenshiClient {
        ShenshiClient(baseURL: baseURL, token: token)
    }

    var body: some View {
        List {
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

            Section {
                ForEach(folders) { folder in
                    HStack(spacing: 10) {
                        Image(systemName: folder.icon?.isEmpty == false ? folder.icon! : "folder")
                            .foregroundStyle(.secondary)
                            .frame(width: 22)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(folder.name)
                                .zmFont(.subheadline)
                            if let names = folder.lists?.map(\.name), !names.isEmpty {
                                Text(names.joined(separator: "、"))
                                    .zmFont(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 6)
                        if folder.archived == true {
                            Text("已归档")
                                .zmFont(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Button(role: .destructive) {
                            pendingDelete = .folder(folder)
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                    }
                }
                addRow(placeholder: "新建分组", text: $newFolderName) {
                    await addFolder()
                }
            } header: {
                Text("分组")
            } footer: {
                Text("分组可以嵌套；删除分组不会删除里面的任务。")
            }

            Section {
                ForEach(lists) { list in
                    HStack(spacing: 10) {
                        Image(systemName: list.icon?.isEmpty == false ? list.icon! : "list.bullet")
                            .foregroundStyle(.secondary)
                            .frame(width: 22)
                        Text(list.name)
                            .zmFont(.subheadline)
                        Spacer(minLength: 6)
                        if let count = list.taskCount, count > 0 {
                            Text("\(count) 个未完成")
                                .zmFont(.caption2, monospacedDigit: true)
                                .foregroundStyle(.secondary)
                        }
                        Button(role: .destructive) {
                            pendingDelete = .list(list)
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                    }
                }
                addRow(placeholder: "新建清单", text: $newListName) {
                    await addList()
                }
            } header: {
                Text("清单")
            } footer: {
                Text("任务只能挂在清单下；清单可以属于某个分组。")
            }

            Section {
                ForEach(tags) { tag in
                    HStack(spacing: 10) {
                        Image(systemName: "tag")
                            .foregroundStyle(.secondary)
                            .frame(width: 22)
                        Text(tag.name)
                            .zmFont(.subheadline)
                        Spacer(minLength: 6)
                        if let count = tag.taskCount, count > 0 {
                            Text("\(count) 个未完成")
                                .zmFont(.caption2, monospacedDigit: true)
                                .foregroundStyle(.secondary)
                        }
                        Button(role: .destructive) {
                            pendingDelete = .tag(tag)
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                    }
                }
                addRow(placeholder: "新建标签", text: $newTagName) {
                    await addTag()
                }
            } header: {
                Text("标签")
            }
        }
        .navigationTitle("清单、分组与标签")
        #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
        #endif
        .overlay {
            if isLoading && folders.isEmpty && lists.isEmpty && tags.isEmpty {
                ProgressView()
            }
        }
        .task { await load() }
        .refreshable { await load() }
        .confirmationDialog(
            pendingDelete.map { "删除\($0.kindTitle)「\($0.title)」？" } ?? "删除",
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("删除", role: .destructive) {
                guard let target = pendingDelete else { return }
                pendingDelete = nil
                Task { await delete(target) }
            }
            Button("取消", role: .cancel) { pendingDelete = nil }
        } message: {
            Text("删除后无法恢复；已在这些清单/标签下的任务会回到默认清单，不会被删除。")
        }
    }

    private func addRow(
        placeholder: String,
        text: Binding<String>,
        action: @escaping () async -> Void
    ) -> some View {
        HStack(spacing: 8) {
            TextField(placeholder, text: text)
                .zmPlainTextInput()
            Button {
                Task { await action() }
            } label: {
                Image(systemName: "plus.circle.fill")
            }
            .buttonStyle(.borderless)
            .disabled(text.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    private func load() async {
        isLoading = true
        error = nil
        defer { isLoading = false }
        do {
            async let foldersTask = client.folders()
            async let listsTask = client.lists()
            async let tagsTask = client.tags()
            folders = try await foldersTask
            lists = try await listsTask
            tags = try await tagsTask
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }

    private func addFolder() async {
        let name = newFolderName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        do {
            _ = try await client.createFolder(name: name)
            newFolderName = ""
            message = "分组已创建"
            error = nil
            await load()
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }

    private func addList() async {
        let name = newListName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        do {
            _ = try await client.createList(name: name)
            newListName = ""
            message = "清单已创建"
            error = nil
            await load()
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }

    private func addTag() async {
        let name = newTagName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        do {
            _ = try await client.createTag(name: name)
            newTagName = ""
            message = "标签已创建"
            error = nil
            await load()
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }

    private func delete(_ target: DeleteTarget) async {
        do {
            switch target {
            case .folder(let folder):
                try await client.deleteFolder(id: folder.id)
            case .list(let list):
                try await client.deleteList(id: list.id)
            case .tag(let tag):
                try await client.deleteTag(id: tag.id)
            }
            message = "已删除\(target.kindTitle)"
            error = nil
            await load()
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }
}

// MARK: - 每日复盘

private struct ShenshiReviewView: View {

    let baseURL: URL
    let token: String

    @State private var date = Date()
    @State private var mood = ""
    @State private var wins = ""
    @State private var blockers = ""
    @State private var tomorrow = ""
    @State private var latest: [ShenshiReview] = []
    @State private var isLoading = false
    @State private var isSaving = false
    @State private var error: String?
    @State private var message: String?

    private var client: ShenshiClient {
        ShenshiClient(baseURL: baseURL, token: token)
    }

    private var dayString: String {
        ShenshiDate.dayString(from: date)
    }

    var body: some View {
        List {
            Section {
                DatePicker("日期", selection: $date, displayedComponents: .date)
            } footer: {
                Text("每天一条复盘；同一天再次保存会覆盖原内容。")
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

            Section {
                TextField("今天感觉如何", text: $mood)
                    .zmPlainTextInput()
                TextField("做得好的事", text: $wins, axis: .vertical)
                    .lineLimit(2...5)
                TextField("卡住的地方", text: $blockers, axis: .vertical)
                    .lineLimit(2...5)
                TextField("明天最重要的一件事", text: $tomorrow, axis: .vertical)
                    .lineLimit(2...5)
            } header: {
                Text("\(dayString) 的复盘")
            }

            if !latest.isEmpty {
                Section {
                    ForEach(latest) { review in
                        Button {
                            date = ShenshiDate.day(from: review.date) ?? date
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(review.date)
                                    .zmFont(.caption2, monospacedDigit: true)
                                    .foregroundStyle(.secondary)
                                Text(
                                    [review.mood, review.wins, review.tomorrow]
                                        .compactMap { $0 }
                                        .filter { !$0.isEmpty }
                                        .joined(separator: " · ")
                                )
                                .zmFont(.caption)
                                .foregroundStyle(.primary)
                                .lineLimit(2)
                            }
                            .padding(.vertical, 2)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    Text("最近复盘")
                }
            }
        }
        .navigationTitle("每日复盘")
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
        .overlay {
            if isLoading {
                ProgressView()
            }
        }
        .task(id: dayString) { await loadReview() }
        .task { await loadLatest() }
    }

    private func loadReview() async {
        isLoading = true
        error = nil
        message = nil
        defer { isLoading = false }
        do {
            let review = try await client.review(date: dayString)
            mood = review.mood ?? ""
            wins = review.wins ?? ""
            blockers = review.blockers ?? ""
            tomorrow = review.tomorrow ?? ""
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }

    private func loadLatest() async {
        do {
            latest = try await client.reviews(limit: 20)
        } catch {
            // 最近列表失败不阻塞当天编辑。
        }
    }

    private func save() async {
        isSaving = true
        error = nil
        message = nil
        defer { isSaving = false }
        do {
            _ = try await client.saveReview(
                date: dayString,
                mood: mood,
                wins: wins,
                blockers: blockers,
                tomorrow: tomorrow
            )
            message = "已保存 \(dayString) 的复盘"
            await loadLatest()
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }
}
