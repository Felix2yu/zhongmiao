import AppIntents
import SwiftUI
import WidgetKit

/// 控制中心里打开众妙。
struct OpenZhongmiaoIntent: AppIntent {
    static let title: LocalizedStringResource = "打开众妙"
    static let description = IntentDescription("打开众妙原生看板。")
    static let openAppWhenRun: Bool = true

    func perform() async throws -> some IntentResult {
        .result()
    }
}

/// 控制中心控件：一键回到众妙。
struct ZhongmiaoOpenControl: ControlWidget {
    static let kind = "im.yufei.zhongmiao.control.open"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: OpenZhongmiaoIntent()) {
                Label("众妙", systemImage: "sparkles.rectangle.stack")
            }
        }
        .displayName("打开众妙")
        .description("回到众妙原生看板")
    }
}

/// 控制中心控件：按已缓存演出对齐灵动岛盯场，不打开界面。
struct ZhongmiaoShowIslandControl: ControlWidget {
    static let kind = "im.yufei.zhongmiao.control.show-island"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: StartShowIntent()) {
                Label("演出盯场", systemImage: "theatermasks")
            }
        }
        .displayName("演出盯场")
        .description("按开演时间点亮或关闭灵动岛")
    }
}
