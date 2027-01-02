import Foundation
import Observation
import UserNotifications
import WebKit
import WidgetKit
import ZhongmiaoCore
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// `loadServerChuanyanTopics()` 的失败原因（`Result` 的 Failure 需要符合 `Error`）。
struct ChuanyanTopicsError: Error, Sendable {
    var message: String
}

/// 应用状态中枢。
///
/// 约定：
/// - 所有 UI 可写状态都在主线程；
/// - 网络与磁盘在 actor / URLSession 里完成，结果回主线程合并；
/// - 设置变更即落盘（UserDefaults），崩溃也不会丢配置。
@MainActor
@Observable
final class AppModel {

    static let shared = AppModel()

    // MARK: - 可观察状态

    var settings: AppSettings
    private(set) var snapshot: NotificationSnapshot = .empty
    private(set) var health: [String: ServiceHealth] = [:]
    private(set) var isSyncing = false
    /// 同步途中又被触发时记下原因，当前这轮结束后补跑一次。
    private var pendingSyncReason: String?
    private(set) var isProbing = false
    private(set) var lastReport: SyncReport?
    private(set) var authorization: UNAuthorizationStatus = .notDetermined
    private(set) var pushToken: String?
    private(set) var pushError: String?
    private(set) var log: [String] = []
    /// 进入网页版的次数与停留时长，只在本机聚合，用于判断哪些服务仍依赖网页兜底。
    private(set) var webVisits: [WebVisitSummary] = WebVisitStore.load()
    /// 独立订阅的传言主题（不属于任何应用），按需轮询进收件箱。
    private(set) var chuanyanTopics: [String]
    /// 缓存中尚未散场的演出，供设置页展示与提醒排程使用。
    private(set) var shows: [Show] = []
    /// 系统日历授权被拒或失效时的可读提示，设置页展示；授权成功后清空。
    var calendarAccessNotice: String?
    var toast: String?
    /// 通知点击 / 系统深链请求打开的服务页。
    var pendingRoute: Route?

    let network = NetworkMonitor()
    let integrations: IntegrationCenter
    /// 开演闹钟。只有 iOS 有 AlarmKit，所以整块只在 iOS 存在。
    #if os(iOS)
    let showAlarms = ShowAlarmScheduler()
    #endif

    private let scheduler: NotificationScheduler
    private let engine: NotificationEngine
    private let feeds = FeedClients()
    private let showStore = ShowStore.standard()
    private let showScheduler = ShowScheduler()
    private var notificationDelegate: NotificationDelegate?
    private var observers: [NSObjectProtocol] = []
    private var hasActivated = false
    /// 服务端上次拒绝「标记已读」时用的令牌。换了令牌才值得再试。
    private var chuanyanRejectedToken: String?
    /// 前台实时通道：传言 SSE 客户端 + 30 秒兜底轮询。
    private let chuanyanStream = ChuanyanStreamCoordinator()
    private var foregroundPollTask: Task<Void, Never>?
    private var realtimeRunning = false
    private var lastStreamSyncAt = Date.distantPast
    private var streamSyncScheduled = false
    /// 传言实时流是否已建连（诊断与设置页展示）。
    private(set) var chuanyanStreamConnected = false
    /// 最近一次后台刷新真正跑完的时间（诊断与设置页展示）。
    private(set) var lastBackgroundSyncAt: Date?
    #if os(iOS)
    private var backgroundTaskID: UIBackgroundTaskIdentifier = .invalid
    private var backgroundGraceTask: Task<Void, Never>?
    /// 充电时的后台长轮询链（仅后台、仅充电运行；拔电即停）。
    private let chargingWait = ChuanyanWaitChain.shared
    private var chargingWaitActive = false
    private var chargingWaitHops = 0
    private var chargingWaitFailureCount = 0
    private var chargingWaitSyncScheduled = false
    private var chargingWaitRetryTask: Task<Void, Never>?
    private var chargingWaitBatteryObserver: NSObjectProtocol?
    /// 最近一次被后台长轮询唤醒并触发同步的时间（诊断与设置页展示）。
    private(set) var lastChargingWaitAt: Date?
    /// 后台长轮询最近一次失败或停止的原因（诊断与设置页展示）。
    private(set) var chargingWaitNote: String?
    #endif

    // MARK: - 页面路由

    struct Route: Hashable, Identifiable {
        var serviceID: String
        var url: URL?
        /// 原生页内的具体条目（某场演出、某天日记…）。点通知直达这一条。
        var target: NativeTarget?
        /// 用户在原生页里主动切到网页版，或设置里勾了“优先网页版”。
        var preferWeb: Bool

        var id: String {
            let targetPart = target.map { "\($0.kind)=\($0.identifier)" } ?? "root"
            return "\(serviceID)#\(url?.absoluteString ?? "root")#\(targetPart)#\(preferWeb)"
        }

        init(serviceID: String, url: URL? = nil, target: NativeTarget? = nil, preferWeb: Bool = false) {
            self.serviceID = serviceID
            self.url = url
            self.target = target
            self.preferWeb = preferWeb
        }
    }

    // MARK: - 初始化

    private init() {
        #if DEBUG
        IntegrationDebugSeed.applyIfNeeded()
        #endif
        // 先迁移明文密钥，再读设置；迁移成功后原始 JSON 里的键会被删除。
        let migration = LegacySecretMigration.run()
        let secrets = SecretStore()
        self.integrations = IntegrationCenter(secrets: secrets)

        let settings = SettingsStorage.load()
        self.settings = settings
        self.chuanyanTopics = ChuanyanSubscriptionStore.load()
        let scheduler = NotificationScheduler()
        self.scheduler = scheduler
        self.engine = NotificationEngine(scheduler: scheduler, capacity: settings.inboxCapacity)

        if !migration.isEmpty {
            appendLog("密钥迁移：\(migration.logText)")
        }
        #if DEBUG
        if let preview = IntegrationDebugSeed.previewServiceID {
            pendingRoute = Route(serviceID: preview)
        }
        // 调试用：直接注入一个原生条目目标，验证「点通知直达某一条」。
        if let target = IntegrationDebugSeed.nativeTarget,
           let serviceID = IntegrationDebugSeed.nativeTargetServiceID,
           ServiceCatalog.service(id: serviceID) != nil {
            pendingRoute = Route(serviceID: serviceID, target: target)
        }
        #endif

        integrations.baseURLProvider = { [weak self] serviceID in
            guard let self, let service = ServiceCatalog.service(id: serviceID) else { return nil }
            return self.url(for: service)
        }
    }

    // 旧调用点仍按属性读取；实际值来自 Keychain。
    var mujianToken: String { integrations.secrets.value(for: .mujian) }
    var chuanyanToken: String { integrations.secrets.value(for: .chuanyan) }
    var relaySecret: String { integrations.secrets.value(for: .relay) }

