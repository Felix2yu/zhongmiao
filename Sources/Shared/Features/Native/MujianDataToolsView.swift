import SwiftUI
import ZhongmiaoCore

/// 幕间主数据合并与演出照片重排。
struct MujianDataToolsView: View {

    let baseURL: URL
    let token: String

    @State private var mode: Mode = .merge

    // 合并
    @State private var kind: MujianMergeKind = .venue
    @State private var artists: [MujianArtist] = []
    @State private var dramas: [MujianDrama] = []
    @State private var venues: [MujianVenue] = []
    @State private var targetID = ""
    @State private var sourceID = ""
    @State private var venueSourceIDs: Set<String> = []
    @State private var preview: MujianMergePreview?
    @State private var isLoading = false
    @State private var isBusy = false
    @State private var showMergeConfirm = false
    @State private var message: String?
    @State private var error: String?

    // 照片重排
    @State private var allRecords: [MujianRecord] = []
    @State private var recordQuery = ""
    @State private var selectedRecord: MujianRecord?
    @State private var photos: [MujianPhoto] = []
    @State private var photoOrderAtLoad: [String] = []
    @State private var isLoadingPhotos = false

    private enum Mode: String, CaseIterable, Identifiable {
        case merge = "主数据合并"
        case photos = "照片重排"

        var id: String { rawValue }
    }

    private var client: MujianClient {
        MujianClient(baseURL: baseURL, token: token)
    }

    private var mergeRows: [MergeRow] {
        switch kind {
        case .artist: artists.map { MergeRow(id: $0.id, name: $0.name, count: $0.recordCount, aliases: []) }
        case .drama: dramas.map { MergeRow(id: $0.id, name: $0.name, count: $0.recordCount, aliases: []) }
        case .venue: venues.map { MergeRow(id: $0.id, name: $0.name, count: $0.recordCount, aliases: $0.aliases ?? []) }
        }
    }

    private var selectedTarget: MergeRow? { mergeRows.first { $0.id == targetID } }

    private var singleSourceCanMerge: Bool {
        !sourceID.isEmpty && sourceID != targetID
    }

    private var venueSourcesCanMerge: Bool {
        !venueSourceIDs.isEmpty && !venueSourceIDs.contains(targetID)
    }

    private var canPreview: Bool {
        switch kind {
        case .artist, .drama: singleSourceCanMerge
        case .venue: venueSourcesCanMerge
        }
    }

    private var photoOrderChanged: Bool {
        photos.map(\.id) != photoOrderAtLoad
    }

    private var matchedRecords: [MujianRecord] {
        let keyword = recordQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let sorted = allRecords.sorted { ($0.date ?? 0) > ($1.date ?? 0) }
        guard !keyword.isEmpty else { return Array(sorted.prefix(40)) }
        return Array(sorted.filter { $0.name.lowercased().contains(keyword) }.prefix(40))
    }

