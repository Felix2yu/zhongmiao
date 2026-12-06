import PhotosUI
import SwiftUI
import ZhongmiaoCore
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

struct DiarumScreen: View {

    @Environment(AppModel.self) private var model
    /// 点通知进来时要直达的那一天。
    @Environment(\.nativeTarget) private var nativeTarget

    let service: ServiceDefinition
    let baseURL: URL
    let definition: IntegrationDefinition

    @State private var store: IntegrationSnapshotModel<DiarumSnapshot>
    @State private var showCredential = false

    // 编辑器
    @State private var selectedDate: Date = .now
    @State private var text = ""
    @State private var baseline: DiarumDiary?
    @State private var isLoadingEntry = false
    @State private var isSaving = false
    @State private var loadError: String?
    @State private var saveNote: String?
    @State private var conflict = false
    @State private var pendingDate: Date?
    @State private var awaitingLogin = false

    // 情绪 / 场景 / 标签
    @State private var mood = 0
    @State private var moodStates: Set<String> = []
    @State private var scenarios: Set<String> = []
    @State private var tagsText = ""

    // 媒体与 AI
    @State private var showPhotoPicker = false
    @State private var pickedMedia: PhotosPickerItem?
    @State private var isUploadingMedia = false
    @State private var showMediaLibrary = false
    @State private var showPolish = false