    /// 由 AppDelegate 调用：注册通知代理、启动网络监听。必须早于页面加载。
    func activate() {
        guard !hasActivated else { return }
        hasActivated = true

        scheduler.registerCategories()
        showScheduler.registerCategories()
        integrations.registerReminderCategory()

        let delegate = NotificationDelegate(
            onOpen: { serviceID, urlString, target in
                Task { @MainActor in
                    AppModel.shared.handleNotificationOpen(serviceID: serviceID, urlString: urlString, target: target)
                }
            },
            onShowAction: { action, showID in
                Task { @MainActor in
                    AppModel.shared.handleShowAction(action, showID: showID)
                }
            },
            onIntegrationOpen: { serviceID, target in
                Task { @MainActor in
                    AppModel.shared.handleIntegrationNotification(serviceID: serviceID, target: target)
                }
            }
        )
        notificationDelegate = delegate
        UNUserNotificationCenter.current().delegate = delegate

        network.onReconnect = { [weak self] in
            self?.handleReconnect()
        }
        network.start()

        NotificationCenter.default.addObserver(
            forName: .zhongmiaoPushToken,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let token = note.object as? String
            Task { @MainActor in self?.handlePushToken(token) }
        }

        appendLog("启动完成 · \(Platform.platformName)")
    }

    /// 首帧后执行：刷新快照、申请状态、触发一次同步。
    func bootstrap() async {
        configureReminderRebuilders()
        refreshSnapshot()
        authorization = await scheduler.authorizationStatus()
        if await scheduler.isDeliveryAllowed() {
            registerForRemoteNotifications()
        }
        scheduleBackgroundRefresh()
        scheduleShowRefresh()
        syncNow(reason: "启动")
        startRealtimeChannels()
        refreshWidgetSnapshot()
        if network.isOnline {
            await integrations.flushOfflineDrafts()
        }
        #if DEBUG
        if IntegrationDebugSeed.previewServiceID == nil {
            await refreshShows()
        }
        #else
        await refreshShows()
        #endif
        Task { await validateIntegrationsOnLaunch() }
    }

    /// 设置页改提醒开关/时刻后，用持久化快照重建计划。
    /// 不实例化页面、不发起网络请求；没有缓存的应用等首次打开时再排程。
    private func configureReminderRebuilders() {
        let center = integrations
        center.registerReminderRebuilder(serviceID: "qiansi") { [weak self] in
            guard let self,
                  let service = ServiceCatalog.service(id: "qiansi"),
                  let baseURL = self.url(for: service) else { return }
            await QiansiModel(service: service, baseURL: baseURL, center: center).loadCache()
        }
        center.registerReminderRebuilder(serviceID: "qingye") { [weak self] in
            guard let self,
                  let service = ServiceCatalog.service(id: "qingye"),
                  let baseURL = self.url(for: service) else { return }
            await QingyeModel(service: service, baseURL: baseURL, center: center).loadCache()
        }
        center.registerReminderRebuilder(serviceID: "shenshi") { [weak self] in
            guard let self,
                  let service = ServiceCatalog.service(id: "shenshi"),
                  let baseURL = self.url(for: service) else { return }
            await ShenshiModel(service: service, baseURL: baseURL, center: center).loadCache()
        }
        center.registerReminderRebuilder(serviceID: "yuexi") { [weak center] in
            guard let center else { return }
            let preference = center.preference(for: "yuexi")
            let cached = await center.cache.load(YuexiSnapshot.self, serviceID: "yuexi")
            let plans = cached?.payload.reminderPlans(
                hour: preference.reminderHour,
                minute: preference.reminderMinute
            ) ?? []
            await center.syncReminders(serviceID: "yuexi", plans: plans)
        }
        center.registerReminderRebuilder(serviceID: "diarum") { [weak center] in
            guard let center else { return }
            let preference = center.preference(for: "diarum")
            let cached = await center.cache.load(DiarumSnapshot.self, serviceID: "diarum")
            let cachedToday = cached?.payload.today
            let isTodayCached = cachedToday?.date == QiansiLocalDate.dayString(.now)
            let plans = isTodayCached ? DiarumReminderPlanner.plan(
                hasEntryToday: cachedToday?.hasContent ?? false,
                hour: preference.reminderHour,
                minute: preference.reminderMinute,
                title: preference.reminderTitle,
                body: preference.reminderBody
            ) : []
            let systemPlans = DiarumReminderPlanner.daily(
                hour: preference.reminderHour,
                minute: preference.reminderMinute,
                title: preference.reminderTitle,
                body: preference.reminderBody
            )
            await center.syncReminders(
                serviceID: "diarum",
                plans: plans,
                systemPlans: systemPlans
            )
        }
        Task { await center.rebuildReminders(serviceID: "diarum") }
    }

    /// 冷启动静默验证已配置的原生接入；未配置的应用不发起请求。
    func validateIntegrationsOnLaunch() async {
        // 逐个校验。并发跑会把主线程压满（每个不可达的服务要等满 15s 超时），
        // 连带 UI 自动化都插不进事件，所以这里坚持串行。
        // 但要把「用户正要打开的那个应用」排到最前，否则点进去先看到一堆加载中。
        var ordered = IntegrationCatalog.integrated
        if let pending = pendingRoute?.serviceID,
           let index = ordered.firstIndex(where: { $0.serviceID == pending }),
           index > 0 {
            ordered.insert(ordered.remove(at: index), at: 0)
        }
        for definition in ordered {
            guard let service = ServiceCatalog.service(id: definition.serviceID),
                  let baseURL = url(for: service) else { continue }
            await integrations.validateIfConfigured(serviceID: definition.serviceID, baseURL: baseURL)
        }
    }

    // MARK: - 演出

    /// 刷新演出缓存并重排提醒。
    ///
    /// 两个数据源各自失败都只记日志、不清缓存：一次网络抖动不该让已经排好的提醒消失。
    func refreshShows() async {
        guard settings.showsEnabled else {
            await showScheduler.cancelAll()
            #if os(iOS)
            await showAlarms.cancelAll()
            #endif
            shows = []
            return
        }

        let outcome = await showStore.refresh(settings: settings, token: mujianToken)
        shows = outcome.library.upcoming()

        if let error = outcome.apiError { appendLog("幕间演出拉取失败：\(error)") }
        if let error = outcome.calendarError { appendLog("日历读取失败：\(error)") }

        // 封面链路的第一段：后端到底有没有返回 coverUrl。
        // 没有这行日志时，「后端没给地址」和「下载失败」看起来完全一样。
        let mujianShows = shows.filter { $0.source == .mujian }
        if settings.showsUseMujianAPI, !mujianShows.isEmpty, outcome.apiError == nil {
            let withCover = mujianShows.filter { $0.coverURL != nil }.count
            appendLog("幕间演出：\(mujianShows.count) 场，\(withCover) 场带封面")
        }

        // 权限在系统设置里被收回时，不能留下「开关开着但读不到」的假状态。
        if outcome.calendarAccessDenied {
            updateSettings { $0.showsUseCalendar = false }
            calendarAccessNotice = "系统日历权限不可用，已自动关闭「读取系统日历」。请到「设置 → 隐私与安全性 → 日历」允许众妙访问后重新打开。"
        }

        await syncShowReminders()
        await alignShowIsland()
        #if os(iOS)
        // 照旧由系统持有：这里只校正界面状态（系统里被删掉的、已响过的收尾）。
        await showAlarms.reconcile()
        #endif
    }

