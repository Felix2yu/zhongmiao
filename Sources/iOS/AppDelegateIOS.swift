#if os(iOS)
import UIKit

final class AppDelegate: NSObject, UIApplicationDelegate {

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        // 通知代理与网络监听必须尽早挂上，否则冷启动期间的点击事件会丢。
        AppModel.shared.activate()
        BackgroundSync.register()
        return true
    }

    func applicationDidEnterBackground(_ application: UIApplication) {
        AppModel.shared.persistOnBackground()
    }

    func applicationWillEnterForeground(_ application: UIApplication) {
        AppModel.shared.refreshAuthorization()
    }

    /// 系统为后台 URLSession（充电长轮询链）投递完成事件时唤醒 App：进程可能是被重新拉起的，
    /// 先按当前状态把链接上（设置事件处理器并续跳），再把系统的完成回调交给链，
    /// 由代理的 `urlSessionDidFinishEvents` 在事件全部投递后调用。
    func application(
        _ application: UIApplication,
        handleEventsForBackgroundURLSession identifier: String,
        completionHandler: @escaping () -> Void
    ) {
        guard identifier == ChuanyanWaitChain.sessionIdentifier else { return }
        AppModel.shared.startChargingWaitIfNeeded()
        ChuanyanWaitChain.shared.handleBackgroundEvents(completionHandler: completionHandler)
    }

    // 注意：SwiftUI App 走 Scene 生命周期，`applicationDidBecomeActive` 不会被派发。
    // 前台对齐放在 `ZhongmiaoApp` 的 `scenePhase` 里。

    func application(
        _ application: UIApplication,
        didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
    ) {
        let token = deviceToken.map { String(format: "%02x", $0) }.joined()
        NotificationCenter.default.post(name: .zhongmiaoPushToken, object: token)
    }

    func application(
        _ application: UIApplication,
        didFailToRegisterForRemoteNotificationsWithError error: any Error
    ) {
        Task { @MainActor in
            AppModel.shared.appendLog("APNs 注册失败：\(error.localizedDescription)")
        }
    }
}
#endif