    // 搜索
    @State private var query = ""
    @State private var hits: [DiarumSearchHit] = []
    @State private var isSearching = false
    @State private var searchError: String?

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
            serviceID: "diarum",
            baseURL: baseURL,
            center: center,
            loader: {
                guard let jwt = center.credential(for: "diarum")?.jwt, !jwt.isEmpty else {
                    throw IntegrationAPIError.unauthorized
                }
                let client = DiarumClient(baseURL: baseURL, jwt: jwt)
                async let today = client.diary(date: QiansiLocalDate.dayString(.now))
                async let recent = client.recent(limit: 8)
                async let stats = client.stats()
                return DiarumSnapshot(
                    today: try await today,
                    recent: try await recent,
                    stats: try? await stats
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

            if let state = bannerState {
                Section {
                    IntegrationStatusBanner(
                        state: state,
                        error: store.error ?? store.center.lastErrors["diarum"],
                        onConfigure: { showCredential = true },
                        onRetry: { Task { await store.refresh() } }
                    )
                    .listRowInsets(EdgeInsets())
                }
            }

            editorSection
            metadataSection
            recentSection
            searchSection

            Section {
                NavigationLink {
                    ServiceScreen(service: service, initialURL: baseURL)
                } label: {
                    Label("在应用内打开网页版（媒体、AI 润色、导入导出）", systemImage: "safari")
                }
            } footer: {
                Text("正文、心情、场景与标签都会一起保存；照片与 AI 润色可在顶部菜单使用，导入导出仍在网页版。")
            }
        }
        .navigationTitle(service.name)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button {
                        showPhotoPicker = true
                    } label: {
                        Label("插入照片", systemImage: "photo")
                    }
                    .disabled(isUploadingMedia || client() == nil)

                    Button {
                        showMediaLibrary = true
                    } label: {
                        Label("媒体库", systemImage: "photo.on.rectangle")
                    }
                    .disabled(client() == nil)

                    Button {
                        showPolish = true
                    } label: {
                        Label("AI 润色", systemImage: "sparkles")
                    }
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("更多操作")
            }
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
                .disabled(!isDirty || isSaving)
                .accessibilityLabel("保存日记")
            }
            ToolbarItem(placement: .primaryAction) {
                IntegrationScreenMenu(service: service, definition: definition) {
                    Task { await store.refresh() }
                }
            }
        }
        .refreshable {
            await store.refresh()
            await loadEntry(selectedDate)
        }
        .task(id: nativeTarget?.identifier) {
            await store.loadCache()
            await store.refreshIfNeeded()
            // 点通知「今天还没写日记」进来时，目标就是今天；带上别的日期时按那天走。
            if let date = Self.targetDate(nativeTarget) {
                selectedDate = date
            }
            await loadEntry(selectedDate)
            await scheduleReminder()
        }
        .onChange(of: store.lastUpdated) { _, _ in
            Task { await scheduleReminder() }
        }
        .onChange(of: store.center.reminderRevision) {
            Task { await scheduleReminder() }
        }
        .refreshWhenIntegrationReady(center: store.center, serviceID: "diarum") {
            Task {
                await store.refresh()
                // 冷启动时凭据是异步登录出来的，登录完成前不要覆盖用户正在写的内容。
                if !isDirty { await loadEntry(selectedDate) }
            }
        }
        .onChange(of: model.network.isOnline) { _, online in
            if online { Task { await store.refresh() } }
        }
        .sheet(isPresented: $showCredential) {
            CredentialSheet(definition: definition, service: service)
        }
        .photosPicker(isPresented: $showPhotoPicker, selection: $pickedMedia, matching: .images)
        .onChange(of: pickedMedia) { _, item in
            Task { await insertPhoto(item) }
        }
        .sheet(isPresented: $showMediaLibrary) {
            if let jwt = store.center.credential(for: "diarum")?.jwt, !jwt.isEmpty {
                DiarumMediaLibrarySheet(baseURL: baseURL, jwt: jwt) { media in
                    appendImageTag(media)
                }
            }
        }
        .sheet(isPresented: $showPolish) {
            if let jwt = store.center.credential(for: "diarum")?.jwt, !jwt.isEmpty {
                DiarumPolishSheet(original: text, baseURL: baseURL, jwt: jwt) { polished in
                    text = polished
                    saveNote = "已采用润色结果，记得保存"
                }
            }
        }
        .confirmationDialog("这一天有未保存的修改", isPresented: Binding(
            get: { pendingDate != nil },
            set: { if !$0 { pendingDate = nil } }
        ), titleVisibility: .visible) {
            Button("放弃修改并切换", role: .destructive) {
                if let target = pendingDate {
                    pendingDate = nil
                    Task { await loadEntry(target) }
                }
            }
            Button("继续编辑", role: .cancel) { pendingDate = nil }
        } message: {
            Text("切换日期会丢掉当前正文。")
        }
        .confirmationDialog("这一天在别处被改过", isPresented: $conflict, titleVisibility: .visible) {
            Button("用我的内容覆盖", role: .destructive) {
                Task { await save(force: true) }
            }
            Button("载入服务器版本", role: .cancel) {
                Task { await loadEntry(selectedDate) }
            }
        } message: {
            Text("服务器上的正文比这里新。覆盖会丢掉那边的改动。")
        }
    }

    // MARK: - 编辑器

    private var editorSection: some View {
        Section {
            HStack(spacing: 12) {
                Button {
                    shiftDay(-1)
                } label: {
                    Image(systemName: "chevron.left")
                }
                .buttonStyle(.plain)

                Spacer()

                VStack(spacing: 2) {
                    Text(dateTitle)
                        .zmFont(.subheadline, weight: .semibold)
                    Text(dateSubtitle)
                        .zmFont(.caption2)
                        .foregroundStyle(.secondary)
                }
                // 标题文案跟着系统语言走，断言不了；给一个稳定的 ISO 值。
                .accessibilityIdentifier("diarum.dateLabel")
                .accessibilityValue(currentDateString)

                Spacer()

                Button {
                    shiftDay(1)
                } label: {
                    Image(systemName: "chevron.right")
                }
                .buttonStyle(.plain)
                .disabled(isTodayOrFuture)
            }
            .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))

            if let loadError {
                LoadFailureView(title: "这一天的日记读不出来", detail: loadError) {
                    Task { await loadEntry(selectedDate) }
                }
            } else {
                // 编辑框始终在位：没登录也让你能写，写之前会提示先连接。
                // 加载中不换掉编辑框，只加一个小转圈——换掉会丢焦点，也会让正在输入的内容闪一下。
                TextEditor(text: $text)
                    .zmFont(.body)
                    .frame(minHeight: 220)
                    .scrollContentBackground(.hidden)
                    .accessibilityIdentifier("diarum.editor")
                    .overlay(alignment: .topTrailing) {
                        if isLoadingEntry || awaitingLogin {
                            ProgressView()
                                .controlSize(.small)
                                .padding(6)
                        }
                    }
                    .overlay(alignment: .topLeading) {
                        if text.isEmpty {
                            Text("写点什么…")
                                .zmFont(.body)
                                .foregroundStyle(.tertiary)
                                .padding(.top, 8)
                                .padding(.leading, 5)
                                .allowsHitTesting(false)
                        }
                    }
            }

            HStack(spacing: 8) {
                if isSaving {
                    ProgressView().controlSize(.small)
                }
                Text(statusText)
                    .zmFont(.caption2)
                    .foregroundStyle(isDirty ? .orange : .secondary)
                Spacer()
                if let mood = baseline?.mood, mood > 0 {
                    moodTag(mood)
                }
                Text("\(text.count) 字")
                    .zmFont(.caption2, monospacedDigit: true)
                    .foregroundStyle(.secondary)
            }
            .listRowInsets(EdgeInsets(top: 2, leading: 16, bottom: 8, trailing: 16))
        } header: {
            Text("日记")
        } footer: {
            if let saveNote {
                Text(saveNote)
            }
        }
    }

    private var metadataSection: some View {
        Section {
            Picker("心情", selection: $mood) {
                Text("未记录").tag(0)
                ForEach(Self.moodLevels, id: \.value) { level in
                    Text("\(level.emoji) \(level.label)").tag(level.value)
                }
            }
            .pickerStyle(.menu)

            if !moodStateOptions.isEmpty {
                chipRow(title: "情绪", options: moodStateOptions, selection: $moodStates)
            }
            chipRow(title: "场景", options: Self.scenarioOptions, selection: $scenarios)

            TextField("标签（用逗号分隔）", text: $tagsText)
                .zmPlainTextInput()
        } header: {
            Text("心情与场景")
        } footer: {
            Text("和正文一起保存；清空后保存会同步清掉服务端的旧值。")
        }
    }

    private func chipRow(
        title: String,
        options: [String],
        selection: Binding<Set<String>>
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .zmFont(.caption2)
                .foregroundStyle(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(options, id: \.self) { option in
                        let selected = selection.wrappedValue.contains(option)
                        Button {
                            if selected {
                                selection.wrappedValue.remove(option)
                            } else {
                                selection.wrappedValue.insert(option)
                            }
                        } label: {
                            Text(option)
                                .zmFont(.caption2)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(
                                    selected ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.10),
                                    in: Capsule()
                                )
                                .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var moodStateOptions: [String] {
        Self.moodStates[mood] ?? []
    }

    private static let moodLevels: [(value: Int, emoji: String, label: String)] = [
        (1, "😞", "非常不愉快"),
        (2, "😔", "不愉快"),
        (3, "😐", "不悲不喜"),
        (4, "😊", "愉快"),
        (5, "🤩", "非常愉快")
    ]

    /// 与吾身网页版 `diaryEmoji.ts` 保持一致的分档。
    private static let moodStates: [Int: [String]] = [
        0: [],
        1: ["愤怒", "厌恶", "有压力", "烦躁", "伤心", "焦虑", "尴尬", "忧虑", "孤独", "害怕",
            "沮丧", "内疚", "挫败", "不堪重负", "恼火", "失望", "羞愧", "嫉妒", "无望", "精疲力尽"],
        2: ["愤怒", "厌恶", "有压力", "烦躁", "伤心", "焦虑", "尴尬", "忧虑", "孤独", "害怕",
            "沮丧", "内疚", "挫败", "不堪重负", "恼火", "失望", "羞愧", "嫉妒", "无望", "精疲力尽"],
        3: ["满足", "平静", "平和"],
        4: ["惊奇", "欢乐", "愉悦", "平静", "兴奋", "勇敢", "满意", "平和", "自豪",
            "如释重负", "热忱", "自信", "感恩", "开心", "满怀希望", "满足"],
        5: ["惊奇", "欢乐", "愉悦", "平静", "兴奋", "勇敢", "满意", "平和", "自豪",
            "如释重负", "热忱", "自信", "感恩", "开心", "满怀希望", "满足"]
    ]

    private static let scenarioOptions = [
        "健康", "心灵", "社群", "家务", "时事", "健身", "家人", "工作", "金钱",
        "照顾", "朋友", "教育", "爱好", "约会", "天气", "身份", "伴侣", "旅行"
    ]

    @ViewBuilder
    private var recentSection: some View {
        if let recent = store.snapshot?.recent, !recent.isEmpty {
            Section {
                ForEach(recent, id: \.identity) { diary in
                    Button {
                        jump(to: diary.date)
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(diary.date)
                                    .zmFont(.caption2, monospacedDigit: true)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                if diary.date == currentDateString {
                                    CapsuleTag(text: "正在编辑", systemImage: "pencil", tint: .accentColor)
                                }
                            }
                            Text(diary.content ?? "")
                                .zmFont(.caption)
                                .lineLimit(2)
                                .foregroundStyle(.primary)
                        }
                        .padding(.vertical, 2)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                Text("最近日记")
            }
        }
    }

    @ViewBuilder
    private var searchSection: some View {
        Section {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("搜正文、标签、场景", text: $query)
                    .zmPlainTextInput()
                    .submitLabel(.search)
                    .onSubmit { Task { await search() } }
                if !query.isEmpty {
                    Button {
                        query = ""
                        hits = []
                        searchError = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }

            if isSearching {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("正在搜索…").zmFont(.caption).foregroundStyle(.secondary)
                }
            } else if let searchError {
                Text(searchError).zmFont(.caption).foregroundStyle(.red)
            } else if !hits.isEmpty {
                ForEach(hits) { hit in
                    Button {
                        jump(to: hit.date)
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(hit.date)
                                .zmFont(.caption2, monospacedDigit: true)
                                .foregroundStyle(.secondary)
                            Text(hit.snippet ?? "")
                                .zmFont(.caption)
                                .lineLimit(2)
                                .foregroundStyle(.primary)
                        }
                        .padding(.vertical, 2)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        } header: {
            Text(hits.isEmpty ? "搜索" : "搜索结果 · \(hits.count)")
        }
    }

    // MARK: - 状态

    private var isDirty: Bool {
        text != (baseline?.content ?? "")
            || mood != (baseline?.mood ?? 0)
            || moodStates != Set(baseline?.moodStates ?? [])
            || scenarios != Set(baseline?.scenarios ?? [])
            || Set(currentTags) != Set(baseline?.tags ?? [])
    }

    private var currentTags: [String] {
        tagsText
            .split(whereSeparator: { $0 == "," || $0 == "，" || $0 == " " })
            .map { String($0).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    private var currentDateString: String {
        QiansiLocalDate.dayString(selectedDate)
    }

    private var isTodayOrFuture: Bool {
        Calendar.current.startOfDay(for: selectedDate) >= Calendar.current.startOfDay(for: .now)
    }

    private var dateTitle: String {
        selectedDate.formatted(.dateTime.month().day())
    }

    private var dateSubtitle: String {
        let weekday = selectedDate.formatted(.dateTime.weekday(.wide))
        if Calendar.current.isDateInToday(selectedDate) { return "今天 · \(weekday)" }
        if Calendar.current.isDateInYesterday(selectedDate) { return "昨天 · \(weekday)" }
        return "\(selectedDate.formatted(.dateTime.year())) · \(weekday)"
    }

    private var statusText: String {
        if isSaving { return "正在保存…" }
        if let saveNote { return saveNote }
        if isDirty { return "有未保存的修改" }
        return baseline?.hasContent == true ? "已保存" : "还没有内容"
    }

    private var bannerState: IntegrationCenter.CredentialState? {
        // 还在静默重登时不要抢戏报「凭据已失效」，编辑器那行已经在说「正在登录」。
        if awaitingLogin { return nil }
        let state = store.center.state(for: "diarum")
        if state.isUsable && store.error == nil { return nil }
        return state
    }

    private var metrics: some View {
        HStack(spacing: 10) {
            metric("连续", value: store.snapshot?.stats?.streak.map { "\($0) 天" } ?? "—", tint: .accentColor)
            metric("总篇数", value: store.snapshot?.stats?.total.map(String.init) ?? "—", tint: .blue)
            metric("最近", value: store.snapshot?.recent.first?.date ?? "—", tint: .secondary)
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

    private func moodTag(_ mood: Int) -> some View {
        let title: String
        switch mood {
        case 1: title = "很低落"
        case 2: title = "不愉快"
        case 3: title = "平静"
        case 4: title = "愉快"
        case 5: title = "很开心"
        default: title = "已记录"
        }
        return CapsuleTag(text: title, systemImage: "face.smiling", tint: .orange)
    }

    // MARK: - 数据

    private func client() -> DiarumClient? {
        guard let jwt = store.center.credential(for: "diarum")?.jwt, !jwt.isEmpty else { return nil }
        return DiarumClient(baseURL: baseURL, jwt: jwt)
    }

    private func shiftDay(_ delta: Int) {
        guard let next = Calendar.current.date(byAdding: .day, value: delta, to: selectedDate) else { return }
        switchTo(next)
    }

    private func jump(to dateString: String) {
        guard let date = parse(dateString) else { return }
        switchTo(date)
    }

    private func switchTo(_ date: Date) {
        if isDirty {
            pendingDate = date
        } else {
            Task { await loadEntry(date) }
        }
    }

    private func parse(_ dateString: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: dateString)
    }

    private func loadEntry(_ date: Date) async {
        selectedDate = date
        isLoadingEntry = true
        loadError = nil
        saveNote = nil
        defer { isLoadingEntry = false }

        var client = self.client()
        if client == nil {
            // 有账号密码但还没换到 JWT：静默重登，别把「还没登录」当成「凭据失效」。
            // 完全没配过凭据时走另一条分支——页面照常给编辑框，顶部横幅提示去连接。
            guard store.center.credential(for: "diarum") != nil else {
                awaitingLogin = false
                return
            }
            awaitingLogin = true
            await store.center.reauthenticateIfPossible(serviceID: "diarum", baseURL: baseURL)
            client = self.client()
        }
        guard let client else {
            awaitingLogin = store.center.credential(for: "diarum") != nil
            return
        }
        awaitingLogin = false

        do {
            let diary = try await client.diary(date: QiansiLocalDate.dayString(date))
            apply(diary)
        } catch let error as IntegrationAPIError where error.needsReauthorization {
            // 钥匙串里是旧 JWT：重登一次再试，仍不行才报错。
            if await store.center.reauthenticateIfPossible(serviceID: "diarum", baseURL: baseURL),
               let retry = self.client(),
               let diary = try? await retry.diary(date: QiansiLocalDate.dayString(date)) {
                awaitingLogin = false
                apply(diary)
                return
            }
            loadError = error.userMessage
            store.center.reportError(error, for: "diarum")
        } catch {
            loadError = error.localizedDescription
            store.center.reportError(error, for: "diarum")
        }
    }

    private func apply(_ diary: DiarumDiary?) {
        baseline = diary
        text = diary?.content ?? ""
        mood = diary?.mood ?? 0
        moodStates = Set(diary?.moodStates ?? [])
        scenarios = Set(diary?.scenarios ?? [])
        tagsText = (diary?.tags ?? []).joined(separator: "，")
    }

    private func save(force: Bool = false) async {
        guard !isSaving else { return }
        guard let client = client() else {
            // 还没连上：写的内容先留着，直接把连接页弹出来，别让用户以为写丢了。
            saveNote = "先连接吾身，正文已保留在页面上"
            showCredential = true
            return
        }
        isSaving = true
        saveNote = nil
        defer { isSaving = false }
        do {
            if !force, let updated = baseline?.updated {
                let latest = try await client.diary(date: currentDateString)
                if let serverUpdated = latest?.updated, serverUpdated != updated,
                   (latest?.content ?? "") != (baseline?.content ?? "") {
                    conflict = true
                    return
                }
            }
            // 这一天没读出来时只保存正文，别用空表单把服务端原有的元数据清掉。
            let metadataAvailable = loadError == nil
            let saved = try await client.save(
                date: currentDateString,
                content: text,
                mood: metadataAvailable ? mood : nil,
                moodStates: metadataAvailable ? Array(moodStates.intersection(moodStateOptions)).sorted() : nil,
                scenarios: metadataAvailable ? Array(scenarios).sorted() : nil,
                tags: metadataAvailable ? currentTags : nil
            )
            apply(saved)
            text = saved.content ?? text
            saveNote = "已保存 " + Date.now.formatted(.dateTime.hour().minute().second())
            store.center.markValid(serviceID: "diarum")
            await store.refresh()
        } catch {
            saveNote = "保存失败：" + error.localizedDescription
            store.center.reportError(error, for: "diarum")
        }
    }

    private func insertPhoto(_ item: PhotosPickerItem?) async {
        guard let item, let client = client() else {
            pickedMedia = nil
            return
        }
        isUploadingMedia = true
        defer {
            isUploadingMedia = false
            pickedMedia = nil
        }
        do {
            guard let raw = try await item.loadTransferable(type: Data.self),
                  let jpeg = ImageTranscoder.jpegData(from: raw, maxPixelSize: 2400) else {
                saveNote = "照片读取失败或无法转码"
                return
            }
            let media = try await client.uploadMedia(jpeg)
            appendImageTag(media)
            // 图片与日记的关联靠正文里的 img 标签重建，插入后立刻保存一次。
            await save()
        } catch {
            saveNote = "插入照片失败：" + error.localizedDescription
        }
    }

    private func appendImageTag(_ media: DiarumMedia) {
        let tag = "\n<img src=\"/api/v1/files/media/\(media.id)/\(media.file)\">\n"
        text += tag
    }

    private func search() async {        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            hits = []
            return
        }
        guard let client = client() else { return }
        isSearching = true
        searchError = nil
        defer { isSearching = false }
        do {
            hits = try await client.search(trimmed)
        } catch {
            hits = []
            searchError = error.localizedDescription
        }
    }

    private func scheduleReminder() async {
        let preference = store.center.preference(for: "diarum")
        let hasEntry = store.snapshot?.today?.hasContent ?? false
        let plans = DiarumReminderPlanner.plan(
            hasEntryToday: hasEntry,
            hour: preference.reminderHour,
            minute: preference.reminderMinute,
            title: preference.reminderTitle,
            body: preference.reminderBody
        )
        let systemPlans = DiarumReminderPlanner.daily(
            hour: preference.reminderHour,
            minute: preference.reminderMinute,
            title: preference.reminderTitle,
            body: preference.reminderBody
        )
        await store.center.syncReminders(
            serviceID: "diarum",
            plans: plans,
            systemPlans: systemPlans
        )
    }

    /// 目标里的日期串（yyyy-MM-dd）转成当天零点。
    private static func targetDate(_ target: NativeTarget?) -> Date? {
        guard let target, target.kind == "diary" else { return nil }
        guard let parsed = QiansiLocalDate.parse(target.identifier) else { return nil }
        return QiansiLocalDate.startOfDay(parsed)
    }
}

// MARK: - 媒体库

private struct DiarumMediaLibrarySheet: View {

    @Environment(\.dismiss) private var dismiss

    let baseURL: URL
    let jwt: String
    let onInsert: (DiarumMedia) -> Void

    @State private var items: [DiarumMedia] = []
    @State private var isLoading = false
    @State private var error: String?
    @State private var selected: DiarumMedia?

    private let columns = [GridItem(.adaptive(minimum: 100), spacing: 8)]

    var body: some View {
        NavigationStack {
            ScrollView {
                if let error {
                    Text(error)
                        .zmFont(.caption)
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal)
                }
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(items) { media in
                        Button {
                            selected = media
                        } label: {
                            DiarumMediaThumb(media: media, baseURL: baseURL, jwt: jwt)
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
                        "还没有媒体",
                        systemImage: "photo.on.rectangle",
                        description: Text("在日记里点「插入照片」上传后，会出现在这里。")
                    )
                }
            }
            .navigationTitle("媒体库")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .task { await load() }
            .refreshable { await load() }
            .sheet(item: $selected) { media in
                DiarumMediaDetailSheet(media: media, baseURL: baseURL, jwt: jwt) {
                    onInsert(media)
                    dismiss()
                } onDeleted: {
                    items.removeAll { $0.id == media.id }
                    selected = nil
                }
            }
        }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let page = try await DiarumClient(baseURL: baseURL, jwt: jwt).media(page: 1, perPage: 60)
            items = page.items
            error = nil
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }
}

private struct DiarumMediaThumb: View {

    let media: DiarumMedia
    let baseURL: URL
    let jwt: String

    @State private var data: Data?

    var body: some View {
        ZStack {
            if let data, let image = diarumPlatformImage(data) {
                image
                    .resizable()
                    .scaledToFill()
            } else {
                Rectangle().fill(.quaternary.opacity(0.35))
                Image(systemName: "photo").foregroundStyle(.secondary)
            }
        }
        .frame(height: 100)
        .frame(maxWidth: .infinity)
        .clipped()
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .task {
            data = try? await DiarumClient(baseURL: baseURL, jwt: jwt).mediaData(id: media.id, file: media.file)
        }
    }
}

private struct DiarumMediaDetailSheet: View {

    @Environment(\.dismiss) private var dismiss

    let media: DiarumMedia
    let baseURL: URL
    let jwt: String
    let onInsert: () -> Void
    let onDeleted: () -> Void

    @State private var data: Data?
    @State private var error: String?
    @State private var isDeleting = false
    @State private var confirmDelete = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                Spacer(minLength: 0)
                if let data, let image = diarumPlatformImage(data) {
                    image
                        .resizable()
                        .scaledToFit()
                } else {
                    ProgressView()
                }
                Spacer(minLength: 0)
                if let error {
                    Text(error).zmFont(.caption).foregroundStyle(.red)
                }
            }
            .padding()
            .navigationTitle(media.name ?? "媒体")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("插入到日记") { onInsert() }
                        .disabled(data == nil)
                }
                ToolbarItem(placement: .destructiveAction) {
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
            .task {
                do {
                    data = try await DiarumClient(baseURL: baseURL, jwt: jwt).mediaData(id: media.id, file: media.file)
                } catch {
                    self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
                }
            }
            .confirmationDialog("删除这张媒体？", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("删除", role: .destructive) {
                    Task { await delete() }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("从媒体库软删除；引用它的日记不会自动改动。")
            }
        }
    }

    private func delete() async {
        guard !isDeleting else { return }
        isDeleting = true
        defer { isDeleting = false }
        do {
            try await DiarumClient(baseURL: baseURL, jwt: jwt).deleteMedia(id: media.id)
            onDeleted()
            dismiss()
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }
}

// MARK: - AI 润色

private struct DiarumPolishSheet: View {

    @Environment(\.dismiss) private var dismiss

    let original: String
    let baseURL: URL
    let jwt: String
    let onApply: (String) -> Void

    @State private var mode = "medium"
    @State private var result: String?
    @State private var isLoading = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("力度", selection: $mode) {
                        Text("温和").tag("medium")
                        Text("大幅").tag("strong")
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: mode) { _, _ in
                        Task { await polish() }
                    }
                }

                Section("原文") {
                    Text(original)
                        .zmFont(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(6)
                }

                if isLoading {
                    Section {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("正在润色…").zmFont(.caption).foregroundStyle(.secondary)
                        }
                    }
                } else if let error {
                    Section {
                        Text(error).zmFont(.caption).foregroundStyle(.red)
                    }
                } else if let result {
                    Section("润色结果") {
                        Text(result).zmFont(.body)
                    }
                }
            }
            .navigationTitle("AI 润色")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("采用") {
                        if let result {
                            onApply(result)
                            dismiss()
                        }
                    }
                    .disabled(result == nil || isLoading)
                }
            }
            .task { await polish() }
        }
    }

    private func polish() async {
        guard !isLoading else { return }
        isLoading = true
        error = nil
        defer { isLoading = false }
        do {
            result = try await DiarumClient(baseURL: baseURL, jwt: jwt).polish(content: original, mode: mode)
        } catch let error as IntegrationAPIError {
            if case .http(let status, _) = error, status == 503 {
                self.error = "吾身还没有配置 AI 服务，请先在网页版设置里启用。"
            } else {
                self.error = error.userMessage
            }
        } catch {
            self.error = error.localizedDescription
        }
    }
}

private func diarumPlatformImage(_ data: Data) -> Image? {
    #if os(iOS)
    guard let image = UIImage(data: data) else { return nil }
    return Image(uiImage: image)
    #elseif os(macOS)
    guard let image = NSImage(data: data) else { return nil }
    return Image(nsImage: image)
    #else
    return nil
    #endif
}