    /// 打开 App 也是开岛触发点之一：命中窗口就直接亮起来，不必等自动化。
    ///
    /// 硬约束：`Activity.request` 要求 App 处于 **active**，否则直接抛
    /// `Target is not foreground`。冷启动时刷新演出是在 `didFinishLaunching` 阶段发起的，
    /// 那一刻还没 active，这一下必然失败。
    ///
    /// 处理方式：**不拦截**，照样发请求，失败也不打扰用户——`scenePhase` 变为 active 时
    /// 会自动重试一次。之所以不能用「前台才发」来挡，是因为快捷指令跑 `LiveActivityIntent`
    /// 时 App 同样不在前台，挡掉就把主力触发路径一起废了。
    func alignShowIsland() async {
        #if os(iOS)
        guard settings.showsEnabled else {
            await ShowIslandController.shared.endAll()
            return
        }
        let outcome = await ShowIslandController.shared.align(
            shows: shows,
            lead: settings.showsIslandLead
        )
        if !outcome.isSuccess, UIApplication.shared.applicationState == .active {
            appendLog("灵动岛：\(outcome.logText)")
        }
        #endif
    }

    /// 把当前缓存重排成系统通知。提前量或开关变动后单独调用即可，无需重新联网。
    func syncShowReminders() async {
        guard settings.showsEnabled else { return }
        let outcome = await showScheduler.sync(shows, lead: settings.showsReminderLead)
        // 只在真的排了新提醒时记录，避免每次刷新都刷一条。
        if outcome.scheduled > 0 {
            let failed = outcome.coversFailed > 0 ? "，失败 \(outcome.coversFailed)" : ""
            appendLog(
                "演出提醒：排程 \(outcome.scheduled) 条，封面 \(outcome.coversReady)/\(outcome.coversRequested)\(failed)"
            )
        }
    }

    /// 演出通知上的按钮。
    func handleShowAction(_ action: String, showID: String) {
        guard let show = shows.first(where: { $0.id == showID }) else { return }
        switch action {
        case ShowScheduler.watchActionIdentifier:
            // 通知把 App 拉到前台，此刻开岛必成——这是唯一 100% 可靠的开岛路径。
            #if os(iOS)
            Task { @MainActor in
                let outcome = await ShowIslandController.shared.align(
                    shows: AppModel.shared.shows,
                    lead: AppModel.shared.settings.showsIslandLead
                )
                AppModel.shared.appendLog("盯场：\(outcome.logText)")
            }
            #endif
            openShow(show)
        default:
            openShow(show)
        }
    }

    /// 处理 `zhongmiao://` 深链：小组件、系统日历事件、提醒事项、快捷指令都可回到这里。
    ///
    /// 只把链接翻译成 `pendingRoute`，页面切换交给 `RootView` 消费——
    /// 冷启动时首帧可能还没渲染，靠状态而不是直接 push 才不会丢。
    func handleDeepLink(_ url: URL) {
        let link = DeepLink.parse(url)
        guard let service = link.service else {
            appendLog("未识别的深链：\(url.absoluteString)")
            return
        }
        pendingRoute = Route(serviceID: service.serviceID, target: service.target)
    }

    /// Spotlight 命中回跳。`zm:service:<id>` 打开服务页，`zm:show:<id>` 直达该场演出。
    @MainActor
    func handleSpotlight(identifier: String) -> Bool {
        if identifier.hasPrefix("zm:service:") {
            let serviceID = String(identifier.dropFirst("zm:service:".count))
            guard let url = DeepLink.url(serviceID: serviceID) else { return false }
            handleDeepLink(url)
            return true
        }
        if identifier.hasPrefix("zm:show:") {
            let showID = String(identifier.dropFirst("zm:show:".count))
            Task { @MainActor in
                let library = await ShowStore.standard().snapshot()
                if let show = library.upcoming().first(where: { $0.id == showID }) {
                    openShow(show)
                } else if let url = DeepLink.url(serviceID: "mujian") {
                    handleDeepLink(url)
                }
            }
            return true
        }
        return false
    }

    private func openShow(_ show: Show) {
        guard let service = ServiceCatalog.service(id: "mujian") else { return }
        pendingRoute = Route(serviceID: service.id, url: show.url ?? url(for: service))
    }

    // MARK: - 地址解析

    func url(for service: ServiceDefinition) -> URL? {
        #if DEBUG
        if let previewURL = IntegrationDebugSeed.baseURL(for: service.id) {
            return previewURL
        }
        #endif
        return ServiceURLResolver.url(
            for: service,
            settings: settings.addressing,
            override: settings.preference(for: service).urlOverride
        )
    }

    func url(for route: Route) -> URL? {
        guard let service = ServiceCatalog.service(id: route.serviceID) else { return nil }
        if let exact = route.url { return exact }
        return url(for: service)
    }

    /// 传言的服务器地址。
    ///
    /// 传言本身也是一个服务，地址覆盖统一写在「服务与接入 → 传言」里，
    /// 与主题浏览、通知同步共用同一份配置。旧版本把这一项单独存在
    /// `ntfyBaseURLOverride`（「传言主题」页里那个输入框），仍作为回落读取一次，
    /// 避免升级后已填的地址失效。
    func resolvedChuanyanBase() -> URL? {
        guard let service = ServiceCatalog.service(id: "chuanyan") else { return nil }
        let serviceOverride = settings.preference(for: service).urlOverride?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !serviceOverride.isEmpty {
            return url(for: service)
        }
        let legacy = settings.chuanyanBaseURLOverride.trimmingCharacters(in: .whitespacesAndNewlines)
        if !legacy.isEmpty {
            let normalized = legacy.contains("://") ? legacy : "https://" + legacy
            return URL(string: normalized)
        }
        return url(for: service)
    }

    func relayURL() -> URL? {
        let raw = settings.relayURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        return URL(string: raw.contains("://") ? raw : "https://" + raw)
    }

    // MARK: - 传言主题订阅

    /// 订阅一个传言主题。返回错误文案；成功后立即同步一次。
    @discardableResult
    func subscribeChuanyanTopic(_ raw: String) -> String? {
        guard let topic = ChuanyanTopic.normalized(raw) else {
            return ChuanyanTopic.validationMessage(for: raw) ?? "主题名不合法"
        }
        guard !chuanyanTopics.contains(topic) else { return nil }
        chuanyanTopics.append(topic)
        ChuanyanSubscriptionStore.save(chuanyanTopics)
        appendLog("订阅传言主题：\(topic)")
        syncNow(reason: "订阅传言主题")
        refreshRealtimeChannels()
        return nil
    }

    func unsubscribeChuanyanTopic(_ topic: String) {
        guard chuanyanTopics.contains(topic) else { return }
        chuanyanTopics.removeAll { $0 == topic }
        ChuanyanSubscriptionStore.save(chuanyanTopics)
        appendLog("取消订阅传言主题：\(topic)")
        refreshRealtimeChannels()
    }

    func isChuanyanTopicSubscribed(_ topic: String) -> Bool {
        chuanyanTopics.contains(topic)
    }

    /// 拉取令牌主题范围内的主题（`GET /api/v1/hub/topics`，需要 subscribe 权限）。
    func loadServerChuanyanTopics() async -> Result<[String], ChuanyanTopicsError> {
        guard let base = resolvedChuanyanBase() else {
            return .failure(ChuanyanTopicsError(
                message: "还没有可用的传言地址。先到「接入方式」配置基础域名，或在本页填写传言地址。"
            ))
        }
        guard !chuanyanToken.isEmpty else {
            return .failure(ChuanyanTopicsError(
                message: "还没有配置传言访问令牌。请到「服务与接入 → 传言」填写应用令牌。"
            ))
        }
        do {
            return .success(try await feeds.fetchChuanyanTopics(base: base, token: chuanyanToken))
        } catch {
            return .failure(ChuanyanTopicsError(message: Self.describe(error)))
        }
    }

