import Observation
import SwiftUI
import ZhongmiaoCore

/// 原生页新增/编辑表单共用的提交状态。
///
/// 约定：同一时刻只允许一次提交；失败时表单不关闭、输入不丢、错误显示在表单内；
/// 成功后才由调用方关闭表单并刷新数据。
@MainActor
@Observable
final class FormSubmitState {

    private(set) var isSaving = false
    private(set) var error: String?

    func reset() {
        error = nil
    }

    /// 执行一次提交，返回是否成功。
    @discardableResult
    func run(_ action: @MainActor () async -> String?) async -> Bool {
        guard !isSaving else { return false }
        isSaving = true
        error = nil
        let message = await action()
        isSaving = false
        error = message
        return message == nil
    }
}

extension View {

    /// 凭据从“待验证/未配置”变成可用时，自动 reload 一次原生页。
    /// 冷启动的静默验证和设置页保存凭据都走这条路径。
    func refreshWhenIntegrationReady(
        center: IntegrationCenter,
        serviceID: String,
        action: @escaping @MainActor () -> Void
    ) -> some View {
        onChange(of: center.state(for: serviceID)) { _, state in
            if state.isUsable {
                action()
            }
        }
    }

    /// 原生集成页统一的离线提示条。
    ///
    /// 页面在离线时显示缓存数据，顶部用中性文案说明，而不是把
    /// 「网络不可达」渲染成一条像服务故障的告警。
    func integrationOfflineBanner(
        _ isOnline: Bool,
        text: String = "当前离线 · 正在显示上一次同步的数据，联网后自动刷新"
    ) -> some View {
        safeAreaInset(edge: .top, spacing: 0) {
            if !isOnline {
                OfflineBanner(text: text)
            }
        }
    }
}

/// 列表批量选择的勾选标记。
struct IntegrationSelectionMark: View {

    let isSelected: Bool

    var body: some View {
        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
            .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
    }
}

/// 离线草稿提示条。草稿为空时不渲染。
struct IntegrationOfflineDraftBanner: View {

    let drafts: [OfflineDraft]
    let onSync: () -> Void

    var body: some View {
        if !drafts.isEmpty {
            HStack(spacing: 10) {
                Label("\(drafts.count) 条离线草稿待补发", systemImage: "icloud.slash")
                    .zmFont(.caption)
                    .foregroundStyle(.orange)
                Spacer(minLength: 6)
                Button("立即同步", action: onSync)
                    .zmFont(.caption)
            }
            .padding(.vertical, 2)
        }
    }
}

/// 列表批量操作条：左侧计数，中间自定义动作，右侧完成。
/// 放在 `.safeAreaInset(edge: .bottom)` 里；动作区由调用方决定，
/// 避免为每个服务复制一份选中状态与工具栏布局。
struct IntegrationSelectionBar<Actions: View>: View {

    let count: Int
    let onSelectAll: () -> Void
    let onDone: () -> Void
    let actions: Actions

    init(
        count: Int,
        onSelectAll: @escaping () -> Void,
        onDone: @escaping () -> Void,
        @ViewBuilder actions: () -> Actions
    ) {
        self.count = count
        self.onSelectAll = onSelectAll
        self.onDone = onDone
        self.actions = actions()
    }

    var body: some View {
        HStack(spacing: 12) {
            Text("已选 \(count)")
                .zmFont(.caption, monospacedDigit: true)
            Spacer()
            Button("全选", action: onSelectAll)
                .zmFont(.caption)
            actions
            Button("完成", action: onDone)
                .zmFont(.caption)
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
    }
}
