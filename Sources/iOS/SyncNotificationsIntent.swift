import AppIntents
import Foundation

/// 快捷指令自动化调用的「同步通知」。
///
/// 免费账号拿不到 APNs，系统给的后台执行只有 BGTask 与快捷指令自动化两条路。
/// 用户建一条“特定时间”个人自动化并关闭“运行前询问”，到点系统在后台拉起 App
/// 执行这里：跑完一轮同步即可，不打开界面。复用 `LiveActivityIntent` 是无 APNs
/// 场景里已被验证能在后台拉起进程的写法（见 `StartShowIntent`）。
struct SyncNotificationsIntent: LiveActivityIntent {

    static let title: LocalizedStringResource = "同步通知"
    static let description = IntentDescription(
        "拉取传言主题与各应用的通知流，把新消息投递为系统通知。不打开界面。"
    )

    /// 必须是 false：自动化要静默执行，不把 App 拉到前台。
    static let openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult {
        // 被后台拉起时 AppDelegate 未必已经跑过 activate()；幂等，先挂上通知代理与网络监听。
        await AppModel.shared.activate()
        await AppModel.shared.syncAndWait(reason: "快捷指令")
        return .result()
    }
}