    // MARK: - 同步

    func buildTargets() -> [SyncTarget] {
        let chuanyanBase = resolvedChuanyanBase()
        let relay = relayURL()
        var targets: [SyncTarget] = []

        for service in ServiceCatalog.all {
            let pref = settings.preference(for: service)
            guard pref.notificationsEnabled else { continue }
            guard let base = url(for: service) else { continue }

            let feedPath = pref.feedPath?.trimmingCharacters(in: .whitespacesAndNewlines)
            let topic = pref.chuanyanTopic?.trimmingCharacters(in: .whitespacesAndNewlines)
            let hasFeed = !(feedPath ?? "").isEmpty
            let hasTopic = !(topic ?? "").isEmpty

            // 有专属通道就不再走中继，避免同一条事件被拉两次（虽然去重能兜住）。
            let useRelay = relay != nil && !hasFeed && !hasTopic
            guard hasFeed || hasTopic || useRelay else { continue }

            targets.append(
                SyncTarget(
                    serviceID: service.id,
                    serviceName: service.name,
                    baseURL: base,
                    feedPath: hasFeed ? feedPath : nil,
                    chuanyanTopic: hasTopic ? topic : nil,
                    chuanyanBaseURL: hasTopic ? chuanyanBase : nil,
                    chuanyanToken: chuanyanToken,
                    relayURL: useRelay ? relay : nil,
                    relaySecret: relaySecret
                )
            )
        }

        // 独立订阅的主题：不属于任何应用，用 `chuanyan:<topic>` 当伪服务 id，
        // 让游标、去重键与展示都按主题分开（详见 ChuanyanTopic）。
        if let chuanyanBase {
            for topic in chuanyanTopics {
                targets.append(
                    SyncTarget(
                        serviceID: ChuanyanTopic.serviceID(for: topic),
                        serviceName: topic,
                        baseURL: chuanyanBase,
                        feedPath: nil,
                        chuanyanTopic: topic,
                        chuanyanBaseURL: chuanyanBase,
                        chuanyanToken: chuanyanToken,
                        relayURL: nil,
                        relaySecret: ""
                    )
                )
            }
        }
        return targets
    }

    func syncNow(reason: String = "手动") {
        guard !isSyncing else {
            // 同步途中又被触发——典型是断网时发起、途中网络恢复。直接 return 会把
            // 这次补拉丢掉，用户要等到下次打开 App 才收到通知。记下来，等当前这轮
            // 结束后用最新的网络状态和设置补跑一次。手动同步优先级最高。
            if reason == "手动" || pendingSyncReason == nil {
                pendingSyncReason = reason
            }
            return
        }
        isSyncing = true

        Task {
            await runSyncLoop(startingWith: reason)
        }
    }

    /// 跑一轮同步并等它真正结束再返回。快捷指令自动化在后台拉起 App 时用：
    /// 进程随时会被挂起，不能像前台那样把工作交给一个后台 Task 就走。
    func syncAndWait(reason: String) async {
        while isSyncing {
            if Task.isCancelled { return }
            try? await Task.sleep(for: .milliseconds(100))
        }
        isSyncing = true
        await runSyncLoop(startingWith: reason)
    }

    private func runSyncLoop(startingWith reason: String) async {
        var nextReason: String? = reason
        while let currentReason = nextReason {
            // 每轮都重新取：补跑时要拿恢复后的在线状态与最新设置。
            let targets = buildTargets()
            let online = network.isOnline
            let lookback = settings.lookbackHours
            let result = await engine.sync(targets: targets, isOnline: online, lookbackHours: lookback)
            snapshot = result.snapshot
            lastReport = result.report
            appendLog("同步（\(currentReason)）：\(result.report.summaryText)")
            if currentReason == "手动" || result.report.inserted > 0 {
                toast = result.report.summaryText
            }
            nextReason = pendingSyncReason
            pendingSyncReason = nil
        }
        isSyncing = false
        refreshWidgetSnapshot()
    }

    /// 重连：先把积压投递掉，再全量补拉一次，并把前台流按新网络重连。
    func handleReconnect() {
        appendLog("网络已恢复，开始补发")
        Task { await integrations.flushOfflineDrafts() }
        syncNow(reason: "重连")
        refreshRealtimeChannels(force: true)
    }

    func refreshSnapshot() {
        Task {
            snapshot = await engine.snapshot(isSyncing: isSyncing)
        }
    }

    // MARK: - 通知权限与推送

    func requestNotificationPermission() async {
        let granted = await scheduler.requestAuthorization()
        authorization = await scheduler.authorizationStatus()
        appendLog(granted ? "已获通知授权" : "通知授权被拒绝")
        if granted {
            registerForRemoteNotifications()
            // 授权后立刻把此前积压的通知补发出去（这是"不丢通知"的关键一步）。
            let names = Dictionary(uniqueKeysWithValues: ServiceCatalog.all.map { ($0.id, $0.name) })
            let delivered = await engine.flushPending(serviceNames: names)
            snapshot = await engine.snapshot()
            if delivered > 0 {
                toast = "补发 \(delivered) 条历史通知"
            }
            syncNow(reason: "授权")
        }
    }

    func refreshAuthorization() {
        Task { authorization = await scheduler.authorizationStatus() }
    }

    func registerForRemoteNotifications() {
        #if os(iOS)
        UIApplication.shared.registerForRemoteNotifications()
        #elseif os(macOS)
        NSApplication.shared.registerForRemoteNotifications()
        #endif
    }

    func handlePushToken(_ token: String?) {
        guard let token, !token.isEmpty else { return }
        pushToken = token
        uploadPushToken()
    }

    func uploadPushToken() {
        guard let token = pushToken, let relay = relayURL() else { return }
        let secret = relaySecret
        Task {
            do {
                try await feeds.registerDevice(
                    relay: relay,
                    secret: secret,
                    token: token,
                    platform: Platform.platformName,
                    deviceName: Platform.deviceName
                )
                appendLog("设备已注册到推送中继")
                pushError = nil
            } catch {
                pushError = error.localizedDescription
                appendLog("推送中继注册失败：\(error.localizedDescription)")
            }
        }
    }

    private func handleNotificationOpen(serviceID: String, urlString: String?, target: NativeTarget?) {
        if let target, target.kind.hasPrefix("chuanyan-") {
            pendingRoute = Route(serviceID: "chuanyan", target: target)
            appendLog("打开传言原生消息：\(target.identifier)")
            return
        }
        if let topic = ChuanyanTopic.topic(fromServiceID: serviceID) {
            pendingRoute = Route(
                serviceID: "chuanyan",
                target: NativeTarget(kind: "chuanyan-topic", identifier: topic)
            )
            appendLog("打开传言原生主题：\(topic)")
            return
        }

        let routeID = ServiceDisplay.routeServiceID(for: serviceID)
        guard ServiceCatalog.service(id: routeID) != nil else { return }
        var url = urlString.flatMap { raw -> URL? in
            guard !raw.isEmpty else { return nil }
            return URL(string: raw)
        }
        if let chuanyanBase = resolvedChuanyanBase(), url == chuanyanBase, serviceID != "chuanyan" {
            url = nil
        }
        pendingRoute = Route(serviceID: routeID, url: url, target: target)
        appendLog("打开通知：\(routeID)")
    }

