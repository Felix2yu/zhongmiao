import SwiftUI
import UniformTypeIdentifiers
import ZhongmiaoCore

/// 牵丝：vCard 导入/导出、联系人合并与见面总览。
struct QiansiDataToolsView: View {

    let baseURL: URL
    let token: String?
    let persons: [QiansiPerson]
    let onChanged: () -> Void

    @State private var showVCardImporter = false
    @State private var isExporting = false
    @State private var isImporting = false
    @State private var vcardURL: URL?
    @State private var importResult: String?
    @State private var mergeFrom: String?
    @State private var mergeInto: String?
    @State private var confirmMerge = false
    @State private var isMerging = false
    @State private var meetings: [QiansiMeetingOverviewRow]?
    @State private var meetingsError: String?
    @State private var actionError: String?
    @State private var actionStatus: String?

    private let client: QiansiClient

    init(
        baseURL: URL,
        token: String?,
        persons: [QiansiPerson],
        onChanged: @escaping () -> Void
    ) {
        self.baseURL = baseURL
        self.token = token
        self.persons = persons
        self.onChanged = onChanged
        self.client = QiansiClient(baseURL: baseURL, token: token)
    }

    var body: some View {
        List {
            Section {
                Button {
                    Task { await exportVCard() }
                } label: {
                    HStack {
                        if isExporting { ProgressView().controlSize(.small) }
                        Text(isExporting ? "正在导出…" : "导出全部联系人为 vCard")
                    }
                }
                .disabled(isExporting)

                if let vcardURL {
                    ShareLink(item: vcardURL) {
                        Label("分享或保存 \(vcardURL.lastPathComponent)", systemImage: "square.and.arrow.up")
                    }
                }

                Button {
                    showVCardImporter = true
                } label: {
                    HStack {
                        if isImporting { ProgressView().controlSize(.small) }
                        Text(isImporting ? "正在导入…" : "从 vCard 文件导入联系人")
                    }
                }
                .disabled(isImporting)

                if let importResult {
                    Text(importResult).zmFont(.caption).foregroundStyle(.green)
                }
            } header: {
                Text("vCard")
            } footer: {
                Text("导出卡带 X-ABUID，导入回通讯录可按 UID 匹配更新而非重复新建。")
            }

            Section {
                Picker("合并来源（将被并入）", selection: $mergeFrom) {
                    Text("选择联系人").tag(nil as String?)
                    ForEach(persons) { person in
                        Text(person.name).tag(person.id as String?)
                    }
                }
                Picker("保留目标", selection: $mergeInto) {
                    Text("选择联系人").tag(nil as String?)
                    ForEach(persons) { person in
                        Text(person.name).tag(person.id as String?)
                    }
                }
                Button(role: .destructive) {
                    confirmMerge = true
                } label: {
                    HStack {
                        if isMerging { ProgressView().controlSize(.small) }
                        Text(isMerging ? "正在合并…" : "合并联系人")
                    }
                }
                .disabled(isMerging || mergeFrom == nil || mergeInto == nil || mergeFrom == mergeInto)
            } header: {
                Text("批量合并")
            } footer: {
                Text("来源联系人的往来与备忘会并入目标，来源随即移除；合并不可撤销。")
            }

            Section {
                if let meetingsError {
                    Text(meetingsError).zmFont(.caption).foregroundStyle(.red)
                } else if let meetings {
                    if meetings.isEmpty {
                        Text("还没有见面记录。").zmFont(.caption).foregroundStyle(.secondary)
                    } else {
                        ForEach(meetings) { row in
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text(row.name).zmFont(.subheadline, weight: .medium)
                                    Spacer()
                                    CapsuleTag(text: "\(row.meetingCount) 次", tint: .blue)
                                }
                                HStack(spacing: 10) {
                                    if let days = row.daysSince {
                                        Text("距上次 \(days) 天")
                                    }
                                    if let gap = row.avgGapDays {
                                        Text("平均间隔 \(gap) 天")
                                    }
                                    if let last = row.lastMeeting {
                                        Text("上次 \(last)")
                                    }
                                }
                                .zmFont(.caption2)
                                .foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                } else {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("正在加载见面总览…").zmFont(.caption).foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("见面总览")
            } footer: {
                Text("按最久没见排序；见面的口径由往来记录判定。")
            }

            if let actionStatus {
                Section {
                    Text(actionStatus).zmFont(.caption).foregroundStyle(.green)
                }
            }
            if let actionError {
                Section {
                    Text(actionError).zmFont(.caption).foregroundStyle(.red)
                }
            }
        }
        .navigationTitle("联系人工具")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task { await loadMeetings() }
        .fileImporter(
            isPresented: $showVCardImporter,
            allowedContentTypes: vcardTypes,
            allowsMultipleSelection: false
        ) { result in
            guard case .success(let urls) = result, let url = urls.first else { return }
            Task { await importVCard(from: url) }
        }
        .confirmationDialog(
            "确认合并这两位联系人？",
            isPresented: $confirmMerge,
            titleVisibility: .visible
        ) {
            Button("合并并移除来源", role: .destructive) {
                Task { await merge() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("来源联系人的往来会并入目标，操作不可撤销。")
        }
    }

    private var vcardTypes: [UTType] {
        [UTType(filenameExtension: "vcf"), UTType(filenameExtension: "vcard"), .plainText]
            .compactMap { $0 }
    }

    private func loadMeetings() async {
        meetingsError = nil
        do {
            meetings = try await client.meetingOverview()
        } catch {
            meetings = []
            meetingsError = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }

    private func exportVCard() async {
        isExporting = true
        actionError = nil
        defer { isExporting = false }
        do {
            let text = try await client.exportVCard()
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyyMMdd-HHmmss"
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("qiansi-contacts-\(formatter.string(from: .now)).vcf")
            try text.write(to: url, atomically: true, encoding: .utf8)
            vcardURL = url
        } catch {
            actionError = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }

    private func importVCard(from url: URL) async {
        guard url.startAccessingSecurityScopedResource() else {
            actionError = "无法读取所选 vCard 文件。"
            return
        }
        defer { url.stopAccessingSecurityScopedResource() }
        isImporting = true
        actionError = nil
        importResult = nil
        defer { isImporting = false }
        do {
            let text = try String(contentsOf: url, encoding: .utf8)
            let result = try await client.importVCard(text)
            importResult = "导入 \(result.imported ?? 0) 位，跳过 \(result.skipped ?? 0) 位（共 \(result.total ?? 0) 位）。"
            onChanged()
        } catch {
            actionError = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }

    private func merge() async {
        guard let from = mergeFrom, let into = mergeInto, from != into else { return }
        isMerging = true
        actionError = nil
        actionStatus = nil
        defer { isMerging = false }
        do {
            try await client.mergePerson(from: from, into: into)
            let fromName = persons.first { $0.id == from }?.name ?? from
            let intoName = persons.first { $0.id == into }?.name ?? into
            actionStatus = "已将「\(fromName)」并入「\(intoName)」。"
            mergeFrom = nil
            mergeInto = nil
            onChanged()
            await loadMeetings()
        } catch {
            actionError = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }
}
