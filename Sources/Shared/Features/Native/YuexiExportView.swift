import SwiftUI
import ZhongmiaoCore

/// 月汐：导出全部或指定记录人的 JSON 备份。
struct YuexiExportView: View {

    let baseURL: URL
    let cookie: String
    let persons: [YuexiPerson]

    @State private var selectedPersonID: Int64?
    @State private var isLoading = false
    @State private var error: String?
    @State private var exportURL: URL?

    var body: some View {
        List {
            Section {
                Picker("导出范围", selection: $selectedPersonID) {
                    Text("全部记录").tag(nil as Int64?)
                    ForEach(persons) { person in
                        Text(person.name).tag(person.id as Int64?)
                    }
                }
                .pickerStyle(.menu)

                Button {
                    Task { await generate() }
                } label: {
                    HStack {
                        if isLoading { ProgressView().controlSize(.small) }
                        Text(isLoading ? "正在生成…" : "生成导出文件")
                    }
                }
                .disabled(isLoading)

                if let error {
                    Text(error).zmFont(.caption).foregroundStyle(.red)
                }

                if let exportURL {
                    ShareLink(item: exportURL) {
                        Label("分享或保存 \(exportURL.lastPathComponent)", systemImage: "square.and.arrow.up")
                    }
                }
            } header: {
                Text("数据导出")
            } footer: {
                Text("导出文件为 JSON，包含所选范围的周期记录与每日日志；生成后可保存到本机或分享。")
            }
        }
        .navigationTitle("导出记录")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private func generate() async {
        isLoading = true
        error = nil
        exportURL = nil
        defer { isLoading = false }
        do {
            let data = try await YuexiClient(baseURL: baseURL, cookie: cookie)
                .exportData(personID: selectedPersonID)
            let name = selectedPersonID.map { "yuexi_person_\($0).json" } ?? "yuexi_all.json"
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
            try data.write(to: url, options: .atomic)
            exportURL = url
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }
}