    private func handleIntegrationNotification(serviceID: String, target: NativeTarget?) {
        guard ServiceCatalog.service(id: serviceID) != nil else { return }
        pendingRoute = Route(serviceID: serviceID, target: target)
        appendLog(target.map { "打开原生提醒：\(serviceID) · \($0.kind)" } ?? "打开原生提醒：\(serviceID)")
    }

    // MARK: - 页面内通知

    func ingest(webNotification item: NotificationItem) {
        let name = ServiceCatalog.service(id: item.serviceID)?.name ?? item.serviceID
        Task {
            snapshot = await engine.ingest(item, serviceName: name)
        }
    }

    // MARK: - 收件箱操作

    func markRead(_ item: NotificationItem) {
        Task {
            snapshot = await engine.markRead(id: item.id)
            await pushReadStateToServer([item])
        }
    }

    func markAllRead(serviceID: String? = nil) {
        // 先记下要推送的条目：标记之后它们就都是已读状态了。
        let affected = snapshot.items.filter { item in
            (serviceID == nil || item.serviceID == serviceID) && !item.isRead
        }
        Task {
            snapshot = await engine.markAllRead(serviceID: serviceID)
            await pushReadStateToServer(affected)
        }
    }

    /// 把已读状态推回传言服务端，让网页版和其它设备也跟着变成已读。
    ///
    /// 走 `POST /api/v1/messages/batch` 批量标记，单次最多 200 个 id。
    /// 本地状态先落库，推送是尽力而为：推失败不影响本地，只是服务端暂时落后。
    private func pushReadStateToServer(_ items: [NotificationItem]) async {
        // 上次被服务端拒绝过就别再试了，除非令牌换了。
        guard chuanyanRejectedToken != chuanyanToken else { return }
        guard let base = resolvedChuanyanBase() else { return }

        var ids: [String] = []
        for item in items {
            guard item.chuanyanTopic?.isEmpty == false else { continue }
            guard let target = item.chuanyanTargetID else { continue }
            ids.append(target)
        }
        guard !ids.isEmpty else { return }

        let outcome = await feeds.markChuanyanRead(
            base: base,
            ids: ids,
            token: chuanyanToken
        )
        switch outcome {
        case .accepted:
            appendLog("已读状态已同步到传言（\(ids.count) 条）")
        case .notFound:
            appendLog("传言上找不到这批消息，无需标记")
        case .rejected(let status):
            // 服务端拒绝写入：缺令牌或没有该主题的权限，再试也没用。
            chuanyanRejectedToken = chuanyanToken
            appendLog("传言拒绝标记已读（HTTP \(status)）：需要访问令牌或该主题的订阅权限")
        case .failed:
            appendLog("传言标记已读失败")
        }
    }

    func delete(_ item: NotificationItem) {
        Task { snapshot = await engine.remove(id: item.id) }
    }

    func clearInbox() {
        Task {
            snapshot = await engine.clearInbox()
            toast = "收件箱已清空"
        }
    }

    func openNotification(_ item: NotificationItem) {
        markRead(item)
        if item.source == .chuanyan {
            pendingRoute = Route(serviceID: "chuanyan", target: item.chuanyanNativeTarget)
        } else {
            pendingRoute = Route(
                serviceID: ServiceDisplay.routeServiceID(for: item.serviceID),
                url: item.url
            )
        }
    }

    // MARK: - 设置

    func updateSettings(_ mutate: (inout AppSettings) -> Void) {
        var next = settings
        mutate(&next)
        settings = next
        SettingsStorage.save(next)
    }

    func persistSettings() {
        SettingsStorage.save(settings)
        Task { await engine.setCapacity(settings.inboxCapacity) }
        // 令牌、传言地址或主题配置可能变了：目标没变时是空操作，变了才重连。
        refreshRealtimeChannels()
        #if os(iOS)
        // 关掉任一相关开关就停掉后台长轮询链；开着时若正处后台充电，下次进后台会重新启动。
        if !settings.backgroundRefreshEnabled || !settings.chargingWaitEnabled {
            stopChargingWait(reason: "设置已关闭")
        }
        #endif
    }

    func resetService(_ serviceID: String) {
        updateSettings { $0.servicePreferences[serviceID] = nil }
    }

    /// 置顶：只影响首页分组内的顺序，不动通知与地址。
    func setPinned(_ pinned: Bool, for serviceID: String) {
        updateSettings { $0.update(serviceID) { $0.isPinned = pinned } }
    }

    /// 隐藏：只影响首页卡片是否出现，服务仍在「设置 → 服务与接入」里，通知同步照旧。
    func setHidden(_ hidden: Bool, for serviceID: String) {
        updateSettings { $0.update(serviceID) { $0.isHidden = hidden } }
    }

    // MARK: - 体检

    func probeAll() {
        guard !isProbing else { return }
        isProbing = true
        let feeds = self.feeds
        let pairs: [(String, URL)] = ServiceCatalog.all.compactMap { service in
            guard let url = url(for: service) else { return nil }
            return (service.id, url)
        }
        for service in ServiceCatalog.all where url(for: service) == nil {
            health[service.id] = .notConfigured
        }

        Task(name: "AppModel.probeAll") {
            await withTaskGroup { group in
                for (id, url) in pairs {
                    group.addTask {
                        (id, await feeds.probe(url))
                    }
                }
                for await (id, result) in group {
                    health[id] = result
                }
            }
            isProbing = false
            let failures = health.values.filter { !$0.isUsable }.count
            toast = failures == 0 ? "全部服务可达" : "有 \(failures) 个服务不可达"
        }
    }

    func probe(_ service: ServiceDefinition) {
        guard let url = url(for: service) else {
            health[service.id] = .notConfigured
            return
        }
        let feeds = self.feeds
        health[service.id] = .unknown
        Task {
            let result = await feeds.probe(url)
            health[service.id] = result
        }
    }

    func health(for service: ServiceDefinition) -> ServiceHealth {
        if url(for: service) == nil { return .notConfigured }
        return health[service.id] ?? .unknown
    }

    // MARK: - 网站数据

    func clearWebsiteData() {
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        WKWebsiteDataStore.default().removeData(ofTypes: types, modifiedSince: .distantPast) {
            Task { @MainActor in
                AppModel.shared.toast = "网站数据已清除，下次进入将重新缓存"
                AppModel.shared.appendLog("已清除 WKWebView 网站数据")
            }
        }
    }

    var websiteDataSizeDescription: String {
        "由系统管理"
    }

    // MARK: - 前台实时通道

