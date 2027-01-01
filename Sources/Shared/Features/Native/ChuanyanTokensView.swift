import SwiftUI
import ZhongmiaoCore

/// 传言：令牌列表、新建与撤销（需管理员令牌）。
struct ChuanyanTokensView: View {

    let baseURL: URL
    let token: String?
    let onChanged: () -> Void

    @State private var tokens: [ChuanyanTokenMeta] = []
    @State private var isLoading = true
    @State private var error: String?
    @State private var name = ""
    @State private var permissions: Set<String> = ["publish"]
    @State private var topicPatterns = ""
    @State private var creating = false
    @State private var createdToken: String?
    @State private var revokeTarget: ChuanyanTokenMeta?

    private let client: ChuanyanClient

    init(baseURL: URL, token: String?, onChanged: @escaping () -> Void) {
        self.baseURL = baseURL
        self.token = token
        self.onChanged = onChanged
        self.client = ChuanyanClient(baseURL: baseURL, token: token)
    }

    var body: some View {
        List {
            if let error {
                Section {
                    Text(error).zmFont(.caption).foregroundStyle(.red)
                }
            }

            Section {
                TextField("令牌名称", text: $name)
                    .zmPlainTextInput()
                Toggle("允许发布", isOn: Binding(
                    get: { permissions.contains("publish") },
                    set: { allowed in
                        if allowed { permissions.insert("publish") } else { permissions.remove("publish") }
                    }
                ))
                Toggle("允许订阅", isOn: Binding(
                    get: { permissions.contains("subscribe") },
                    set: { allowed in
                        if allowed { permissions.insert("subscribe") } else { permissions.remove("subscribe") }
                    }
                ))
                TextField("主题模式（逗号分隔，留空为全部）", text: $topicPatterns)
                    .zmPlainTextInput()
                Button {
                    Task { await create() }
                } label: {
                    HStack {
                        if creating { ProgressView().controlSize(.small) }
                        Text(creating ? "创建中…" : "创建令牌")
                    }
                }
                .disabled(creating || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || permissions.isEmpty)

                if let createdToken {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("新令牌（仅显示这一次，请立即复制保存）")
                            .zmFont(.caption, weight: .semibold)
                            .foregroundStyle(.green)
                        Text(createdToken)
                            .zmFont(.caption2, design: .monospaced)
                            .textSelection(.enabled)
                        Button {
                            Pasteboard.copy(createdToken)
                        } label: {
                            Label("复制令牌", systemImage: "doc.on.doc")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            } header: {
                Text("新建令牌")
            }

            Section {
                if isLoading {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("正在加载令牌…").zmFont(.caption).foregroundStyle(.secondary)
                    }
                } else if tokens.isEmpty {
                    Text("还没有令牌。").zmFont(.caption).foregroundStyle(.secondary)
                } else {
                    ForEach(tokens) { token in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(token.name).zmFont(.subheadline, weight: .medium)
                                Spacer()
                                if token.isAdmin == true {
                                    CapsuleTag(text: "管理员", tint: .orange)
                                } else if token.revokedAt != nil {
                                    CapsuleTag(text: "已撤销", tint: .gray)
                                }
                            }
                            Text("权限：\(token.permissionTitle)")
                                .zmFont(.caption2)
                                .foregroundStyle(.secondary)
                            if let prefix = token.prefix, !prefix.isEmpty {
                                Text("前缀：\(prefix)…")
                                    .zmFont(.caption2, design: .monospaced)
                                    .foregroundStyle(.tertiary)
                            }
                            if token.revokedAt == nil && token.isAdmin != true {
                                Button(role: .destructive) {
                                    revokeTarget = token
                                } label: {
                                    Label("撤销", systemImage: "trash")
                                }
                                .buttonStyle(.borderless)
                                .controlSize(.small)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            } header: {
                Text("已有令牌")
            } footer: {
                Text("令牌管理需要管理员权限；撤销后立即失效，不可恢复。")
            }
        }
        .navigationTitle("令牌管理")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task { await load() }
        .confirmationDialog(
            revokeTarget.map { "撤销令牌「\($0.name)」？" } ?? "撤销令牌",
            isPresented: Binding(
                get: { revokeTarget != nil },
                set: { if !$0 { revokeTarget = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("撤销", role: .destructive) {
                if let target = revokeTarget { Task { await revoke(target) } }
            }
            Button("取消", role: .cancel) {}
        }
    }

    private func load() async {
        isLoading = true
        error = nil
        defer { isLoading = false }
        do {
            tokens = try await client.tokens()
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }

    private func create() async {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !permissions.isEmpty else { return }
        creating = true
        error = nil
        createdToken = nil
        defer { creating = false }
        let patterns = topicPatterns.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        do {
            let created = try await client.createToken(
                name: trimmed,
                permissions: permissions.sorted(),
                topicPatterns: patterns
            )
            createdToken = created.token
            name = ""
            onChanged()
            await load()
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }

    private func revoke(_ token: ChuanyanTokenMeta) async {
        revokeTarget = nil
        error = nil
        do {
            try await client.revokeToken(id: token.id)
            onChanged()
            await load()
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }
}
