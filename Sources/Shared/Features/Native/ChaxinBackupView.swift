import SwiftUI
import UniformTypeIdentifiers
import ZhongmiaoCore

/// 察新：备份导出与从备份恢复（会覆盖设置与仓库列表）。
struct ChaxinBackupView: View {

    let baseURL: URL
    let onRestored: () -> Void

    @State private var showImporter = false
    @State private var pendingRestoreURL: URL?
    @State private var isBusy = false
    @State private var error: String?
    @State private var status: String?
    @State private var backupURL: URL?

    private let client: ChaxinClient

    init(baseURL: URL, onRestored: @escaping () -> Void) {
        self.baseURL = baseURL
        self.onRestored = onRestored
        self.client = ChaxinClient(baseURL: baseURL)
    }

    var body: some View {
        List {
            Section {
                Button {
                    Task { await exportBackup() }
                } label: {
                    HStack {
                        if isBusy { ProgressView().controlSize(.small) }
                        Text(isBusy ? "正在处理…" : "生成备份文件")
                    }
                }
                .disabled(isBusy)

                if let backupURL {
                    ShareLink(item: backupURL) {
                        Label("分享或保存 \(backupURL.lastPathComponent)", systemImage: "square.and.arrow.up")
                    }
                }
            } header: {
                Text("备份")
            } footer: {
                Text("备份包含监控仓库列表与设置，格式为 JSON。")
            }

            Section {
                Button {
                    showImporter = true
                } label: {
                    Label("从备份文件恢复", systemImage: "arrow.down.doc")
                }
                .disabled(isBusy)

                if let status {
                    Text(status).zmFont(.caption).foregroundStyle(.green)
                }
                if let error {
                    Text(error).zmFont(.caption).foregroundStyle(.red)
                }
            } header: {
                Text("恢复")
            } footer: {
                Text("恢复会用备份里的设置与仓库列表覆盖当前数据，操作不可撤销。")
            }
        }
        .navigationTitle("备份与恢复")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: [.json],
            allowsMultipleSelection: false
        ) { result in
            guard case .success(let urls) = result, let url = urls.first else { return }
            pendingRestoreURL = url
        }
        .confirmationDialog(
            "确认从备份恢复？",
            isPresented: Binding(
                get: { pendingRestoreURL != nil },
                set: { if !$0 { pendingRestoreURL = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("覆盖并恢复", role: .destructive) {
                if let url = pendingRestoreURL { Task { await restore(from: url) } }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("当前仓库列表与设置会被备份文件覆盖，无法撤销。")
        }
    }

    private func exportBackup() async {
        isBusy = true
        error = nil
        status = nil
        backupURL = nil
        defer { isBusy = false }
        do {
            let data = try await client.backupData()
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyyMMdd-HHmmss"
            let name = "chaxin-backup-\(formatter.string(from: .now)).json"
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
            try data.write(to: url, options: .atomic)
            backupURL = url
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }

    private func restore(from url: URL) async {
        pendingRestoreURL = nil
        guard url.startAccessingSecurityScopedResource() else {
            error = "无法读取所选备份文件，请重试。"
            return
        }
        defer { url.stopAccessingSecurityScopedResource() }
        isBusy = true
        error = nil
        status = nil
        defer { isBusy = false }
        do {
            let data = try Data(contentsOf: url)
            try await client.restoreBackup(data)
            status = "恢复成功，已更新设置与仓库列表。"
            onRestored()
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }
}