    /// 开启前台实时通道：传言 SSE（收到即触发同步）+ 30 秒兜底轮询。
    ///
    /// 只在 iOS 前台、macOS 进程存活期间保持；iOS 进后台时由 `persistOnBackground` 停掉，
    /// 后台到达仍交给系统调度（BGTask / 后台宽限 / 快捷指令自动化）。
    func startRealtimeChannels(force: Bool = false) {
        #if os(iOS)
        // 只在前台开启 SSE 与兜底轮询：后台被 URLSession 事件唤醒时 bootstrap 也可能走到这里，
        // 那一刻场景还是后台——前台流交给 `scenePhase` 回到 .active 再启动，后台则走长轮询链。
        guard UIApplication.shared.applicationState == .active else { return }
        // 回到前台就停掉充电长轮询链，前台走 SSE + 兜底轮询。
        stopChargingWait(reason: "回到前台")
        #endif
        realtimeRunning = true
        refreshRealtimeChannels(force: force)
        startForegroundPoll()
    }

    /// 停止前台实时通道（进后台时调用）。
    func stopRealtimeChannels() {
        realtimeRunning = false
        foregroundPollTask?.cancel()
        foregroundPollTask = nil
        streamSyncScheduled = false
        chuanyanStream.stop()
        chuanyanStreamConnected = false
    }

    /// 目标集合没变时是空操作；变了（订阅变化、令牌/地址变更）才重开连接。
    private func refreshRealtimeChannels(force: Bool = false) {
        guard realtimeRunning else { return }
        chuanyanStream.start(
            targets: chuanyanStreamTargets(),
            force: force,
            onActivity: { [weak self] in self?.handleStreamActivity() },
            onStateChange: { [weak self] connected in self?.chuanyanStreamConnected = connected }
        )
    }

    /// 所有配置了传言主题的目标里，按「地址 + 主题」去重后的实时订阅目标。
    private func chuanyanStreamTargets() -> [ChuanyanStreamTarget] {
        var seen = Set<String>()
        var targets: [ChuanyanStreamTarget] = []
        for target in buildTargets() {
            guard let topic = target.chuanyanTopic,
                  let base = target.chuanyanBaseURL,
                  !target.chuanyanToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            let key = base.absoluteString + "|" + topic
            guard seen.insert(key).inserted else { continue }
            targets.append(ChuanyanStreamTarget(baseURL: base, topic: topic, token: target.chuanyanToken))
        }
        return targets
    }

