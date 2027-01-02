import PhotosUI
import SwiftUI
import ZhongmiaoCore
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

struct QingyeScreen: View {

    @Environment(AppModel.self) private var model
    /// 点通知进来时要定位到的那一天。
    @Environment(\.nativeTarget) private var nativeTarget

    let service: ServiceDefinition
    let baseURL: URL
    let definition: IntegrationDefinition

    @State private var store: QingyeModel
    @State private var showCredential = false
    /// 点通知进来时要定位到的分组（「今天」「明天」…）。
    @State private var focusSection: String?
    @State private var showAddPlant = false
    @State private var guideTarget: GuideTarget?
    @State private var editPlant: QingyePlant?
    @State private var pendingDelete: QingyePlant?
    @State private var actionError: String?

    init(
        service: ServiceDefinition,
        baseURL: URL,
        definition: IntegrationDefinition,
        center: IntegrationCenter
    ) {
        self.service = service
        self.baseURL = baseURL
        self.definition = definition
        _store = State(initialValue: QingyeModel(service: service, baseURL: baseURL, center: center))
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
                            error: store.error ?? store.center.lastErrors["qingye"],
                            onConfigure: { showCredential = true },
                            onRetry: { Task { await store.refresh() } },
                            isOffline: !model.network.isOnline
                        )
                        .listRowInsets(EdgeInsets())
                    }
                }

                if !store.center.drafts(for: "qingye").isEmpty {
                    Section {
                        IntegrationOfflineDraftBanner(drafts: store.center.drafts(for: "qingye")) {
                            Task {
                                await store.center.flushOfflineDrafts()
                                await store.refresh()
                            }
                        }
                    } footer: {
                        Text("离线期间的养护、任务完成与推迟先存在本机，联网后自动写回青野。")
                    }
                }

                if let actionError {
                    Section {
                        Text(actionError)
                            .zmFont(.caption)
                            .foregroundStyle(.red)
                    }
                }

                Section {
                    roomChips
                        .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
                }

                if store.snapshot == nil && store.isLoading {
                    Section {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("正在读取青野…").foregroundStyle(.secondary)
                        }
                    }
                }

                if store.snapshot != nil {
                    taskSections
                    plantSections

                    Section {
                        NavigationLink {
                            QingyeAllTasksView(baseURL: baseURL, plants: store.plants)
                        } label: {
                            Label("全部任务", systemImage: "checklist")
                        }
                        NavigationLink {
                            QingyeCareLogView(baseURL: baseURL, plants: store.plants)
                        } label: {
                            Label("养护日志", systemImage: "clock.arrow.circlepath")
                        }
                        NavigationLink {
                            QingyeRoomManagerView(baseURL: baseURL) {
                                Task { await store.refresh() }
                            }
                        } label: {
                            Label("房间管理", systemImage: "door.left.hand.open")
                        }
                        NavigationLink {
                            QingyeDiaryGalleryView(
                                baseURL: baseURL,
                                plants: store.plants
                            )
                        } label: {
                            Label("养护照片", systemImage: "photo.on.rectangle")
                        }
                        NavigationLink {
                            QingyeSettingsView(store: store)
                        } label: {
                            Label("提醒与摘要", systemImage: "bell.badge")
                        }
                        NavigationLink {
                            QingyeWeatherView(baseURL: baseURL)
                        } label: {
                            Label("天气与养护建议", systemImage: "cloud.sun")
                        }
                        NavigationLink {
                            QingyeImportView(baseURL: baseURL) {
                                Task { await store.refresh() }
                            }
                        } label: {
                            Label("CSV 批量与植物库导入", systemImage: "square.and.arrow.down")
                        }
                    } footer: {
                        Text("任务全量、养护日志筛选、房间增删改、养护照片、提醒摘要、天气建议与 CSV/植物库导入已可在原生完成。")
                    }
                }
            }
            .onChange(of: focusSection) { _, newValue in
                guard let newValue else { return }
                withAnimation(.easeInOut(duration: 0.2)) {
                    proxy.scrollTo(newValue, anchor: .top)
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
                    showAddPlant = true
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("添加植物")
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
        .refreshWhenIntegrationReady(center: store.center, serviceID: "qingye") {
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
        .sheet(isPresented: $showAddPlant) {
            QingyeAddPlantSheet(rooms: store.rooms) { draft in
                await createPlant(draft)
            }
        }
        .sheet(item: $editPlant) { plant in
            QingyeAddPlantSheet(rooms: store.rooms, plant: plant) { draft in
                await store.updatePlant(plant, draft: draft)
            }
        }
        .confirmationDialog(
            "删除植物",
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            ),
            presenting: pendingDelete
        ) { plant in
            Button("删除", role: .destructive) {
                Task { actionError = await store.deletePlant(plant) }
            }
            Button("取消", role: .cancel) {}
        } message: { plant in
            Text("「\(plant.name)」及其养护任务会从青野集移除。")
        }
        .sheet(item: $guideTarget) { target in
            QingyeCareGuideSheet(plantID: target.plantID, plantName: target.name, baseURL: baseURL)
        }
    }

    /// 返回错误文案；nil 表示已成功创建。失败时由表单保留输入并展示原因。
    private func createPlant(_ draft: QingyePlantDraft) async -> String? {
        do {
            var plant = try await QingyeClient(baseURL: baseURL).createPlant(draft)
            if let photo = draft.photoData {
                plant = try await QingyeClient(baseURL: baseURL).uploadPlantPhoto(id: plant.id, imageData: photo)
            }
            await store.apply(created: plant)
            store.expandedPlantID = plant.id
            return nil
        } catch {
            return (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }

    private var bannerState: IntegrationCenter.CredentialState? {
        let state = store.center.state(for: "qingye")
        if state.isUsable && store.error == nil { return nil }
        return state
    }

    /// 点通知进来时定位到那一天的养护分组。
    private func focusTarget() {
        guard let target = nativeTarget, target.kind == "care" else { return }
        guard let day = QiansiLocalDate.parse(target.identifier) else { return }
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today)
        let targetDay = calendar.startOfDay(for: day)
        store.focusDate = targetDay
        if targetDay < today {
            focusSection = "逾期"
        } else if targetDay == today {
            focusSection = "今天"
        } else if targetDay == tomorrow {
            focusSection = "明天"
        } else {
            // 更远的日期会单独列一组，放在最上面，不用滚。
            focusSection = nil
        }
    }

    private var metrics: some View {
        HStack(spacing: 10) {
            metric("今日", value: store.todayTasks.count, tint: .accentColor)
            metric("逾期", value: store.overdueTasks.count, tint: .red)
            metric("植物", value: store.plantCount, tint: .green)
        }
    }

    private func metric(_ title: String, value: Int, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .zmFont(.caption2)
                .foregroundStyle(.secondary)
            Text("\(value)")
                .zmFont(.title3, weight: .semibold, monospacedDigit: true)
                .foregroundStyle(tint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var roomChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                chip(title: "全部", selected: store.selectedRoomID == nil) {
                    store.selectedRoomID = nil
                }
                ForEach(store.rooms) { room in
                    chip(title: room.name, selected: store.selectedRoomID == room.id) {
                        store.selectedRoomID = store.selectedRoomID == room.id ? nil : room.id
                    }
                }
            }
        }
    }

    private func chip(title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .zmFont(.caption, weight: .medium)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .foregroundStyle(selected ? Color.white : Color.secondary)
                .background(selected ? Color.accentColor : Color.secondary.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var taskSections: some View {
        if !store.focusTasks.isEmpty {
            taskSection(store.focusDayLabel, tasks: store.focusTasks, focused: true)
        }
        taskSection("逾期", tasks: store.overdueTasks, highlight: true)
        taskSection("今天", tasks: store.todayTasks, focused: focusSection == "今天")
        taskSection("明天", tasks: store.tomorrowTasks, focused: focusSection == "明天")
        taskSection("以后", tasks: store.laterTasks, focused: focusSection == "以后")
    }

    @ViewBuilder
    private func taskSection(
        _ title: String,
        tasks: [QingyeTask],
        highlight: Bool = false,
        focused: Bool = false
    ) -> some View {
        if !tasks.isEmpty {
            Section {
                ForEach(tasks) { task in
                    QingyeTaskRow(
                        task: task,
                        expanded: store.expandedTaskID == task.id,
                        busy: store.busyTaskIDs.contains(task.id),
                        onToggle: {
                            withAnimation(.easeInOut(duration: 0.15)) {
                                store.expandedTaskID = store.expandedTaskID == task.id ? nil : task.id
                            }
                        },
                        onComplete: { note in
                            Task {
                                await store.complete(task, note: note, isOffline: !model.network.isOnline)
                            }
                        },
                        onPostpone: { days, note in
                            Task {
                                await store.postpone(
                                    task,
                                    days: days,
                                    note: note,
                                    isOffline: !model.network.isOnline
                                )
                            }
                        }
                    )
                }
            } header: {
                HStack(spacing: 5) {
                    if highlight { Circle().fill(Color.red).frame(width: 6, height: 6) }
                    Text(title).fontWeight(focused ? .semibold : .regular)
                    if focused {
                        Image(systemName: "scope")
                            .zmFont(.caption2)
                            .foregroundStyle(.tint)
                    }
                }
            }
            .id(title)
        }
    }

    @ViewBuilder
    private var plantSections: some View {
        ForEach(Array(store.roomGroups.enumerated()), id: \.offset) { _, group in
            Section {
                ForEach(group.plants) { plant in
                    QingyePlantRow(
                        plant: plant,
                        tasks: store.tasks(for: plant.id),
                        logs: store.logs(for: plant.id),
                        expanded: store.expandedPlantID == plant.id,
                        busy: store.busyPlantIDs.contains(plant.id),
                        onToggle: {
                            withAnimation(.easeInOut(duration: 0.15)) {
                                store.expandedPlantID = store.expandedPlantID == plant.id ? nil : plant.id
                            }
                        },
                        onCare: { type, title in
                            Task {
                                await store.recordCare(
                                    plant: plant,
                                    type: type,
                                    title: title,
                                    isOffline: !model.network.isOnline
                                )
                            }
                        },
                        onGuide: {
                            guideTarget = GuideTarget(plantID: plant.id, name: plant.name)
                        },
                        onEdit: {
                            editPlant = plant
                        },
                        onDelete: {
                            pendingDelete = plant
                        }
                    )
                }
            } header: {
                Text(group.room?.name ?? "未分房")
            }
        }
    }
}

private struct QingyeTaskRow: View {

    let task: QingyeTask
    let expanded: Bool
    let busy: Bool
    let onToggle: () -> Void
    let onComplete: (String) -> Void
    let onPostpone: (Int, String) -> Void

    @State private var note = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: onToggle) {
                HStack(spacing: 10) {
                    Image(systemName: task.typeSymbol)
                        .zmFont(.footnote, weight: .semibold)
                        .foregroundStyle(.green)
                        .frame(width: 22)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(task.plant?.name ?? "植物")
                            .zmFont(.subheadline, weight: .medium)
                        Text("\(task.title) · \(task.intervalDays) 天")
                            .zmFont(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 6)

                    Text(QingyeDue.label(task.nextDue))
                        .zmFont(.caption2, weight: .medium)
                        .foregroundStyle(task.nextDue < Calendar.current.startOfDay(for: .now) ? .red : .secondary)

                    if busy {
                        ProgressView().controlSize(.mini)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded {
                VStack(alignment: .leading, spacing: 7) {
                    if let last = task.lastDoneAt {
                        Text("上次：\(last.formatted(.dateTime.month().day()))")
                            .zmFont(.caption2)
                            .foregroundStyle(.tertiary)
                    }

                    TextField("备注（可选）", text: $note)
                        .zmFont(.caption)
                        .textFieldStyle(.roundedBorder)

                    HStack(spacing: 8) {
                        Button("完成") {
                            onComplete(note)
                            note = ""
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)

                        Button("推迟 1 天") { onPostpone(1, note) }
                            .buttonStyle(.bordered)
                            .controlSize(.small)

                        Button("推迟 3 天") { onPostpone(3, note) }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                }
                .padding(.leading, 32)
                .transition(.opacity)
            }
        }
        .padding(.vertical, 2)
    }
}

private struct QingyePlantRow: View {

    let plant: QingyePlant
    let tasks: [QingyeTask]
    let logs: [QingyeCareLog]
    let expanded: Bool
    let busy: Bool
    let onToggle: () -> Void
    let onCare: (String, String) -> Void
    let onGuide: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: onToggle) {
                HStack(spacing: 10) {
                    Image(systemName: "leaf.fill")
                        .zmFont(.footnote)
                        .foregroundStyle(.green)
                        .frame(width: 22)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(plant.name)
                            .zmFont(.subheadline)
                        Text(plant.species.flatMap { $0.isEmpty ? nil : $0 } ?? plant.location ?? "植物")
                            .zmFont(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 6)
                    if busy {
                        ProgressView().controlSize(.mini)
                    } else {
                        Text("\(tasks.count) 项")
                            .zmFont(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded {
                VStack(alignment: .leading, spacing: 7) {
                    if let location = plant.location, !location.isEmpty {
                        Label(location, systemImage: "mappin.and.ellipse")
                            .zmFont(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    if let light = plant.lightReq, !light.isEmpty {
                        Label(light, systemImage: "sun.max")
                            .zmFont(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    if let acquired = plant.acquiredDate {
                        Label("入手于 " + acquired.formatted(.dateTime.year().month().day()), systemImage: "calendar")
                            .zmFont(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    if let note = plant.note, !note.isEmpty {
                        Text(note)
                            .zmFont(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    if !tasks.isEmpty {
                        Text("待办：" + tasks.map(\.title).joined(separator: "、"))
                            .zmFont(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    if !logs.isEmpty {
                        Text("最近：" + logs.map { "\($0.title) \($0.at.formatted(.dateTime.month().day()))" }.joined(separator: " · "))
                            .zmFont(.caption2)
                            .foregroundStyle(.tertiary)
                    }

                    HStack(spacing: 8) {
                        Button("浇水") { onCare("water", "浇水") }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        Button("施肥") { onCare("fertilize", "施肥") }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        Button("养护指南") { onGuide() }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }

                    HStack(spacing: 12) {
                        Button {
                            onEdit()
                        } label: {
                            Label("编辑", systemImage: "square.and.pencil")
                                .zmFont(.caption)
                        }
                        Button(role: .destructive) {
                            onDelete()
                        } label: {
                            Label("删除", systemImage: "trash")
                                .zmFont(.caption)
                        }
                    }
                    .buttonStyle(.plain)
                }
                .padding(.leading, 32)
                .transition(.opacity)
            }
        }
        .padding(.vertical, 2)
    }
}

/// 要看养护指南的植物。
struct GuideTarget: Identifiable {
    let plantID: Int
    let name: String
    var id: Int { plantID }
}

/// 新建植物。
private struct QingyeAddPlantSheet: View {

    @Environment(\.dismiss) private var dismiss

    let rooms: [QingyeRoom]
    /// 传入时为编辑，nil 为新建。
    let plant: QingyePlant?
    /// 返回错误文案；nil 表示保存成功。
    let onSubmit: (QingyePlantDraft) async -> String?

    @State private var name: String
    @State private var species: String
    @State private var roomID: Int
    @State private var location: String
    @State private var light: String
    @State private var note: String
    @State private var acquired: Date
    @State private var hasAcquiredDate: Bool
    @State private var photo: String
    @State private var attributes: String
    @State private var pickedPhoto: PhotosPickerItem? = nil
    @State private var photoData: Data? = nil
    @State private var submit = FormSubmitState()

    init(
        rooms: [QingyeRoom],
        plant: QingyePlant? = nil,
        onSubmit: @escaping (QingyePlantDraft) async -> String?
    ) {
        self.rooms = rooms
        self.plant = plant
        self.onSubmit = onSubmit
        _name = State(initialValue: plant?.name ?? "")
        _species = State(initialValue: plant?.species ?? "")
        _roomID = State(initialValue: plant?.roomId ?? 0)
        _location = State(initialValue: plant?.location ?? "")
        _light = State(initialValue: plant?.lightReq ?? "")
        _note = State(initialValue: plant?.note ?? "")
        _acquired = State(initialValue: plant?.acquiredDate ?? Date())
        _hasAcquiredDate = State(initialValue: plant?.acquiredDate != nil)
        _photo = State(initialValue: plant?.photo ?? "")
        _attributes = State(initialValue: plant?.attributes ?? "")
    }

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

                Section("植物") {
                    TextField("名字", text: $name)
                        .accessibilityIdentifier("qingye.plantName")
                    TextField("品种（可留空）", text: $species)
                    Picker("房间", selection: $roomID) {
                        Text("未分房").tag(0)
                        ForEach(rooms) { room in
                            Text(room.name).tag(room.id)
                        }
                    }
                }

                Section("照片") {
                    let hasPhoto = photoData != nil
                    PhotosPicker(selection: $pickedPhoto, matching: .images) {
                        Label(hasPhoto ? "选择照片" : "重新选择", systemImage: "photo")
                    }
                    .onChange(of: pickedPhoto) { _, item in
                        guard let item else { return }
                        Task {
                            photoData = try? await item.loadTransferable(type: Data.self)
                        }
                    }
                    if let photoData, let preview = PlatformImage(data: photoData) {
                        preview
                            .frame(maxHeight: 180)
                    }
                }

                Section("养护条件") {
                    TextField("位置（可留空）", text: $location)
                    TextField("光照需求（可留空）", text: $light)
                    Toggle("记下入手日期", isOn: $hasAcquiredDate)
                    if hasAcquiredDate {
                        DatePicker("入手日期", selection: $acquired, displayedComponents: .date)
                    }
                }

                Section("备注") {
                    TextField("备注（可留空）", text: $note, axis: .vertical)
                        .lineLimit(2...5)
                }
            }
            .navigationTitle(plant == nil ? "添加植物" : "编辑植物")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(plant == nil ? "添加" : "保存") {
                        let draft = QingyePlantDraft(
                            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                            species: species.trimmingCharacters(in: .whitespacesAndNewlines),
                            roomID: roomID,
                            note: note.trimmingCharacters(in: .whitespacesAndNewlines),
                            location: location.trimmingCharacters(in: .whitespacesAndNewlines),
                            lightRequirement: light.trimmingCharacters(in: .whitespacesAndNewlines),
                            acquiredDate: hasAcquiredDate ? Self.dayString(acquired) : "",
                            photo: photo,
                            attributes: attributes,
                            photoData: photoData.flatMap { ImageTranscoder.jpegData(from: $0, maxPixelSize: 1600) }
                        )
                        Task {
                            if await submit.run({ await onSubmit(draft) }) {
                                dismiss()
                            }
                        }
                    }
                    .disabled(submit.isSaving || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private static func dayString(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}

/// 植物库的养护说明。
private struct QingyeCareGuideSheet: View {

    @Environment(\.dismiss) private var dismiss

    let plantID: Int
    let plantName: String
    let baseURL: URL

    @State private var guide: QingyeCareGuide?
    @State private var isLoading = true
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Group {
                if isLoading {
                    ProgressView("正在查植物库…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let error {
                    LoadFailureView(title: "养护指南读不出来", detail: error) {
                        Task { await loadGuide() }
                    }
                } else if let guide {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            if let name = guide.name, !name.isEmpty {
                                Text(name).zmFont(.headline)
                            }
                            if let alias = guide.alias, !alias.isEmpty {
                                Text(alias)
                                    .zmFont(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            if let text = guide.guide, !text.isEmpty {
                                Text(text)
                                    .zmFont(.callout)
                                    .textSelection(.enabled)
                            }
                            if let link = guide.link, !link.isEmpty, let url = URL(string: link) {
                                Link("查看来源", destination: url)
                                    .zmFont(.caption)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                    }
                } else {
                    ContentUnavailableView(
                        "植物库里还没有它",
                        systemImage: "leaf",
                        description: Text("「\(plantName)」还没匹配到养护说明。")
                    )
                }
            }
            .navigationTitle("养护指南")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .task {
            await loadGuide()
        }
    }

    private func loadGuide() async {
        isLoading = true
        error = nil
        do {
            guide = try await QingyeClient(baseURL: baseURL).careGuide(plantID: plantID)
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
        isLoading = false
    }
}

private enum QingyeDue {
    static func label(_ date: Date) -> String {
        let days = QiansiLocalDate.daysUntil(date)
        return switch days {
        case ..<0: "逾期 \(-days) 天"
        case 0: "今天"
        case 1: "明天"
        default: "\(days) 天后"
        }
    }
}

// MARK: - 全部任务与养护日志

/// 全量任务：包含已停用的历史任务，可按植物与状态筛选。
private struct QingyeAllTasksView: View {

    let baseURL: URL
    let plants: [QingyePlant]

    @State private var tasks: [QingyeTask] = []
    @State private var isLoading = false
    @State private var error: String?
    @State private var plantID: Int?
    @State private var includeInactive = false

    private var filtered: [QingyeTask] {
        tasks
            .filter { plantID == nil || $0.plantId == plantID }
            .sorted { $0.nextDue < $1.nextDue }
    }

    var body: some View {
        List {
            Section {
                Picker("植物", selection: $plantID) {
                    Text("全部植物").tag(nil as Int?)
                    ForEach(plants) { plant in
                        Text(plant.name).tag(plant.id as Int?)
                    }
                }
                Toggle("包含已停用", isOn: $includeInactive)
            }

            if let error {
                Section {
                    Text(error).zmFont(.caption).foregroundStyle(.red)
                }
            }

            if filtered.isEmpty {
                Section {
                    if isLoading {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("正在读取任务…").foregroundStyle(.secondary)
                        }
                    } else {
                        EmptyStateView(
                            symbol: "checklist",
                            title: "没有任务",
                            message: "当前筛选下没有符合条件的任务。"
                        )
                        .listRowBackground(Color.clear)
                    }
                }
            } else {
                Section {
                    ForEach(filtered) { task in
                        HStack(spacing: 10) {
                            Image(systemName: task.typeSymbol)
                                .zmFont(.footnote, weight: .semibold)
                                .foregroundStyle(task.active ? Color.green : Color.secondary)
                                .frame(width: 22)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(task.plant?.name ?? "植物")
                                    .zmFont(.subheadline, weight: .medium)
                                Text("\(task.title) · \(task.intervalDays) 天")
                                    .zmFont(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 6)
                            VStack(alignment: .trailing, spacing: 2) {
                                Text(task.active ? QingyeDue.label(task.nextDue) : "已停用")
                                    .zmFont(.caption2, weight: .medium)
                                    .foregroundStyle(task.active ? Color.secondary : Color.secondary.opacity(0.7))
                                if let last = task.lastDoneAt {
                                    Text("上次 " + last.formatted(.dateTime.month().day()))
                                        .zmFont(.caption2)
                                        .foregroundStyle(.tertiary)
                                }
                            }
                        }
                    }
                } header: {
                    Text("\(filtered.count) 项")
                }
            }
        }
        .navigationTitle("全部任务")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task(id: includeInactive) {
            await load()
        }
        .refreshable { await load() }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            tasks = try await QingyeClient(baseURL: baseURL).tasks(includeDone: includeInactive)
            error = nil
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }
}

/// 养护日志全量：按植物与类型筛选，最近 200 条。
private struct QingyeCareLogView: View {

    let baseURL: URL
    let plants: [QingyePlant]

    @State private var logs: [QingyeCareLog] = []
    @State private var isLoading = false
    @State private var error: String?
    @State private var plantID: Int?
    @State private var type = ""

    private var types: [String] {
        Array(Set(logs.map(\.type))).sorted()
    }

    private var filtered: [QingyeCareLog] {
        logs
            .filter { plantID == nil || $0.plantId == plantID }
            .filter { type.isEmpty || $0.type == type }
            .sorted { $0.at > $1.at }
    }

    private var groups: [(day: Date, items: [QingyeCareLog])] {
        let grouped = Dictionary(grouping: filtered) {
            Calendar.current.startOfDay(for: $0.at)
        }
        return grouped.keys.sorted(by: >).map { ($0, grouped[$0] ?? []) }
    }

    var body: some View {
        List {
            Section {
                Picker("植物", selection: $plantID) {
                    Text("全部植物").tag(nil as Int?)
                    ForEach(plants) { plant in
                        Text(plant.name).tag(plant.id as Int?)
                    }
                }
                Picker("类型", selection: $type) {
                    Text("全部类型").tag("")
                    ForEach(types, id: \.self) { raw in
                        Text(QingyeCareType.label(raw)).tag(raw)
                    }
                }
            }

            if let error {
                Section {
                    Text(error).zmFont(.caption).foregroundStyle(.red)
                }
            }

            if filtered.isEmpty {
                Section {
                    if isLoading {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("正在读取养护日志…").foregroundStyle(.secondary)
                        }
                    } else {
                        EmptyStateView(
                            symbol: "clock.arrow.circlepath",
                            title: "没有养护记录",
                            message: "当前筛选下没有符合条件的记录。"
                        )
                        .listRowBackground(Color.clear)
                    }
                }
            } else {
                ForEach(Array(groups.enumerated()), id: \.offset) { _, group in
                    Section {
                        ForEach(group.items) { log in
                            HStack(spacing: 10) {
                                Image(systemName: QingyeCareType.symbol(log.type))
                                    .zmFont(.footnote, weight: .semibold)
                                    .foregroundStyle(.green)
                                    .frame(width: 22)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(log.title.isEmpty ? QingyeCareType.label(log.type) : log.title)
                                        .zmFont(.subheadline)
                                    Text(log.plant?.name ?? log.plantNameFallback(plants))
                                        .zmFont(.caption)
                                        .foregroundStyle(.secondary)
                                    if let note = log.note, !note.isEmpty {
                                        Text(note)
                                            .zmFont(.caption2)
                                            .foregroundStyle(.tertiary)
                                    }
                                }
                                Spacer(minLength: 6)
                                Text(log.at.formatted(.dateTime.hour().minute()))
                                    .zmFont(.caption2, monospacedDigit: true)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    } header: {
                        Text(group.day.formatted(.dateTime.month().day().weekday(.abbreviated)))
                    }
                }
            }
        }
        .navigationTitle("养护日志")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task {
            await load()
        }
        .refreshable { await load() }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            logs = try await QingyeClient(baseURL: baseURL).careLogs(limit: 200)
            error = nil
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }
}

private enum QingyeCareType {
    static func label(_ type: String) -> String {
        switch type {
        case "water": "浇水"
        case "fertilize": "施肥"
        case "mist": "喷雾"
        case "repot": "换盆"
        case "prune": "修剪"
        case "clean": "清洁"
        case "pesticide": "除虫"
        default: type.isEmpty ? "养护" : type
        }
    }

    static func symbol(_ type: String) -> String {
        switch type {
        case "water": "drop"
        case "fertilize": "leaf"
        case "mist": "cloud.drizzle"
        case "repot": "arrow.up.right.square"
        case "prune": "scissors"
        case "clean": "sparkles"
        case "pesticide": "ant"
        default: "ellipsis.circle"
        }
    }
}

private extension QingyeCareLog {
    /// 日志若没带 plant 对象，用列表里加载到的植物名兜底。
    func plantNameFallback(_ plants: [QingyePlant]) -> String {
        plants.first { $0.id == plantId }?.name ?? "植物"
    }
}

// MARK: - 房间管理

private struct QingyeRoomManagerView: View {

    let baseURL: URL
    let onChange: () -> Void

    @State private var rooms: [QingyeRoom] = []
    @State private var isLoading = false
    @State private var error: String?
    @State private var editor: RoomEditorTarget?
    @State private var pendingDelete: QingyeRoom?

    private struct RoomEditorTarget: Identifiable {
        let id = UUID()
        var room: QingyeRoom?
    }

    var body: some View {
        List {
            if let error {
                Section {
                    Text(error).zmFont(.caption).foregroundStyle(.red)
                }
            }

            Section {
                ForEach(rooms) { room in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(room.name).zmFont(.subheadline)
                            Text(room.isOutdoor == true ? "室外" : "室内")
                                .zmFont(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if let count = room.count {
                            Text("\(count) 株")
                                .zmFont(.caption2, monospacedDigit: true)
                                .foregroundStyle(.secondary)
                        }
                        Menu {
                            Button {
                                editor = RoomEditorTarget(room: room)
                            } label: {
                                Label("编辑", systemImage: "square.and.pencil")
                            }
                            Button(role: .destructive) {
                                pendingDelete = room
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle").foregroundStyle(.secondary)
                        }
                    }
                }
            } footer: {
                Text("有植物的房间不能直接删除，先把植物移到别的房间。")
            }
        }
        .navigationTitle("房间管理")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .overlay {
            if isLoading && rooms.isEmpty {
                ProgressView()
            }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    editor = RoomEditorTarget(room: nil)
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("新建房间")
            }
        }
        .task { await load() }
        .refreshable { await load() }
        .sheet(item: $editor) { target in
            QingyeRoomEditorSheet(room: target.room) { name, outdoor in
                await save(target.room, name: name, isOutdoor: outdoor)
            }
        }
        .confirmationDialog(
            "删除房间",
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            ),
            presenting: pendingDelete
        ) { room in
            Button("删除", role: .destructive) {
                Task { await delete(room) }
            }
            Button("取消", role: .cancel) {}
        } message: { room in
            Text("「\(room.name)」下的植物需要先移走，否则服务端会拒绝删除。")
        }
    }

    private func client() -> QingyeClient {
        QingyeClient(baseURL: baseURL)
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            rooms = try await client().rooms()
            error = nil
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }

    private func save(_ room: QingyeRoom?, name: String, isOutdoor: Bool) async -> String? {
        do {
            if let room {
                _ = try await client().updateRoom(
                    id: room.id,
                    name: name,
                    isOutdoor: isOutdoor,
                    sort: room.sort ?? 0,
                    icon: room.icon ?? ""
                )
            } else {
                _ = try await client().createRoom(
                    name: name,
                    isOutdoor: isOutdoor,
                    sort: rooms.count,
                    icon: ""
                )
            }
            await load()
            onChange()
            return nil
        } catch {
            return (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }

    private func delete(_ room: QingyeRoom) async {
        do {
            try await client().deleteRoom(id: room.id)
            await load()
            onChange()
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }
}

private struct QingyeRoomEditorSheet: View {

    @Environment(\.dismiss) private var dismiss

    let room: QingyeRoom?
    let onSave: (String, Bool) async -> String?

    @State private var name: String
    @State private var isOutdoor: Bool
    @State private var isSaving = false
    @State private var error: String?

    init(room: QingyeRoom?, onSave: @escaping (String, Bool) async -> String?) {
        self.room = room
        self.onSave = onSave
        _name = State(initialValue: room?.name ?? "")
        _isOutdoor = State(initialValue: room?.isOutdoor ?? false)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("房间名称", text: $name)
                        .zmPlainTextInput()
                    Toggle("室外空间", isOn: $isOutdoor)
                }
                if let error {
                    Section {
                        Text(error).zmFont(.caption).foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle(room == nil ? "新建房间" : "编辑房间")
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
        let message = await onSave(
            name.trimmingCharacters(in: .whitespacesAndNewlines),
            isOutdoor
        )
        if let message {
            error = message
        } else {
            dismiss()
        }
    }
}

// MARK: - 养护照片

private struct QingyeDiaryGalleryView: View {

    let baseURL: URL
    let plants: [QingyePlant]

    @State private var items: [QingyeDiary] = []
    @State private var page = 1
    @State private var total = 0
    @State private var isLoading = false
    @State private var error: String?
    @State private var showUpload = false
    @State private var selected: QingyeDiary?

    private let columns = [GridItem(.adaptive(minimum: 108), spacing: 8)]

    var body: some View {
        ScrollView {
            if let error {
                Text(error)
                    .zmFont(.caption)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal)
            }

            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(items) { diary in
                    Button {
                        selected = diary
                    } label: {
                        photoCell(diary)
                    }
                    .buttonStyle(.plain)
                }

                if items.count < total {
                    Button {
                        Task { await load(page: page + 1) }
                    } label: {
                        Label("加载更多", systemImage: "arrow.down.circle")
                            .zmFont(.caption)
                            .frame(maxWidth: .infinity, minHeight: 80)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal)
        }
        .overlay {
            if isLoading && items.isEmpty {
                ProgressView()
            } else if items.isEmpty && !isLoading {
                ContentUnavailableView(
                    "还没有养护照片",
                    systemImage: "photo.on.rectangle",
                    description: Text("点右上角 + 上传第一张。")
                )
            }
        }
        .navigationTitle("养护照片")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showUpload = true
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("上传养护照片")
            }
        }
        .task {
            if items.isEmpty { await load(page: 1) }
        }
        .refreshable { await load(page: 1) }
        .sheet(isPresented: $showUpload) {
            QingyePhotoUploadSheet(plants: plants, baseURL: baseURL) {
                await load(page: 1)
            }
        }
        .sheet(item: $selected) { diary in
            QingyePhotoDetailSheet(diary: diary, baseURL: baseURL) {
                items.removeAll { $0.id == diary.id }
                selected = nil
                total = max(0, total - 1)
            }
        }
    }

    private func photoCell(_ diary: QingyeDiary) -> some View {
        ZStack(alignment: .bottomLeading) {
            Group {
                if let url = ServiceAssetURL.resolve(diary.image, baseURL: baseURL) {
                    AsyncImage(url: url) { phase in
                        if case .success(let image) = phase {
                            image.resizable().scaledToFill()
                        } else {
                            Rectangle().fill(.quaternary.opacity(0.35))
                        }
                    }
                } else {
                    Rectangle().fill(.quaternary.opacity(0.35))
                }
            }
            .frame(height: 108)
            .frame(maxWidth: .infinity)
            .clipped()

            VStack(alignment: .leading, spacing: 1) {
                if let name = diary.plant?.name {
                    Text(name).zmFont(.caption2, weight: .semibold)
                }
                if let taken = diary.takenAt {
                    Text(taken.formatted(.dateTime.month().day()))
                        .zmFont(.caption2)
                }
            }
            .foregroundStyle(.white)
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.black.opacity(0.35))
        }
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func load(page requested: Int) async {
        isLoading = true
        defer { isLoading = false }
        do {
            let result = try await QingyeClient(baseURL: baseURL).diaries(page: requested, pageSize: 30)
            if requested == 1 {
                items = result.list
            } else {
                let known = Set(items.map(\.id))
                items += result.list.filter { !known.contains($0.id) }
            }
            page = requested
            total = result.total ?? items.count
            error = nil
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }
}

private struct QingyePhotoUploadSheet: View {

    @Environment(\.dismiss) private var dismiss

    let plants: [QingyePlant]
    let baseURL: URL
    let onUploaded: () async -> Void

    @State private var plantID: Int
    @State private var caption = ""
    @State private var picked: PhotosPickerItem?
    @State private var imageData: Data?
    @State private var isSaving = false
    @State private var error: String?

    init(plants: [QingyePlant], baseURL: URL, onUploaded: @escaping () async -> Void) {
        self.plants = plants
        self.baseURL = baseURL
        self.onUploaded = onUploaded
        _plantID = State(initialValue: plants.first?.id ?? 0)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("植物", selection: $plantID) {
                        ForEach(plants) { plant in
                            Text(plant.name).tag(plant.id)
                        }
                    }
                    let hasImage = imageData != nil
                    PhotosPicker(selection: $picked, matching: .images) {
                        Label(
                            hasImage ? "重新选择照片" : "选择照片",
                            systemImage: "photo"
                        )
                    }
                    .onChange(of: picked) { _, item in
                        Task { await loadPicked(item) }
                    }
                    TextField("说明（可选）", text: $caption)
                        .zmPlainTextInput()
                }

                if let imageData, let preview = PlatformImage(data: imageData) {
                    Section("预览") {
                        preview
                            .frame(maxHeight: 220)
                    }
                }

                if let error {
                    Section {
                        Text(error).zmFont(.caption).foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("上传养护照片")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isSaving ? "上传中…" : "上传") {
                        Task { await upload() }
                    }
                    .disabled(isSaving || imageData == nil || plantID == 0)
                }
            }
        }
    }

    private func loadPicked(_ item: PhotosPickerItem?) async {
        guard let item else { return }
        do {
            imageData = try await item.loadTransferable(type: Data.self)
            error = nil
        } catch {
            self.error = "照片读取失败：\(error.localizedDescription)"
        }
    }

    private func upload() async {
        guard !isSaving, let imageData, plantID != 0 else { return }
        guard let jpeg = ImageTranscoder.jpegData(from: imageData) else {
            error = "这张图片无法转码成 JPEG"
            return
        }
        isSaving = true
        error = nil
        defer { isSaving = false }
        do {
            _ = try await QingyeClient(baseURL: baseURL).uploadDiary(
                plantID: plantID,
                imageData: jpeg,
                caption: caption.trimmingCharacters(in: .whitespacesAndNewlines),
                takenAt: .now
            )
            await onUploaded()
            dismiss()
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }
}

private struct QingyePhotoDetailSheet: View {

    @Environment(\.dismiss) private var dismiss

    let diary: QingyeDiary
    let baseURL: URL
    let onDeleted: () -> Void

    @State private var isDeleting = false
    @State private var confirmDelete = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let url = ServiceAssetURL.resolve(diary.image, baseURL: baseURL) {
                        AsyncImage(url: url) { phase in
                            if case .success(let image) = phase {
                                image.resizable().scaledToFit()
                            } else {
                                ProgressView().frame(maxWidth: .infinity, minHeight: 200)
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    if let name = diary.plant?.name {
                        Text(name).zmFont(.headline)
                    }
                    if let caption = diary.caption, !caption.isEmpty {
                        Text(caption).zmFont(.body)
                    }
                    if let taken = diary.takenAt {
                        Text(taken.formatted(.dateTime.year().month().day().hour().minute()))
                            .zmFont(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if let error {
                        Text(error).zmFont(.caption).foregroundStyle(.red)
                    }
                }
                .padding()
            }
            .navigationTitle("养护照片")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button(role: .destructive) {
                        confirmDelete = true
                    } label: {
                        if isDeleting {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "trash")
                        }
                    }
                    .disabled(isDeleting)
                }
            }
            .confirmationDialog("删除这张养护照片？", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("删除", role: .destructive) {
                    Task { await delete() }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("记录会被删除；磁盘上的图片文件不会随之清理。")
            }
        }
    }

    private func delete() async {
        guard !isDeleting else { return }
        isDeleting = true
        defer { isDeleting = false }
        do {
            try await QingyeClient(baseURL: baseURL).deleteDiary(id: diary.id)
            onDeleted()
            dismiss()
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }
}

/// PhotosPicker 返回的原始 Data 预览：iOS/macOS 各用各的图像类型。
private struct PlatformImage: View {

    private let image: Image

    init?(data: Data) {
        #if os(iOS)
        guard let ui = UIImage(data: data) else { return nil }
        image = Image(uiImage: ui)
        #elseif os(macOS)
        guard let ns = NSImage(data: data) else { return nil }
        image = Image(nsImage: ns)
        #else
        return nil
        #endif
    }

    var body: some View {
        image.resizable().scaledToFit()
    }
}

// MARK: - 天气与养护建议

/// 天气智能养护：当前天气、策略参数与调整日志。服务端未配置 QWEATHER_KEY 时给出说明。
private struct QingyeWeatherView: View {

    let baseURL: URL

    @State private var response: QingyeWeatherResponse?
    @State private var logs: [QingyeWeatherLog] = []
    @State private var isLoading = false
    @State private var loadError: String?
    @State private var isRefreshing = false
    @State private var actionMessage: String?

    var body: some View {
        List {
            if isLoading && response == nil {
                Section {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("正在读取天气…").foregroundStyle(.secondary)
                    }
                }
            } else if let loadError, response == nil {
                Section {
                    LoadFailureView(title: "天气读取失败", detail: loadError, retry: { Task { await load() } })
                }
            } else if let response {
                if response.available != true {
                    Section {
                        EmptyStateView(
                            symbol: "cloud.slash",
                            title: "天气策略未启用",
                            message: "服务端未配置 QWEATHER_KEY，天气模块不可用。配置后在网页版设置城市与阈值，这里会展示当前天气与调整记录。"
                        )
                    }
                } else {
                    currentSection(response)
                    policySection(response.config)
                    actionMessageSection
                    logSection
                }
            }
        }
        .navigationTitle("天气与养护建议")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .refreshable { await load() }
        .task { await load() }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    Task { await refreshNow() }
                } label: {
                    if isRefreshing {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.triangle.2.circlepath")
                    }
                }
                .disabled(isRefreshing || response?.available != true)
                .accessibilityLabel("立即按当前天气调整")
            }
        }
    }

    private func currentSection(_ response: QingyeWeatherResponse) -> some View {
        Section {
            HStack(spacing: 14) {
                Image(systemName: weatherSymbol(response.current?.condition))
                    .zmFont(size: 34, weight: .light)
                    .foregroundStyle(.tint)
                    .frame(width: 44)
                VStack(alignment: .leading, spacing: 4) {
                    if let temp = response.current?.temp {
                        Text(String(format: "%.1f °C", temp))
                            .zmFont(.title2, weight: .semibold, monospacedDigit: true)
                    }
                    HStack(spacing: 6) {
                        Text(response.current?.condition ?? "—")
                        if let city = response.config?.city, !city.isEmpty {
                            Text("·")
                            Text(city)
                        }
                    }
                    .zmFont(.subheadline)
                    .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.vertical, 4)
            if let obs = response.current?.obsTime {
                LabeledContent("观测时间", value: RelativeTime.short(obs))
            }
        } header: {
            Text("当前天气")
        }
    }

    private func policySection(_ config: QingyeWeatherConfig?) -> some View {
        Section {
            LabeledContent("策略状态", value: (config?.enabled ?? false) ? "已启用" : "未启用")
            if let cold = config?.coldTemp {
                LabeledContent("低温阈值", value: String(format: "%.0f °C", cold))
            }
            if let hot = config?.hotTemp {
                LabeledContent("高温阈值", value: String(format: "%.0f °C", hot))
            }
            if let water = config?.waterAdj {
                LabeledContent("浇水频率调整", value: String(format: "×%.1f", 1 + Double(water) / 100))
            }
            if let fert = config?.fertAdj {
                LabeledContent("施肥频率调整", value: String(format: "×%.1f", 1 + Double(fert) / 100))
            }
            if let rain = config?.rainDelayH {
                LabeledContent("雨天推迟浇水", value: "\(rain) 小时")
            }
            if let poll = config?.pollMinutes {
                LabeledContent("轮询间隔", value: "\(poll) 分钟")
            }
        } header: {
            Text("养护策略")
        } footer: {
            Text("温度越界或降雨时，服务端会自动调整浇水施肥频率并推迟室外植物浇水。")
        }
    }

    @ViewBuilder
    private var actionMessageSection: some View {
        if let actionMessage {
            Section {
                Text(actionMessage)
                    .zmFont(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var logSection: some View {
        Section {
            if logs.isEmpty {
                Text("还没有天气触发的调整记录。")
                    .zmFont(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(logs) { log in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: log.kindSymbol)
                            .zmFont(.subheadline)
                            .foregroundStyle(.tint)
                            .frame(width: 20)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                CapsuleTag(text: log.kindTitle, systemImage: nil, tint: .accentColor)
                                if let temp = log.temp {
                                    Text(String(format: "%.1f °C", temp))
                                        .zmFont(.caption, monospacedDigit: true)
                                        .foregroundStyle(.secondary)
                                }
                                if let condition = log.condition, !condition.isEmpty {
                                    Text(condition)
                                        .zmFont(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            if let detail = log.detail, !detail.isEmpty {
                                Text(detail)
                                    .zmFont(.subheadline)
                                    .foregroundStyle(.primary)
                            }
                        }
                        Spacer()
                        if let at = log.at {
                            Text(RelativeTime.short(at))
                                .zmFont(.caption)
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        } header: {
            Text("调整记录")
        }
    }

    private func weatherSymbol(_ condition: String?) -> String {
        guard let condition, !condition.isEmpty else { return "cloud" }
        if condition.contains("雷") { return "cloud.bolt.rain" }
        if condition.contains("雪") { return "cloud.snow" }
        if condition.contains("雨") { return condition.contains("小") ? "cloud.drizzle" : "cloud.heavyrain" }
        if condition.contains("雾") || condition.contains("霾") { return "cloud.fog" }
        if condition.contains("阴") { return "cloud" }
        if condition.contains("多云") { return "cloud.sun" }
        if condition.contains("晴") { return "sun.max" }
        return "cloud.sun"
    }

    private func load() async {
        guard !isLoading else { return }
        isLoading = true
        loadError = nil
        defer { isLoading = false }
        do {
            let client = QingyeClient(baseURL: baseURL)
            async let currentTask = client.weatherCurrent()
            async let logsTask = client.weatherLogs(limit: 20)
            let value = try await currentTask
            let records = (try? await logsTask) ?? []
            response = value
            logs = records
        } catch {
            loadError = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }

    private func refreshNow() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            _ = try await QingyeClient(baseURL: baseURL).weatherRefresh()
            await load()
            actionMessage = "已按当前天气执行一次调整"
        } catch {
            actionMessage = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }
}

// MARK: - 提醒与摘要设置

private struct QingyeSettingsView: View {

    @Environment(AppModel.self) private var model

    let store: QingyeModel

    @State private var workdays: Set<Int> = [1, 2, 3, 4, 5]
    @State private var digestHour = 8
    @State private var notifyURL = ""
    @State private var isSavingWorkdays = false
    @State private var isSavingNotify = false
    @State private var isTesting = false
    @State private var message: String?
    @State private var messageIsError = false

    private static let weekdayTitles: [(value: Int, title: String)] = [
        (1, "一"), (2, "二"), (3, "三"), (4, "四"), (5, "五"), (6, "六"), (7, "日")
    ]

    var body: some View {
        Form {
            Section {
                HStack(spacing: 6) {
                    ForEach(Self.weekdayTitles, id: \.value) { item in
                        let selected = workdays.contains(item.value)
                        Button {
                            if selected {
                                workdays.remove(item.value)
                            } else {
                                workdays.insert(item.value)
                            }
                        } label: {
                            Text(item.title)
                                .zmFont(.caption, weight: .medium)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .foregroundStyle(selected ? Color.white : Color.secondary)
                                .background(
                                    selected ? Color.accentColor : Color.secondary.opacity(0.12),
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                Button {
                    Task { await saveWorkdays() }
                } label: {
                    HStack {
                        if isSavingWorkdays { ProgressView().controlSize(.small) }
                        Text(isSavingWorkdays ? "正在保存…" : "保存工作日")
                    }
                    .frame(maxWidth: .infinity)
                }
                .disabled(isSavingWorkdays)
            } header: {
                Text("工作日")
            } footer: {
                Text("养护任务按工作日生成，调整后从下一个周期开始生效。")
            }

            Section {
                Picker("推送时间", selection: $digestHour) {
                    ForEach(0..<24, id: \.self) { hour in
                        Text(String(format: "%02d:00", hour)).tag(hour)
                    }
                }
                .onChange(of: digestHour) { old, new in
                    guard old != new else { return }
                    Task { await saveDigestHour(new) }
                }
            } header: {
                Text("每日摘要")
            } footer: {
                Text("每天在所选时刻推送待办养护摘要；保存后服务端会立即重排。")
            }

            Section {
                TextField("apprise 地址，留空表示关闭", text: $notifyURL)
                    .zmFont(.caption)
                HStack(spacing: 12) {
                    Button {
                        Task { await saveNotify() }
                    } label: {
                        if isSavingNotify {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("保存通知地址")
                        }
                    }
                    .disabled(isSavingNotify)
                    Button {
                        Task { await testNotify() }
                    } label: {
                        if isTesting {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("发送测试")
                        }
                    }
                    .disabled(isTesting || notifyURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            } header: {
                Text("通知")
            } footer: {
                Text("使用 apprise 地址推送，例如 discord://、tgram://；空地址表示关闭通知。")
            }

            if let message {
                Section {
                    Text(message)
                        .zmFont(.caption)
                        .foregroundStyle(messageIsError ? .red : .green)
                }
            }

            if store.isLoadingSettings && store.settings == nil {
                Section {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("正在读取设置…")
                            .zmFont(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            } else if let error = store.settingsError, store.settings == nil {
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
        .navigationTitle("提醒与摘要")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task { await load() }
    }

    private func load() async {
        await store.loadSettings()
        guard let settings = store.settings else { return }
        workdays = settings.workdaySet
        digestHour = settings.digestHour ?? 8
        notifyURL = settings.notifyURL ?? ""
    }

    private func saveWorkdays() async {
        isSavingWorkdays = true
        message = nil
        if let error = await store.saveWorkdays(workdays) {
            message = error
            messageIsError = true
        } else {
            message = "工作日已保存"
            messageIsError = false
            model.toast = "工作日已保存"
        }
        isSavingWorkdays = false
    }

    private func saveDigestHour(_ hour: Int) async {
        message = nil
        if let error = await store.saveDigestHour(hour) {
            message = error
            messageIsError = true
        } else {
            message = "推送时间已改为 \(String(format: "%02d:00", hour))"
            messageIsError = false
        }
    }

    private func saveNotify() async {
        isSavingNotify = true
        message = nil
        if let error = await store.saveNotifyURL(notifyURL) {
            message = error
            messageIsError = true
        } else {
            message = "通知地址已保存"
            messageIsError = false
            model.toast = "通知地址已保存"
        }
        isSavingNotify = false
    }

    private func testNotify() async {
        isTesting = true
        message = nil
        let result = await store.sendTestNotification()
        message = result
        messageIsError = false
        isTesting = false
    }
}
