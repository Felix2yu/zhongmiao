import SwiftUI

/// 原生页双栏布局壳。
///
/// 宽屏（iPad / macOS，即 horizontalSizeClass == .regular）时用 NavigationSplitView
/// 承载「左侧看板 + 右侧详情」；窄屏（iPhone）保持原有单列形态，详情仍走 sheet。
/// 屏内容保持不变：把现有单列内容作为 sidebar 传入，详情视图复用 sheet 里那一份。
/// 点击行为由屏内依据 `IntegrationSplitLayout.isExpanded(_:)` 分流——
/// 展开态写入 selection 让详情进右栏，紧凑态维持弹 sheet。
///
/// 判定用 horizontalSizeClass 而不是固定宽度阈值：iPad 与 macOS 恒为 regular，
/// iPhone 恒为 compact；iPadOS 17 起分屏/台前调度的过窄窗口会回落 compact，
/// 恰好自动退回单列，无需自己监听窗口尺寸。
struct IntegrationSplitLayout<Sidebar: View, Detail: View>: View {

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @ViewBuilder let sidebar: Sidebar
    @ViewBuilder let detail: Detail

    init(
        @ViewBuilder sidebar: () -> Sidebar,
        @ViewBuilder detail: () -> Detail
    ) {
        self.sidebar = sidebar()
        self.detail = detail()
    }

    private var isExpanded: Bool {
        IntegrationSplitRule.isExpanded(horizontalSizeClass)
    }

    var body: some View {
        if isExpanded {
            NavigationSplitView {
                sidebar
                    .navigationSplitViewColumnWidth(min: 320, ideal: 400, max: 520)
            } detail: {
                detail
            }
        } else {
            sidebar
        }
    }
}

/// 双栏展开判定。屏内点击分流与组件本体共用这一条规则，避免两处漂移。
/// 单独放在非泛型 enum 里：泛型类型上的静态方法引用要写全泛型参数，调用别扭。
enum IntegrationSplitRule {
    static func isExpanded(_ sizeClass: UserInterfaceSizeClass?) -> Bool {
        sizeClass == .regular
    }
}

/// 双栏右栏未选中任何条目时的占位。
struct IntegrationSplitPlaceholder: View {

    let title: String

    var body: some View {
        ContentUnavailableView(
            "未选择条目",
            systemImage: "sidebar.left",
            description: Text("在左侧点选「\(title)」的具体条目，详情会显示在这里。")
        )
    }
}