    /// SSE 只是“触发器”：活动合并节流成一次现有 `syncNow`，正文、去重、游标照旧走同步链路。
    private func handleStreamActivity() {
        guard realtimeRunning else { return }
        let now = Date()
        if now.timeIntervalSince(lastStreamSyncAt) >= 2 {
            lastStreamSyncAt = now
            syncNow(reason: "传言实时")
            return
        }
        guard !streamSyncScheduled else { return }
        streamSyncScheduled = true
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self else { return }
            self.streamSyncScheduled = false
            guard self.realtimeRunning else { return }
            self.lastStreamSyncAt = Date()
            self.syncNow(reason: "传言实时")
        }
    }

    /// 前台兜底轮询（仅配了传言主题时运行）：SSE 断开时每 30 秒拉一次，是前台到达的
    /// 唯一途径；SSE 在线时降到每 2 分钟一次对账，兜住“流静默失效但没报错”的情况，
    /// 同时避免每 30 秒把所有通道都扫一遍。
    private func startForegroundPoll() {
        foregroundPollTask?.cancel()
        foregroundPollTask = Task { [weak self] in
            var connectedTicks = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                guard !Task.isCancelled, let self else { return }
                guard !self.chuanyanStreamTargets().isEmpty else { continue }
                if self.chuanyanStreamConnected {
                    connectedTicks += 1
                    if connectedTicks < 4 { continue }
                }
                connectedTicks = 0
                self.syncNow(reason: "周期")
            }
        }
    }

    // MARK: - 后台任务

    func scheduleBackgroundRefresh() {
        #if os(iOS)
        guard settings.backgroundRefreshEnabled else { return }
        BackgroundSync.scheduleSync(after: 15 * 60)
        #endif
    }

    func scheduleShowRefresh() {
        #if os(iOS)
        guard settings.showsEnabled else { return }
        BackgroundSync.scheduleShows(after: 30 * 60)
        #endif
    }

    func performBackgroundSync() async {
        let targets = buildTargets()
        guard !targets.isEmpty else { return }
        let result = await engine.sync(targets: targets, isOnline: network.isOnline, lookbackHours: settings.lookbackHours)
        snapshot = result.snapshot
        lastReport = result.report
        lastBackgroundSyncAt = Date()
        scheduleBackgroundRefresh()
        appendLog("后台同步：\(result.report.summaryText)")
    }

    func persistOnBackground() {
        SettingsStorage.save(settings)
        scheduleBackgroundRefresh()
        scheduleShowRefresh()
        #if os(iOS)
        // 进后台先停前台流与轮询，再用系统给的短暂宽限补拉最后几次；
        // 宽限之外若正在充电，则交给后台长轮询链（有新消息即唤醒）。
        stopRealtimeChannels()
        beginBackgroundGrace()
        startChargingWaitIfNeeded()
        #endif
    }

    #if os(iOS)
    /// 进入后台后的短宽限：系统通常还会留约 30 秒，立即补拉一次并在宽限内每 6 秒再补拉；
    /// 宽限结束（自己计时到）或系统回收（expirationHandler）都主动收尾，不赌系统给多久。
    private func beginBackgroundGrace() {
        guard settings.backgroundRefreshEnabled else { return }
        syncNow(reason: "进入后台")
        guard backgroundTaskID == .invalid else { return }
        backgroundTaskID = UIApplication.shared.beginBackgroundTask(withName: "im.yufei.zhongmiao.grace") { [weak self] in
            Task { @MainActor in self?.endBackgroundGrace() }
        }
        guard backgroundTaskID != .invalid else { return }
        backgroundGraceTask?.cancel()
        backgroundGraceTask = Task { [weak self] in
            for _ in 0..<4 {
                try? await Task.sleep(for: .seconds(6))
                guard !Task.isCancelled, let self else { return }
                self.syncNow(reason: "后台宽限")
            }
            guard !Task.isCancelled, let self else { return }
            self.endBackgroundGrace()
        }
    }

    private func endBackgroundGrace() {
        backgroundGraceTask?.cancel()
        backgroundGraceTask = nil
        guard backgroundTaskID != .invalid else { return }
        let taskID = backgroundTaskID
        backgroundTaskID = .invalid
        UIApplication.shared.endBackgroundTask(taskID)
    }

    // MARK: - 充电时后台长轮询（仅后台、仅充电）

    /// 是否插着电（充电中或已充满）。长轮询链每 25 秒一跳，只在插电时跑。
    static func isCharging() -> Bool {
        let device = UIDevice.current
        if !device.isBatteryMonitoringEnabled {
            device.isBatteryMonitoringEnabled = true
        }
        return device.batteryState == .charging || device.batteryState == .full
    }

    /// 启动充电长轮询链：需要「系统后台刷新与应用内开关都开着 + 在充电 + 有传言主题 +
    /// App 不在前台」。由 `persistOnBackground` 与「后台 URLSession 唤醒后重建」两处调用。
    func startChargingWaitIfNeeded() {
        guard UIApplication.shared.applicationState != .active else { return }
        guard settings.backgroundRefreshEnabled, settings.chargingWaitEnabled else { return }
        guard Self.isCharging() else { return }
        guard !chuanyanWaitTargets().isEmpty else { return }
        guard !chargingWaitActive else { return }
        chargingWaitActive = true
        chargingWaitHops = 0
        chargingWaitFailureCount = 0
        chargingWaitNote = nil
        chargingWait.setOnFinish { [weak self] plan, outcome in
            self?.handleChargingWaitResult(plan: plan, outcome: outcome)
        }
        UIDevice.current.isBatteryMonitoringEnabled = true
        chargingWaitBatteryObserver = NotificationCenter.default.addObserver(
            forName: UIDevice.batteryStateDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.chargingWaitActive else { return }
                if !Self.isCharging() {
                    self.stopChargingWait(reason: "已拔电")
                }
            }
        }
        appendLog("后台长轮询已启动（充电中）")
        pumpChargingWait()
    }

    /// 停止长轮询链（回前台、拔电、关闭开关、服务端不支持时调用）。幂等。
    func stopChargingWait(reason: String) {
        guard chargingWaitActive || chargingWaitBatteryObserver != nil else { return }
        let wasActive = chargingWaitActive
        chargingWaitActive = false
        chargingWaitSyncScheduled = false
        chargingWaitRetryTask?.cancel()
        chargingWaitRetryTask = nil
        if let observer = chargingWaitBatteryObserver {
            NotificationCenter.default.removeObserver(observer)
            chargingWaitBatteryObserver = nil
        }
        chargingWait.setOnFinish(nil)
        chargingWait.cancelAll()
        if wasActive {
            appendLog("后台长轮询已停止：\(reason)")
        }
    }

    /// 每个「地址 + 主题」去重后的长轮询目标，带上各自的 serviceID 供查游标。
    private func chuanyanWaitTargets() -> [(serviceID: String, target: ChuanyanStreamTarget)] {
        var seen = Set<String>()
        var result: [(serviceID: String, target: ChuanyanStreamTarget)] = []
        for target in buildTargets() {
            guard let topic = target.chuanyanTopic,
                  let base = target.chuanyanBaseURL,
                  !target.chuanyanToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            let key = base.absoluteString + "|" + topic
            guard seen.insert(key).inserted else { continue }
            result.append((target.serviceID, ChuanyanStreamTarget(baseURL: base, topic: topic, token: target.chuanyanToken)))
        }
        return result
    }

    /// 为每个主题提交一跳 wait；同一主题已在途时由链内部按 key 去重。
    /// 还没建立游标的主题传 0：服务端会立刻返回存量消息，同步一轮后游标即建立。
    private func pumpChargingWait() {
        guard chargingWaitActive else { return }
        Task { [weak self] in
            guard let self else { return }
            let targets = self.chuanyanWaitTargets()
            guard !targets.isEmpty else { return }
            for (serviceID, target) in targets {
                guard self.chargingWaitActive else { return }
                let since = (await self.engine.chuanyanCursorSeconds(serviceID: serviceID)) ?? 0
                guard self.chargingWaitActive else { return }
                self.chargingWait.submit(
                    ChuanyanWaitChain.Plan(
                        baseURL: target.baseURL,
                        topic: target.topic,
                        token: target.token,
                        serviceID: serviceID,
                        sinceTime: since
                    )
                )
            }
        }
    }

    private func handleChargingWaitResult(plan: ChuanyanWaitChain.Plan, outcome: ChuanyanWaitChain.Outcome) {
        guard chargingWaitActive else { return }
        switch outcome {
        case .cancelled:
            return
        case .ok:
            chargingWaitFailureCount = 0
            chargingWaitHops += 1
            lastChargingWaitAt = Date()
            scheduleChargingWaitSync()
        case .unsupported(let status):
            let note: String
            if status == 401 || status == 403 {
                note = "传言令牌被拒绝（HTTP \(status)）"
            } else {
                note = "服务端不支持 wait（HTTP \(status)）"
            }
            chargingWaitNote = note
            appendLog("后台长轮询已停用：\(note)")
            stopChargingWait(reason: "服务端不支持")
        case .failure(let message):
            chargingWaitFailureCount += 1
            chargingWaitNote = "最近一次失败：\(message)"
            appendLog("后台长轮询失败：\(message)")
            scheduleChargingWaitRetry()
        }
    }

    /// 唤醒后的同步合并成一轮：多个主题同时返回也只跑一次 `syncAndWait`，跑完再统一续跳。
    /// 同步期间挂一个后台任务断言，避免「URLSession 完成事件收尾后系统立刻挂起 App」把
    /// 正在拉取/投递的这一轮掐断。
    private func scheduleChargingWaitSync() {
        guard chargingWaitActive, !chargingWaitSyncScheduled else { return }
        chargingWaitSyncScheduled = true
        Task { [weak self] in
            guard let self else { return }
            let assertion = UIApplication.shared.beginBackgroundTask(
                withName: "im.yufei.zhongmiao.wait-sync",
                expirationHandler: nil
            )
            await self.syncAndWait(reason: "后台长轮询")
            if assertion != .invalid {
                UIApplication.shared.endBackgroundTask(assertion)
            }
            self.chargingWaitSyncScheduled = false
            guard self.chargingWaitActive else { return }
            self.pumpChargingWait()
        }
    }

    /// 失败退避：2、4、8、16、32 秒后重发这一跳；成功即清零。
    private func scheduleChargingWaitRetry() {
        guard chargingWaitActive else { return }
        chargingWaitRetryTask?.cancel()
        let exponent = min(chargingWaitFailureCount, 5)
        let delay = min(60, 1 << exponent)
        chargingWaitRetryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self, self.chargingWaitActive else { return }
            self.pumpChargingWait()
        }
    }

    /// 充电长轮询状态，设置与诊断页展示。
    var chargingWaitStatusText: String {
        if !settings.chargingWaitEnabled { return "应用内已关闭" }
        if chargingWaitActive {
            if let chargingWaitNote {
                return "运行中（第 \(chargingWaitHops) 跳）· \(chargingWaitNote)"
            }
            return "运行中（第 \(chargingWaitHops) 跳）"
        }
        return chargingWaitNote ?? "未运行（仅在后台且充电时启用）"
    }
    #endif

    /// 实时流状态，诊断与设置页展示。
    var chuanyanStreamStatusText: String {
        chuanyanStreamConnected ? "实时流已连接" : "未连接（每 30 秒轮询兜底）"
    }

    /// 后台刷新在“应用内开关 + 系统设置”两层的真实状态，避免以为开着其实被系统关掉。
    var backgroundRefreshStatusText: String {
        #if os(iOS)
        guard settings.backgroundRefreshEnabled else { return "应用内已关闭" }
        switch UIApplication.shared.backgroundRefreshStatus {
        case .available: return "系统允许"
        case .denied: return "系统已关闭（设置 → 通用 → 后台 App 刷新）"
        case .restricted: return "受系统限制"
        @unknown default: return "未知"
        }
        #else
        return "macOS 进程常驻，不依赖后台刷新"
        #endif
    }

    // MARK: - 日志

    func appendLog(_ message: String) {
        let stamp = Date().formatted(.dateTime.hour().minute().second())
        log.insert("[\(stamp)] \(message)", at: 0)
        if log.count > 60 { log.removeLast(log.count - 60) }
    }

    func clearLog() {
        log.removeAll()
    }

    /// 离开网页版时记一笔：服务、来源与停留时长。
    func recordWebVisit(service: ServiceDefinition, source: String, seconds: Double) {
        var list = webVisits
        let elapsed = max(0, seconds)
        if let index = list.firstIndex(where: { $0.serviceID == service.id }) {
            list[index].serviceName = service.name
            list[index].visits += 1
            list[index].totalSeconds += elapsed
            list[index].lastVisitedAt = .now
            list[index].lastSource = source
        } else {
            list.append(WebVisitSummary(
                serviceID: service.id,
                serviceName: service.name,
                visits: 1,
                totalSeconds: elapsed,
                lastVisitedAt: .now,
                lastSource: source
            ))
        }
        webVisits = list.sorted { $0.lastVisitedAt > $1.lastVisitedAt }
        WebVisitStore.save(webVisits)
    }

    func clearWebVisits() {
        webVisits = []
        WebVisitStore.save([])
    }

    private static func describe(_ error: any Error) -> String {
        if let failure = error as? FeedClients.HTTPFailure {
            return failure.description
        }
        if let urlError = error as? URLError {
            return HealthClassifier.classify(
                errorCode: urlError.errorCode,
                description: urlError.localizedDescription
            ).title
        }
        return error.localizedDescription
    }

    var notificationStatusText: String {
        switch authorization {
        case .authorized: "已授权"
        case .provisional: "临时授权"
        case .ephemeral: "临时授权"
        case .denied: "已拒绝"
        case .notDetermined: "未申请"
        @unknown default: "未知"
        }
    }
}

