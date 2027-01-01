import SwiftUI
import UniformTypeIdentifiers
import ZhongmiaoCore

/// 青野：CSV 批量导入（植物/任务，先预览再确认）与在线植物库按 pid 导入。
struct QingyeImportView: View {

    let baseURL: URL
    let onChanged: () -> Void

    @State private var kind = "plants"
    @State private var csvText = ""
    @State private var fileName = ""
    @State private var showImporter = false
    @State private var preview: QingyeImportPreview?
    @State private var acceptedLines: Set<Int> = []
    @State private var result: QingyeImportResult?
    @State private var pid = ""
    @State private var libraryResult: String?
    @State private var isBusy = false
    @State private var error: String?

    private let client: QingyeClient

    init(baseURL: URL, onChanged: @escaping () -> Void) {
        self.baseURL = baseURL
        self.onChanged = onChanged
        self.client = QingyeClient(baseURL: baseURL)
    }

    var body: some View {
        List {
            Section {
                Picker("导入类型", selection: $kind) {
                    Text("植物").tag("plants")
                    Text("任务").tag("tasks")
                }
                .pickerStyle(.segmented)
                .onChange(of: kind) { _, _ in
                    preview = nil
                    result = nil
                }

                Button {
                    showImporter = true
                } label: {
                    Label(fileName.isEmpty ? "选择 CSV 文件" : "CSV：\(fileName)", systemImage: "doc.text")
                }

                if let preview {
                    LabeledContent("解析摘要", value: preview.summary ?? "—")
                    LabeledContent("可导入", value: "\(preview.valid ?? 0) 行")
                    LabeledContent("错误", value: "\(preview.invalid ?? 0) 行")

                    ForEach(preview.rows) { row in
                        HStack(spacing: 8) {
                            if row.isImportable {
                                Image(systemName: acceptedLines.contains(row.line) ? "checkmark.square.fill" : "square")
                                    .foregroundStyle(.blue)
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        if acceptedLines.contains(row.line) {
                                            acceptedLines.remove(row.line)
                                        } else {
                                            acceptedLines.insert(row.line)
                                        }
                                    }
                            } else {
                                Image(systemName: "xmark.circle")
                                    .foregroundStyle(.red)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text("第 \(row.line) 行 · \(row.statusTitle)")
                                    .zmFont(.caption, weight: .medium)
                                if let reason = row.reason, !reason.isEmpty {
                                    Text(reason).zmFont(.caption2).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .padding(.vertical, 2)
                    }

                    Button {
                        Task { await confirmImport() }
                    } label: {
                        HStack {
                            if isBusy { ProgressView().controlSize(.small) }
                            Text(isBusy ? "正在导入…" : "确认导入 \(acceptedLines.count) 行")
                        }
                    }
                    .disabled(isBusy || acceptedLines.isEmpty)
                }

                if let result {
                    Text(result.message ?? "已创建 \(result.created ?? 0) 条，跳过 \(result.skipped ?? 0) 条。")
                        .zmFont(.caption)
                        .foregroundStyle(.green)
                }
                if let error {
                    Text(error).zmFont(.caption).foregroundStyle(.red)
                }
            } header: {
                Text("CSV 批量导入")
            } footer: {
                Text("先上传预览逐行校验结果，勾选要导入的行后再确认落库；表头模板可在网页版下载。")
            }

            Section {
                TextField("植物库 PID", text: $pid)
                    .zmPlainTextInput()
                Button {
                    Task { await importFromLibrary() }
                } label: {
                    HStack {
                        if isBusy { ProgressView().controlSize(.small) }
                        Text(isBusy ? "正在导入…" : "按 PID 导入植物")
                    }
                }
                .disabled(isBusy || pid.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if let libraryResult {
                    Text(libraryResult).zmFont(.caption).foregroundStyle(.green)
                }
            } header: {
                Text("在线植物库")
            } footer: {
                Text("输入植物库条目的 PID，服务端会抓取资料并创建植物与默认养护任务。")
            }
        }
        .navigationTitle("导入")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: [.commaSeparatedText, .plainText],
            allowsMultipleSelection: false
        ) { result in
            guard case .success(let urls) = result, let url = urls.first else { return }
            Task { await pickCSV(url) }
        }
    }

    private func pickCSV(_ url: URL) async {
        guard url.startAccessingSecurityScopedResource() else {
            error = "无法读取所选 CSV 文件。"
            return
        }
        defer { url.stopAccessingSecurityScopedResource() }
        error = nil
        preview = nil
        result = nil
        do {
            let text = try String(contentsOf: url, encoding: .utf8)
            csvText = text
            fileName = url.lastPathComponent
            isBusy = true
            defer { isBusy = false }
            let parsed = try await client.importPreview(kind: kind, csvText: text, filename: url.lastPathComponent)
            preview = parsed
            acceptedLines = Set(parsed.rows.filter(\.isImportable).map(\.line))
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }

    private func confirmImport() async {
        guard !csvText.isEmpty else { return }
        isBusy = true
        error = nil
        result = nil
        defer { isBusy = false }
        do {
            let done = try await client.importConfirm(
                kind: kind,
                csvText: csvText,
                accepted: acceptedLines.sorted()
            )
            result = done
            onChanged()
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }

    private func importFromLibrary() async {
        let trimmed = pid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isBusy = true
        error = nil
        libraryResult = nil
        defer { isBusy = false }
        do {
            let imported = try await client.importLibraryPlant(pid: trimmed)
            libraryResult = imported.message ?? "已导入「\(imported.name ?? trimmed)」。"
            onChanged()
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }
}