    var body: some View {
        List {
            Picker("功能", selection: $mode) {
                ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .listRowInsets(EdgeInsets(top: 4, leading: 14, bottom: 4, trailing: 14))

            if let error {
                Section {
                    Text(error).zmFont(.caption).foregroundStyle(.red)
                }
            }
            if let message {
                Section {
                    Text(message).zmFont(.caption).foregroundStyle(.green)
                }
            }

            switch mode {
            case .merge: mergeSections
            case .photos: photoSections
            }
        }
        .navigationTitle("合并与照片重排")
        #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
        #endif
        .task { await loadAll() }
        .confirmationDialog("确认合并？", isPresented: $showMergeConfirm, titleVisibility: .visible) {
            Button("确认合并", role: .destructive) { Task { await executeMerge() } }
            Button("取消", role: .cancel) {}
        } message: {
            Text("合并后源档案会被删除，关联记录将改指向目标档案。此操作不可撤销。")
        }
    }

    // MARK: - 主数据合并

    @ViewBuilder
    private var mergeSections: some View {
        Section {
            Picker("档案类型", selection: $kind) {
                ForEach(MujianMergeKind.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            .onChange(of: kind) { _, _ in
                preview = nil
                targetID = ""
                sourceID = ""
                venueSourceIDs.removeAll()
                error = nil
                message = nil
            }

            if !mergeRows.isEmpty {
                Picker("保留（目标）", selection: $targetID) {
                    Text("请选择").tag("")
                    ForEach(mergeRows) { row in
                        Text("\(row.name)\(row.count.map { "（\($0) 场）" } ?? "")").tag(row.id)
                    }
                }
                .pickerStyle(.menu)
            }
        } header: {
            Text("合并设置")
        } footer: {
            Text("先选保留的目标档案，再选要并入的源档案；预览影响面后再确认执行。")
        }

        if !mergeRows.isEmpty {
            Section {
                ForEach(mergeRows.filter { $0.id != targetID || kind == .venue }) { row in
                    HStack(spacing: 8) {
                        if kind == .venue {
                            Image(
                                systemName: venueSourceIDs.contains(row.id)
                                    ? "checkmark.square.fill" : "square"
                            )
                            .foregroundStyle(venueSourceIDs.contains(row.id) ? .blue : .secondary)
                        } else {
                            Image(
                                systemName: sourceID == row.id
                                    ? "checkmark.circle.fill" : "circle"
                            )
                            .foregroundStyle(sourceID == row.id ? .blue : .secondary)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.name).zmFont(.subheadline)
                            if !row.aliases.isEmpty {
                                Text(row.aliases.joined(separator: "、"))
                                    .zmFont(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if let count = row.count, count > 0 {
                            Text("\(count) 场")
                                .zmFont(.caption2, monospacedDigit: true)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { toggleSource(row.id) }
                }
            } header: {
                Text(kind == .venue ? "并入（可多选）" : "并入（单选）")
            }
        }

        if canPreview {
            Section {
                Button {
                    Task { await loadPreview() }
                } label: {
                    HStack {
                        Label("预览影响面", systemImage: "eye")
                        Spacer()
                        if isBusy { ProgressView() }
                    }
                }
                .disabled(isBusy)

                if let preview {
                    VStack(alignment: .leading, spacing: 6) {
                        if let target = preview.target?.name {
                            Text("目标：\(target)").zmFont(.subheadline, weight: .medium)
                        }
                        let sources = preview.sources ?? preview.source.map { [$0] } ?? []
                        if !sources.isEmpty {
                            Text("来源：\(sources.compactMap(\.name).joined(separator: "、"))")
                                .zmFont(.caption)
                                .foregroundStyle(.secondary)
                        }
                        ForEach(preview.summaryLines, id: \.self) { line in
                            Text("· \(line)").zmFont(.caption)
                        }
                    }
                    .padding(.vertical, 2)

                    Button(role: .destructive) {
                        showMergeConfirm = true
                    } label: {
                        Label("执行合并", systemImage: "arrow.triangle.merge")
                    }
                    .disabled(isBusy)
                }
            } footer: {
                Text("预览只读，不会改动任何数据。执行后源档案会被删除。")
            }
        }

        if isLoading && mergeRows.isEmpty {
            Section { ProgressView() }
        }
    }

    private func toggleSource(_ id: String) {
        message = nil
        preview = nil
        switch kind {
        case .artist, .drama:
            sourceID = (sourceID == id) ? "" : id
        case .venue:
            if venueSourceIDs.contains(id) {
                venueSourceIDs.remove(id)
            } else {
                venueSourceIDs.insert(id)
            }
        }
    }

    private func loadPreview() async {
        isBusy = true
        error = nil
        message = nil
        defer { isBusy = false }
        do {
            switch kind {
            case .artist, .drama:
                preview = try await client.mergePreview(kind: kind, sourceID: sourceID, targetID: targetID)
            case .venue:
                preview = try await client.mergeVenuesPreview(
                    targetID: targetID,
                    sourceIDs: venueSourceIDs.sorted()
                )
            }
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }

    private func executeMerge() async {
        isBusy = true
        error = nil
        message = nil
        defer { isBusy = false }
        do {
            switch kind {
            case .artist, .drama:
                try await client.mergeExecute(kind: kind, sourceID: sourceID, targetID: targetID)
                message = "已并入「\(selectedTarget?.name ?? "目标档案")」。"
            case .venue:
                let rewritten = try await client.mergeVenuesApply(
                    targetID: targetID,
                    sourceIDs: venueSourceIDs.sorted()
                )
                message = "已合并场馆，改写 \(rewritten) 条演出记录。"
            }
            preview = nil
            sourceID = ""
            venueSourceIDs.removeAll()
            await loadMasterData()
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }

    // MARK: - 照片重排

    @ViewBuilder
    private var photoSections: some View {
        Section {
            TextField("搜索演出名称", text: $recordQuery)
                .zmPlainTextInput()
        }

        Section {
            ForEach(matchedRecords) { record in
                Button {
                    selectedRecord = record
                    Task { await loadPhotos(record) }
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(record.name).zmFont(.subheadline)
                            if let date = record.dateText, !date.isEmpty {
                                Text(date).zmFont(.caption2).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if selectedRecord?.id == record.id {
                            Image(systemName: "checkmark").foregroundStyle(.blue)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        } header: {
            Text("选择演出")
        }

        if let record = selectedRecord {
            Section {
                if isLoadingPhotos {
                    ProgressView()
                } else if photos.isEmpty {
                    Text("这场演出还没有关联照片。").zmFont(.caption).foregroundStyle(.secondary)
                } else {
                    ForEach(Array(photos.enumerated()), id: \.element.id) { index, photo in
                        HStack(spacing: 8) {
                            Text("\(index + 1)")
                                .zmFont(.caption2, monospacedDigit: true)
                                .foregroundStyle(.secondary)
                                .frame(width: 20)
                            Text(photo.fileName)
                                .zmFont(.caption)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 4)
                            Button {
                                movePhoto(from: index, to: index - 1)
                            } label: {
                                Image(systemName: "chevron.up")
                            }
                            .buttonStyle(.borderless)
                            .disabled(index == 0 || isBusy)
                            Button {
                                movePhoto(from: index, to: index + 1)
                            } label: {
                                Image(systemName: "chevron.down")
                            }
                            .buttonStyle(.borderless)
                            .disabled(index == photos.count - 1 || isBusy)
                        }
                    }

                    Button {
                        Task { await savePhotoOrder(record.id) }
                    } label: {
                        HStack {
                            Label("保存排序", systemImage: "arrow.up.arrow.down")
                            Spacer()
                            if isBusy { ProgressView() }
                        }
                    }
                    .disabled(!photoOrderChanged || isBusy)
                }
            } header: {
                Text("\(record.name) · 照片顺序")
            } footer: {
                Text("顺序会影响演出详情里的展示次序；上移或下移后点「保存排序」。")
            }
        }
    }

    private func movePhoto(from: Int, to: Int) {
        guard photos.indices.contains(from), photos.indices.contains(to) else { return }
        message = nil
        photos.move(fromOffsets: IndexSet(integer: from), toOffset: to)
    }

    private func loadPhotos(_ record: MujianRecord) async {
        isLoadingPhotos = true
        error = nil
        message = nil
        defer { isLoadingPhotos = false }
        do {
            photos = try await client.photos(recordID: record.id)
                .sorted { ($0.sort ?? 0) < ($1.sort ?? 0) }
            photoOrderAtLoad = photos.map(\.id)
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }

    private func savePhotoOrder(_ recordID: String) async {
        isBusy = true
        error = nil
        message = nil
        defer { isBusy = false }
        do {
            try await client.reorderPhotos(recordID: recordID, ids: photos.map(\.id))
            photoOrderAtLoad = photos.map(\.id)
            message = "照片顺序已保存。"
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }

    // MARK: - 数据加载

    private func loadAll() async {
        isLoading = true
        await loadMasterData()
        async let records = client.allRecords()
        do {
            allRecords = try await records
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
        isLoading = false
    }

    private func loadMasterData() async {
        do {
            async let artistList = client.artists()
            async let dramaList = client.dramas()
            async let venueList = client.venues()
            artists = try await artistList
            dramas = try await dramaList
            venues = try await venueList
            // 切换类型后若原选中项已不存在，重置选择
            if !mergeRows.contains(where: { $0.id == targetID }) { targetID = "" }
            if !mergeRows.contains(where: { $0.id == sourceID }) { sourceID = "" }
            venueSourceIDs = venueSourceIDs.intersection(mergeRows.map(\.id))
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }
}

private struct MergeRow: Identifiable, Sendable {
    let id: String
    let name: String
    let count: Int?
    let aliases: [String]
}