// MARK: - 网页跳转统计

/// 单个服务的网页版使用汇总。只在本机聚合，不上传。
struct WebVisitSummary: Codable, Hashable, Identifiable {
    var serviceID: String
    var serviceName: String
    var visits: Int
    var totalSeconds: Double
    var lastVisitedAt: Date
    /// 最后一次进入网页版的入口，例如「原生页兜底」「页面菜单」。
    var lastSource: String

    var id: String { serviceID }

    var durationText: String {
        if totalSeconds < 60 { return "不到 1 分钟" }
        let minutes = Int(totalSeconds / 60)
        if minutes < 60 { return "\(minutes) 分钟" }
        let hours = minutes / 60
        let rest = minutes % 60
        return rest == 0 ? "\(hours) 小时" : "\(hours) 小时 \(rest) 分钟"
    }
}

enum WebVisitStore {

    private static let key = "zm.webVisits.v1"

    static func load() -> [WebVisitSummary] {
        guard let data = UserDefaults.standard.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([WebVisitSummary].self, from: data)) ?? []
    }

    static func save(_ visits: [WebVisitSummary]) {
        guard let data = try? JSONEncoder().encode(visits) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }
}

// MARK: - 小组件快照

extension AppModel {

    /// 从最近一次原生快照生成小组件数据并刷新时间线。
    /// 不额外发网络请求：原生页刷新后的缓存已经是当前最可信的一份。
    func refreshWidgetSnapshot() {
        Task {
            let snapshot = await makeWidgetSnapshot()
            WidgetSnapshotStore.save(snapshot)
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    private func makeWidgetSnapshot() async -> WidgetSnapshot {
        var tasks: [WidgetSnapshot.TaskItem] = []
        if let cached = await integrations.cache.load(ShenshiSnapshot.self, serviceID: "shenshi") {
            let overdue = cached.payload.overdue
            let today = cached.payload.today
            let overdueIDs = Set(overdue.map(\.id))
            var seen = Set<Int64>()
            for task in overdue + today where !seen.contains(task.id) {
                seen.insert(task.id)
                tasks.append(WidgetSnapshot.TaskItem(
                    id: String(task.id),
                    title: task.title,
                    dueLabel: widgetDueLabel(task.dueDate),
                    isOverdue: overdueIDs.contains(task.id),
                    priority: task.priority ?? 0
                ))
            }
            tasks = Array(
                tasks.sorted { lhs, rhs in
                    if lhs.isOverdue != rhs.isOverdue { return lhs.isOverdue }
                    return lhs.priority > rhs.priority
                }
                .prefix(6)
            )
        }

        var plants: [WidgetSnapshot.PlantItem] = []
        if let cached = await integrations.cache.load(QingyeSnapshot.self, serviceID: "qingye") {
            plants = cached.payload.tasks
                .filter(\.active)
                .sorted { $0.nextDue < $1.nextDue }
                .prefix(6)
                .map { task in
                    WidgetSnapshot.PlantItem(
                        id: String(task.id),
                        plantName: task.plant?.name ?? "植物",
                        action: widgetCareAction(task.type),
                        dueLabel: widgetDueLabel(task.nextDue),
                        isOverdue: task.nextDue < Calendar.current.startOfDay(for: Date())
                    )
                }
        }

        var downloads: WidgetSnapshot.DownloadInfo?
        if let cached = await integrations.cache.load(QbhiveSnapshot.self, serviceID: "qbhive") {
            let stats = cached.payload.stats
            downloads = WidgetSnapshot.DownloadInfo(
                activeCount: stats?.activeCount ?? 0,
                totalCount: cached.payload.torrents.count,
                downloadSpeed: stats?.dlSpeed ?? 0,
                uploadSpeed: stats?.upSpeed ?? 0
            )
        }

        var streak = 0
        var writtenToday = false
        if let cached = await integrations.cache.load(DiarumSnapshot.self, serviceID: "diarum") {
            streak = cached.payload.stats?.streak ?? 0
            writtenToday = cached.payload.today?.exists == true
        }

        var cycles: [WidgetSnapshot.CycleItem] = []
        if let cached = await integrations.cache.load(YuexiSnapshot.self, serviceID: "yuexi") {
            cycles = cached.payload.status?.upcoming.prefix(2).map { item in
                WidgetSnapshot.CycleItem(
                    id: item.name ?? "yuexi",
                    name: item.name ?? "月汐",
                    daysLeft: item.daysLeft,
                    nextDate: QiansiLocalDate.parse(item.nextPeriod)
                )
            } ?? []
        }

        return WidgetSnapshot(
            tasks: tasks,
            plants: plants,
            downloads: downloads,
            diaryStreak: streak,
            diaryWrittenToday: writtenToday,
            cycles: cycles
        )
    }

    private func widgetDueLabel(_ raw: String?) -> String? {
        guard let raw, !raw.isEmpty else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        guard let date = formatter.date(from: String(raw.prefix(10))) else {
            return String(raw.prefix(10))
        }
        return widgetDueLabel(date)
    }

    private func widgetDueLabel(_ date: Date) -> String {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: Date())
        let target = calendar.startOfDay(for: date)
        let days = calendar.dateComponents([.day], from: start, to: target).day ?? 0
        switch days {
        case ..<0: return "逾期 \(-days) 天"
        case 0: return "今天"
        case 1: return "明天"
        case 2...7: return "\(days) 天后"
        default:
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "zh_CN")
            formatter.dateFormat = "M 月 d 日"
            return formatter.string(from: date)
        }
    }

    private func widgetCareAction(_ type: String) -> String {
        switch type {
        case "water": "浇水"
        case "fertilize": "施肥"
        case "mist": "喷雾"
        case "repot": "换盆"
        case "prune": "修剪"
        default: type
        }
    }
}
