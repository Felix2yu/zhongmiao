import Foundation
import Observation
import ZhongmiaoCore

/// 原生接入的状态中枢：凭据、验证状态、提醒偏好与排程。
/// 不保存各应用的业务快照——那些由各页面自己的 Model 持有。
@MainActor
@Observable
final class IntegrationCenter {

    enum CredentialState: Equatable, Sendable {
        case noAuth
        case unconfigured
        case unknown
        case checking
        case valid(Date)
        case expired(String)
        case invalid(String)

        var isUsable: Bool {
            switch self {
            case .noAuth, .valid: true
            default: false
            }
        }

        var needsAttention: Bool {
            switch self {
            case .unconfigured, .unknown, .expired, .invalid: true
            default: false
            }
        }

        var title: String {
            switch self {
            case .noAuth: "无需凭据"
            case .unconfigured: "未配置"
            case .unknown: "待验证"
            case .checking: "验证中"
            case .valid: "已连接"
            case .expired: "已失效"
            case .invalid: "连接失败"
            }
        }

        var message: String? {
            switch self {
            case .expired(let value), .invalid(let value): value
            default: nil
            }
        }
    }

    let secrets: SecretStore
    /// 本次会话内已验证通过的凭据。持久化失败也不影响它。
    private var runtimeCredentials: [String: IntegrationCredential] = [:]
    let cache = IntegrationCache.shared

    private(set) var states: [String: CredentialState] = [:]
    private(set) var preferences: IntegrationPreferences
    private(set) var lastErrors: [String: String] = [:]
    private(set) var reminderCounts: [String: Int] = [:]
    /// 已写进系统日历与提醒事项的条数（iOS）。
    private(set) var systemReminderCounts: [String: Int] = [:]
    /// 系统写入的结果说明；成功时为 nil。
    private(set) var systemReminderNotes: [String: String] = [:]
    /// 提醒时刻/开关变更后 +1，打开中的原生页据此重排。
    private(set) var reminderRevision = 0

    /// 离线草稿：网络不可用时先落本地，联网后按顺序补发。
    private(set) var offlineDrafts: [OfflineDraft] = OfflineDraftStore.load()
    /// 由 AppModel 注入，返回服务基址，避免中心直接依赖地址设置。
    var baseURLProvider: (@MainActor (String) -> URL?)?
    private var isFlushingDrafts = false

    private let scheduler = IntegrationReminderScheduler()
    /// 由 AppModel 注册：用持久化快照重建某服务的提醒计划，不依赖页面是否打开。
    private var reminderRebuilders: [String: @MainActor () async -> Void] = [:]
    private var reminderRebuildTasks: [String: Task<Void, Never>] = [:]
    private var pendingReminderRebuilds: Set<String> = []
    private var systemReminderQueues: [String: SystemReminderQueue] = [:]

    private struct SystemReminderQueue {
        var isRunning = false
        var pending: SystemReminderMutation?
    }

    private enum SystemReminderMutation {
        case sync([SystemAnchor])
        case clear
    }

    init(secrets: SecretStore = SecretStore()) {
        self.secrets = secrets
        self.preferences = IntegrationPreferencesStore.load()
        for definition in IntegrationCatalog.all {
            if definition.authKind == .none {
                states[definition.serviceID] = .noAuth
            } else if let credential = credential(for: definition.serviceID),
                      !credential.isEmpty || credential.username != nil {
                states[definition.serviceID] = .unknown
            } else {
                states[definition.serviceID] = .unconfigured
            }
        }
    }

    // MARK: - 状态

    func state(for serviceID: String) -> CredentialState {
        states[serviceID] ?? .unconfigured
    }

    func credential(for serviceID: String) -> IntegrationCredential? {
        // 运行时的凭据优先：登录型应用换来的会话 cookie / JWT 先落在这里。
        // 它不依赖持久化成功——钥匙串写不进去时（模拟器、权限受限），
        // 本次会话仍然要用这份凭据，否则会出现「明明登录成功了却读不到凭据」。
        if let runtime = runtimeCredentials[serviceID] { return runtime }
        if let credential = secrets.credential(for: serviceID) {
            return credential
        }
        // 迁移后的旧令牌（幕间、传言）仍是这两个应用的唯一凭据来源。
        guard let key = Self.legacyKey(for: serviceID) else { return nil }
        let token = secrets.value(for: key)
        return token.isEmpty ? nil : IntegrationCredential(token: token)
    }

    /// 记住一次验证通过的凭据，供本次会话使用。
    private func rememberRuntime(_ credential: IntegrationCredential, for serviceID: String) {
        runtimeCredentials[serviceID] = credential
    }

    private static func legacyKey(for serviceID: String) -> SecretStore.LegacyKey? {
        switch serviceID {
        case "mujian": .mujian
        case "chuanyan": .chuanyan
        default: nil
        }
    }

    func preference(for serviceID: String) -> IntegrationPreference {
        preferences.preference(for: serviceID)
    }

    func updatePreference(_ serviceID: String, _ transform: (inout IntegrationPreference) -> Void) {
        let previous = preference(for: serviceID)
        preferences.update(serviceID, transform)
        IntegrationPreferencesStore.save(preferences)
        let updated = preference(for: serviceID)

        // 关闭提醒必须立即撤销已排程的条目：用户可能在「设置」里直接关，
        // 此时没有原生页在场，不能等下次打开页面才生效。
        if previous.remindersEnabled && !updated.remindersEnabled {
            Task {
                await scheduler.cancel(serviceID: serviceID)
                reminderCounts[serviceID] = 0
            }
        }
        if previous.systemRemindersEnabled && !updated.systemRemindersEnabled {
            Task { await clearSystemReminders(serviceID: serviceID) }
        }

        // 开启或改时刻也要立即生效，而不是等用户再打开一次原生页。
        // 重建动作由 AppModel 注册：用持久化快照重新生成计划，不依赖页面生命周期。
        let reminderConfigurationChanged =
            previous.remindersEnabled != updated.remindersEnabled ||
            previous.reminderHour != updated.reminderHour ||
            previous.reminderMinute != updated.reminderMinute ||
            previous.reminderTitle != updated.reminderTitle ||
            previous.reminderBody != updated.reminderBody ||
            previous.eventLeadDays != updated.eventLeadDays ||
            previous.systemRemindersEnabled != updated.systemRemindersEnabled
        if reminderConfigurationChanged, updated.remindersEnabled || updated.systemRemindersEnabled {
            scheduleReminderRebuild(serviceID: serviceID)
        }
        reminderRevision += 1
    }

    /// 注册某个服务的提醒重建动作。中心不持有页面模型，只用快照重新排程。
    func registerReminderRebuilder(serviceID: String, _ action: @escaping @MainActor () async -> Void) {
        reminderRebuilders[serviceID] = action
    }

    func rebuildReminders(serviceID: String) async {
        scheduleReminderRebuild(serviceID: serviceID)
        await reminderRebuildTasks[serviceID]?.value
    }

    private func scheduleReminderRebuild(serviceID: String) {
        pendingReminderRebuilds.insert(serviceID)
        guard reminderRebuildTasks[serviceID] == nil else { return }

        let task = Task { [weak self] in
            guard let self else { return }
            while self.pendingReminderRebuilds.contains(serviceID) {
                self.pendingReminderRebuilds.remove(serviceID)
                await self.reminderRebuilders[serviceID]?()
            }
            self.reminderRebuildTasks.removeValue(forKey: serviceID)
        }
        reminderRebuildTasks[serviceID] = task
    }

    /// 一次成功的业务请求本身就是凭据可用的证据；用于可选令牌应用
    /// 在没有单独跑验证时也能把状态从“未配置/待验证”纠正过来。
    func markValid(serviceID: String) {
        guard IntegrationCatalog.definition(for: serviceID)?.authKind != IntegrationDefinition.AuthKind.none else {
            return
        }
        states[serviceID] = .valid(.now)
        lastErrors[serviceID] = nil
        updatePreference(serviceID) { $0.lastValidatedAt = .now }
    }

    func reportError(_ error: any Error, for serviceID: String) {
        let apiError = error as? IntegrationAPIError ?? .transport(error.localizedDescription)
        lastErrors[serviceID] = apiError.userMessage
        if apiError.needsReauthorization {
            states[serviceID] = .expired(apiError.userMessage)
            updatePreference(serviceID) { $0.lastAuthFailure = apiError.userMessage }
        }
    }

    func clearError(for serviceID: String) {
        lastErrors[serviceID] = nil
    }

    // MARK: - 保存并验证

    /// 先验证后落库：错误凭据不会覆盖已有的可用凭据。
    func saveAndValidate(
        serviceID: String,
        baseURL: URL,
        input: IntegrationCredentialInput
    ) async -> Bool {
        guard let definition = IntegrationCatalog.definition(for: serviceID) else {
            lastErrors[serviceID] = "未知的应用"
            return false
        }

        states[serviceID] = .checking
        let candidate = mergedCredential(serviceID: serviceID, input: input)

        if definition.authKind == .login || definition.authKind == .sessionCookie {
            guard let username = candidate.username, !username.isEmpty,
                  let password = candidate.password, !password.isEmpty else {
                states[serviceID] = .invalid("请填写账号和密码")
                lastErrors[serviceID] = "请填写账号和密码"
                return false
            }
        }

        do {
            let validated = try await IntegrationValidators.validate(
                definition: definition,
                baseURL: baseURL,
                credential: candidate
            )
            if definition.authKind == .none {
                try? secrets.removeCredential(for: serviceID)
            } else if let legacy = Self.legacyKey(for: serviceID) {
                try secrets.setValue(validated.bearer, for: legacy)
                try? secrets.removeCredential(for: serviceID)
            } else {
                rememberRuntime(validated, for: serviceID)
                try secrets.save(validated, for: serviceID)
            }
            states[serviceID] = definition.authKind == .none ? .noAuth : .valid(.now)
            lastErrors[serviceID] = nil
            updatePreference(serviceID) {
                $0.lastValidatedAt = .now
                $0.credentialExpiresAt = validated.expiresAt
                $0.lastAuthFailure = nil
            }
            return true
        } catch {
            handleValidationFailure(error, serviceID: serviceID, definition: definition)
            return false
        }
    }

    /// 状态已失效/未知，但钥匙串里还留着账号密码时，静默重登一次。
    /// 用途：页面先落地、登录后到导致首页 401（旧 JWT），不要把「还没登录」变成
    /// 「凭据已失效」让用户去重新授权。
    @discardableResult
    func reauthenticateIfPossible(serviceID: String, baseURL: URL) async -> Bool {
        guard let definition = IntegrationCatalog.definition(for: serviceID),
              definition.authKind == .login
                  || definition.authKind == .sessionCookie
                  || definition.authKind == .passcode else { return false }
        guard let credential = secrets.credential(for: serviceID),
              !(credential.password ?? "").isEmpty else { return false }
        if definition.authKind != .passcode,
           (credential.username ?? "").trimmingCharacters(in: .whitespaces).isEmpty {
            return false
        }
        await validateIfConfigured(serviceID: serviceID, baseURL: baseURL)
        return state(for: serviceID).isUsable
    }

    /// 冷启动/进入设置时静默验证，不弹任何输入。
    func validateIfConfigured(serviceID: String, baseURL: URL) async {
        guard let definition = IntegrationCatalog.definition(for: serviceID) else { return }
        let credential = secrets.credential(for: serviceID) ?? IntegrationCredential()

        if definition.authKind.needsCredential,
           credential.isEmpty,
           !definition.credentialOptional {
            states[serviceID] = .unconfigured
            return
        }

        let previous = states[serviceID]
        states[serviceID] = .checking
        do {
            let validated = try await IntegrationValidators.validate(
                definition: definition,
                baseURL: baseURL,
                credential: credential
            )
            if definition.authKind == .none {
                states[serviceID] = .noAuth
            } else {
                if !validated.isEmpty || validated.username != nil {
                    if let legacy = Self.legacyKey(for: serviceID) {
                        try? secrets.setValue(validated.bearer, for: legacy)
                        try? secrets.removeCredential(for: serviceID)
                    } else {
                        // 先记住再落盘：落盘失败也不该让本次会话失去凭据。
                        rememberRuntime(validated, for: serviceID)
                        do {
                            try secrets.save(validated, for: serviceID)
                        } catch {
                            // 内存里已经是新凭据（SecretStore 会兜底），但没持久化成功，
                            // 记一笔，别再像以前一样 try? 吞掉。
                            NSLog("[ZMIntegration] 保存 %@ 凭据到钥匙串失败：%@", serviceID, error.localizedDescription)
                        }
                    }
                }
                states[serviceID] = .valid(.now)
            }
            lastErrors[serviceID] = nil
            updatePreference(serviceID) {
                $0.lastValidatedAt = .now
                $0.credentialExpiresAt = validated.expiresAt
                $0.lastAuthFailure = nil
            }
        } catch {
            let apiError = error as? IntegrationAPIError ?? .transport(error.localizedDescription)
            if case .unauthorized = apiError,
               definition.credentialOptional,
               credential.isEmpty {
                states[serviceID] = .unconfigured
                lastErrors[serviceID] = definition.authKind == .passcode ? "需要访问口令" : "需要访问令牌"
                return
            }
            if apiError.needsReauthorization {
                states[serviceID] = .expired(apiError.userMessage)
                updatePreference(serviceID) { $0.lastAuthFailure = apiError.userMessage }
            } else if let previous, case .valid = previous {
                // 网络抖动不该把“已连接”打回未配置；只记错误。
                states[serviceID] = previous
            } else {
                states[serviceID] = .invalid(apiError.userMessage)
            }
            lastErrors[serviceID] = apiError.userMessage
        }
    }

    private func mergedCredential(
        serviceID: String,
        input: IntegrationCredentialInput
    ) -> IntegrationCredential {
        var candidate = credential(for: serviceID) ?? IntegrationCredential()
        if let token = input.token {
            let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
            candidate.token = trimmed.isEmpty ? nil : trimmed
        }
        if let username = input.username {
            let trimmed = username.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { candidate.username = trimmed }
        }
        if let password = input.password, !password.isEmpty {
            candidate.password = password
        }
        candidate.updatedAt = .now
        return candidate
    }

    private func handleValidationFailure(
        _ error: any Error,
        serviceID: String,
        definition: IntegrationDefinition
    ) {
        let apiError = error as? IntegrationAPIError ?? .transport(error.localizedDescription)
        if apiError.needsReauthorization {
            states[serviceID] = .expired(apiError.userMessage)
            updatePreference(serviceID) { $0.lastAuthFailure = apiError.userMessage }
        } else if case .unauthorized = apiError,
                  definition.credentialOptional {
            states[serviceID] = .unconfigured
        } else {
            states[serviceID] = .invalid(apiError.userMessage)
        }
        lastErrors[serviceID] = apiError.userMessage
    }

    // MARK: - 清除

    func clearCredential(for serviceID: String) {
        do {
            if let legacy = Self.legacyKey(for: serviceID) {
                try secrets.setValue("", for: legacy)
            }
            try secrets.removeCredential(for: serviceID)
            states[serviceID] = IntegrationCatalog.definition(for: serviceID)?.authKind == IntegrationDefinition.AuthKind.none
                ? .noAuth : .unconfigured
            lastErrors[serviceID] = nil
            reminderCounts[serviceID] = 0
            updatePreference(serviceID) {
                $0.lastValidatedAt = nil
                $0.credentialExpiresAt = nil
                $0.lastAuthFailure = nil
            }
            Task { await scheduler.cancel(serviceID: serviceID) }
            Task { await clearSystemReminders(serviceID: serviceID) }
        } catch {
            lastErrors[serviceID] = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    // MARK: - 提醒

    @MainActor
    func registerReminderCategory() {
        scheduler.registerCategory()
    }

    func syncReminders(
        serviceID: String,
        plans: [PlannedReminder],
        systemPlans: [PlannedReminder]? = nil
    ) async {
        let preference = preference(for: serviceID)
        await scheduler.sync(
            serviceID: serviceID,
            reminders: plans,
            enabled: preference.remindersEnabled
        )
        let counts = await scheduler.pendingCounts()
        reminderCounts[serviceID] = counts[serviceID] ?? 0
        await syncSystemReminders(
            serviceID: serviceID,
            plans: systemPlans ?? plans,
            enabled: preference.systemRemindersEnabled
        )
    }

    /// 把同一批计划写进系统日历与提醒事项。
    ///
    /// 与本地通知共用一份计划，目的却不同：本地通知负责近期、受 64 条预算约束；
    /// 系统条目由系统持有——App 被杀、描述文件过期都照旧到点，且不占通知预算，
    /// 适合生日、纪念日这类远期项。macOS 暂不写入。
    func syncSystemReminders(serviceID: String, plans: [PlannedReminder], enabled: Bool) async {
        #if os(iOS)
        let anchors = plans.compactMap { SystemAnchor(reminder: $0) }
        let planned = SystemAnchorBudget.apply(to: anchors)
        enqueueSystemReminderMutation(
            serviceID: serviceID,
            mutation: enabled ? .sync(planned) : .clear
        )
        #endif
    }

    /// 关闭开关或清凭据时的独立清理入口。
    ///
    /// 不主动申请权限：只有系统已经授予完全访问、且存在「众妙」专用列表时才删除，
    /// 这样默认关闭的用户永远不会看到授权弹窗。macOS 不写入，因此无需清理。
    func clearSystemReminders(serviceID: String) async {
        #if os(iOS)
        enqueueSystemReminderMutation(serviceID: serviceID, mutation: .clear)
        #endif
    }

    private func enqueueSystemReminderMutation(serviceID: String, mutation: SystemReminderMutation) {
        var queue = systemReminderQueues[serviceID] ?? SystemReminderQueue()
        queue.pending = mutation
        systemReminderQueues[serviceID] = queue
        guard !queue.isRunning else { return }

        queue.isRunning = true
        systemReminderQueues[serviceID] = queue
        Task { [weak self] in
            await self?.drainSystemReminderMutations(serviceID: serviceID)
        }
    }

    private func drainSystemReminderMutations(serviceID: String) async {
        #if os(iOS)
        while var queue = systemReminderQueues[serviceID],
              let mutation = queue.pending {
            queue.pending = nil
            systemReminderQueues[serviceID] = queue

            let outcome: SystemCalendarWriter.Outcome
            switch mutation {
            case .sync(let anchors):
                outcome = await SystemCalendarWriter.sync(serviceID: serviceID, anchors: anchors)
                systemReminderCounts[serviceID] = anchors.count
            case .clear:
                outcome = await SystemCalendarWriter.clear(serviceID: serviceID)
                systemReminderCounts[serviceID] = 0
            }
            systemReminderNotes[serviceID] = (outcome.removed > 0 || outcome.failed > 0 || outcome.message != nil)
                ? outcome.summary
                : nil
        }
        systemReminderQueues[serviceID]?.isRunning = false
        #endif
    }

    func refreshReminderCounts() async {
        reminderCounts = await scheduler.pendingCounts()
    }

    func cancelReminders(serviceID: String) async {
        await scheduler.cancel(serviceID: serviceID)
        reminderCounts[serviceID] = 0
    }

    func pendingReminderIdentifiers() async -> [String] {
        await scheduler.pendingIdentifiers()
    }

    // MARK: - 离线草稿

    func drafts(for serviceID: String) -> [OfflineDraft] {
        offlineDrafts.filter { $0.serviceID == serviceID }
    }

    func enqueueDraft(_ draft: OfflineDraft) {
        offlineDrafts.append(draft)
        OfflineDraftStore.save(offlineDrafts)
    }

    /// 幕间离线修改按记录合并。
    ///
    /// 同一场演出可能先改观看状态、再改评分；补发时只做一次读—改—写，
    /// 也不会因为多条草稿的顺序把先改的字段盖回去。
    func enqueueMujianUpdate(
        recordID: String,
        recordTitle: String,
        watched: Bool? = nil,
        rating: Int? = nil
    ) {
        let title: String
        if let rating {
            title = rating > 0 ? "评分 \(rating) 星：\(recordTitle)" : "清除评分：\(recordTitle)"
        } else if let watched {
            title = "标记\(watched ? "已观看" : "未观看")：\(recordTitle)"
        } else {
            title = recordTitle
        }

        if let index = offlineDrafts.firstIndex(where: {
            $0.serviceID == "mujian"
                && $0.kind == .mujianRecordUpdate
                && $0.payload["id"] == recordID
        }) {
            var draft = offlineDrafts[index]
            if let watched { draft.payload["watched"] = watched ? "1" : "0" }
            if let rating { draft.payload["rating"] = String(rating) }
            draft.title = title
            offlineDrafts[index] = draft
        } else {
            var payload = ["id": recordID]
            if let watched { payload["watched"] = watched ? "1" : "0" }
            if let rating { payload["rating"] = String(rating) }
            offlineDrafts.append(OfflineDraft(
                serviceID: "mujian",
                kind: .mujianRecordUpdate,
                title: title,
                payload: payload
            ))
        }
        OfflineDraftStore.save(offlineDrafts)
    }

    func removeDraft(_ id: UUID) {
        offlineDrafts.removeAll { $0.id == id }
        OfflineDraftStore.save(offlineDrafts)
    }

    /// 按创建顺序补发。网络仍不可用时保留草稿并停止本轮；
    /// 服务端明确拒绝（非传输错误）时移除并记录错误，避免无限重试。
    func flushOfflineDrafts() async {
        guard !offlineDrafts.isEmpty, !isFlushingDrafts else { return }
        isFlushingDrafts = true
        defer { isFlushingDrafts = false }

        for draft in offlineDrafts.sorted(by: { $0.createdAt < $1.createdAt }) {
            do {
                try await send(draft)
                removeDraft(draft.id)
            } catch {
                if let apiError = error as? IntegrationAPIError, apiError.isConnectivityFailure {
                    break
                }
                lastErrors[draft.serviceID] = (error as? IntegrationAPIError)?.userMessage
                    ?? error.localizedDescription
                removeDraft(draft.id)
            }
        }
    }

    private func send(_ draft: OfflineDraft) async throws {
        guard let baseURL = baseURLProvider?(draft.serviceID) else {
            throw IntegrationAPIError.notConfigured
        }
        switch draft.kind {
        case .huozhiTransaction:
            guard let jwt = credential(for: "huozhi")?.jwt, !jwt.isEmpty else {
                throw IntegrationAPIError.unauthorized
            }
            let kind = HuozhiEntryKind(rawValue: draft.payload["kind"] ?? "expense") ?? .expense
            let value = HuozhiDraft(
                kind: kind,
                amount: Decimal(string: draft.payload["amount"] ?? "0", locale: Locale(identifier: "en_US_POSIX")) ?? 0,
                bookID: Int(draft.payload["book_id"] ?? "") ?? 0,
                accountID: Int(draft.payload["account_id"] ?? "") ?? 0,
                toAccountID: Int(draft.payload["to_account_id"] ?? ""),
                categoryID: Int(draft.payload["category_id"] ?? "") ?? 0,
                date: draft.payload["date"] ?? "",
                note: draft.payload["note"] ?? ""
            )
            _ = try await HuozhiClient(baseURL: baseURL, jwt: jwt)
                .create(value, currency: draft.payload["currency"])

        case .diarumDiary:
            guard let jwt = credential(for: "diarum")?.jwt, !jwt.isEmpty else {
                throw IntegrationAPIError.unauthorized
            }
            let scenarios = draft.payload["scenarios"].map { value in
                value.split(separator: "\u{1F}").map(String.init)
            }
            let tags = draft.payload["tags"].map { value in
                value.split(separator: "\u{1F}").map(String.init)
            }
            _ = try await DiarumClient(baseURL: baseURL, jwt: jwt).save(
                date: draft.payload["date"] ?? "",
                content: draft.payload["content"] ?? "",
                mood: Int(draft.payload["mood"] ?? ""),
                scenarios: scenarios,
                tags: tags
            )

        case .shenshiTask:
            let token = credential(for: "shenshi")?.bearer ?? ""
            _ = try await ShenshiClient(baseURL: baseURL, token: token).createTask(
                title: draft.payload["title"] ?? "",
                notes: draft.payload["notes"] ?? "",
                dueDate: draft.payload["due_date"],
                priority: Int(draft.payload["priority"] ?? "") ?? 0,
                clientID: draft.payload["client_id"] ?? draft.id.uuidString
            )

        case .shenshiTaskDone:
            // 完成是状态翻转，重复补发结果一致，天然幂等。
            guard let id = Int64(draft.payload["id"] ?? "") else {
                throw IntegrationAPIError.notConfigured
            }
            let token = credential(for: "shenshi")?.bearer ?? ""
            _ = try await ShenshiClient(baseURL: baseURL, token: token).setDone(
                taskID: id,
                completed: draft.payload["completed"] != "0"
            )

        case .shenshiHabitCheck:
            // 打卡补发带显式 count=1（设值语义）；「加一次」是 SQL 自增，重试会多打。
            guard let id = Int64(draft.payload["id"] ?? "") else {
                throw IntegrationAPIError.notConfigured
            }
            let token = credential(for: "shenshi")?.bearer ?? ""
            try await ShenshiClient(baseURL: baseURL, token: token).checkHabit(id: id, count: 1)

        case .mujianRecordUpdate:
            guard let recordID = draft.payload["id"], !recordID.isEmpty else {
                throw IntegrationAPIError.notConfigured
            }
            let watched = draft.payload["watched"].map { $0 == "1" || $0 == "true" }
            let rating = draft.payload["rating"].flatMap(Int.init)
            // 两个字段都没有时不要发空 PUT——那只会白跑一次读—改—写。
            guard watched != nil || rating != nil else { return }
            let token = credential(for: "mujian")?.bearer ?? ""
            _ = try await MujianClient(baseURL: baseURL, token: token).update(
                id: recordID,
                watched: watched,
                rating: rating,
                label: "幕间离线同步"
            )

        case .qingyeCareLog:
            guard let plantID = Int(draft.payload["plant_id"] ?? "") else {
                throw IntegrationAPIError.notConfigured
            }
            let at = draft.payload["at"].flatMap(Double.init).map { Date(timeIntervalSince1970: $0) } ?? .now
            _ = try await QingyeClient(baseURL: baseURL).addCareLog(
                plantID: plantID,
                type: draft.payload["type"] ?? "",
                title: draft.payload["title"] ?? "",
                note: draft.payload["note"] ?? "",
                at: at
            )

        case .chaxinAddRepo:
            let fullName = draft.payload["full_name"] ?? ""
            guard !fullName.isEmpty else { throw IntegrationAPIError.notConfigured }
            _ = try await ChaxinClient(baseURL: baseURL).addRepo(fullName: fullName)

        case .qbhiveAddTorrent:
            let urls = draft.payload["urls"] ?? ""
            guard !urls.isEmpty else { throw IntegrationAPIError.notConfigured }
            try await QbhiveClient(baseURL: baseURL, token: credential(for: "qbhive")?.bearer ?? "").addTorrent(
                urls: urls,
                savePath: draft.payload["save_path"] ?? "",
                category: draft.payload["category"] ?? "",
                tags: draft.payload["tags"] ?? "",
                stopped: draft.payload["stopped"] == "1"
            )

        case .yuexiRecord:
            guard let personID = Int64(draft.payload["person_id"] ?? "") else {
                throw IntegrationAPIError.notConfigured
            }
            guard let cookie = credential(for: "yuexi")?.cookieHeader, !cookie.isEmpty else {
                throw IntegrationAPIError.unauthorized
            }
            let rawEnd = draft.payload["end_date"]
            _ = try await YuexiClient(baseURL: baseURL, cookie: cookie).createRecord(
                personID: personID,
                startDate: draft.payload["start_date"] ?? "",
                endDate: (rawEnd?.isEmpty ?? true) ? nil : rawEnd,
                note: draft.payload["note"] ?? ""
            )

        case .biliHistoryDelete:
            let bvid = draft.payload["bvid"] ?? ""
            guard !bvid.isEmpty else { throw IntegrationAPIError.notConfigured }
            try await BiliHistoryClient(baseURL: baseURL).deleteHistory(bvids: [bvid])

        case .chuanyanMarkRead:
            let ids = Self.splitField(draft.payload["ids"])
            guard !ids.isEmpty else { throw IntegrationAPIError.notConfigured }
            try await ChuanyanClient(baseURL: baseURL, token: credential(for: "chuanyan")?.bearer)
                .markRead(ids: ids)

        case .chuanyanDelete:
            let topic = draft.payload["topic"] ?? ""
            let id = draft.payload["id"] ?? ""
            guard !topic.isEmpty, !id.isEmpty else { throw IntegrationAPIError.notConfigured }
            try await ChuanyanClient(baseURL: baseURL, token: credential(for: "chuanyan")?.bearer)
                .delete(topic: topic, id: id)

        case .chuanyanPublish:
            let topic = draft.payload["topic"] ?? ""
            guard !topic.isEmpty else { throw IntegrationAPIError.notConfigured }
            let publishDraft = ChuanyanPublishDraft(
                topic: topic,
                title: draft.payload["title"] ?? "",
                message: draft.payload["message"] ?? "",
                priority: Int(draft.payload["priority"] ?? "") ?? 3,
                kind: draft.payload["kind"] ?? "event",
                tags: Self.splitField(draft.payload["tags"]),
                click: Self.nonEmpty(draft.payload["click"]),
                idempotencyKey: Self.nonEmpty(draft.payload["idempotency_key"])
            )
            try await ChuanyanClient(baseURL: baseURL, token: credential(for: "chuanyan")?.bearer)
                .publish(publishDraft)

        case .qiansiReminderCreate:
            let title = draft.payload["title"] ?? ""
            guard !title.isEmpty else { throw IntegrationAPIError.notConfigured }
            _ = try await QiansiClient(baseURL: baseURL, token: credential(for: "qiansi")?.bearer)
                .createReminder(
                    title: title,
                    dueAt: draft.payload["due_at"] ?? "",
                    personID: Self.nonEmpty(draft.payload["person_id"])
                )

        case .qiansiReminderDelete:
            let id = draft.payload["id"] ?? ""
            guard !id.isEmpty else { throw IntegrationAPIError.notConfigured }
            try await QiansiClient(baseURL: baseURL, token: credential(for: "qiansi")?.bearer)
                .deleteReminder(id: id)

        case .qiansiReminderDone:
            let id = draft.payload["id"] ?? ""
            guard !id.isEmpty else { throw IntegrationAPIError.notConfigured }
            try await QiansiClient(baseURL: baseURL, token: credential(for: "qiansi")?.bearer)
                .completeReminder(id: id)

        case .qiansiEventCreate:
            let title = draft.payload["title"] ?? ""
            guard !title.isEmpty else { throw IntegrationAPIError.notConfigured }
            _ = try await QiansiClient(baseURL: baseURL, token: credential(for: "qiansi")?.bearer)
                .createEvent(
                    title: title,
                    date: draft.payload["date"] ?? "",
                    participantIDs: Self.splitField(draft.payload["participant_ids"]),
                    location: draft.payload["location"] ?? ""
                )

        case .qiansiEventUpdate:
            let id = draft.payload["id"] ?? ""
            let title = draft.payload["title"] ?? ""
            guard !id.isEmpty, !title.isEmpty else { throw IntegrationAPIError.notConfigured }
            _ = try await QiansiClient(baseURL: baseURL, token: credential(for: "qiansi")?.bearer)
                .updateEvent(
                    id: id,
                    title: title,
                    date: draft.payload["date"] ?? "",
                    participantIDs: Self.splitField(draft.payload["participant_ids"]),
                    location: draft.payload["location"] ?? "",
                    summary: draft.payload["summary"] ?? ""
                )

        case .qiansiEventArchive:
            let id = draft.payload["id"] ?? ""
            guard !id.isEmpty else { throw IntegrationAPIError.notConfigured }
            try await QiansiClient(baseURL: baseURL, token: credential(for: "qiansi")?.bearer)
                .archiveEvent(id: id)

        case .qiansiAnniversaryCreate:
            let title = draft.payload["title"] ?? ""
            guard !title.isEmpty else { throw IntegrationAPIError.notConfigured }
            _ = try await QiansiClient(baseURL: baseURL, token: credential(for: "qiansi")?.bearer)
                .createAnniversary(
                    title: title,
                    date: draft.payload["date"] ?? "",
                    personID: Self.nonEmpty(draft.payload["person_id"]),
                    isLunar: draft.payload["is_lunar"] == "1",
                    repeatYearly: draft.payload["repeat_yearly"] == "1",
                    remindDays: Self.intList(draft.payload["remind_days"])
                )

        case .qiansiAnniversaryUpdate:
            let id = draft.payload["id"] ?? ""
            let title = draft.payload["title"] ?? ""
            guard !id.isEmpty, !title.isEmpty else { throw IntegrationAPIError.notConfigured }
            _ = try await QiansiClient(baseURL: baseURL, token: credential(for: "qiansi")?.bearer)
                .updateAnniversary(
                    id: id,
                    title: title,
                    date: draft.payload["date"] ?? "",
                    personID: Self.nonEmpty(draft.payload["person_id"]),
                    isLunar: draft.payload["is_lunar"] == "1",
                    repeatYearly: draft.payload["repeat_yearly"] == "1",
                    remindDays: Self.intList(draft.payload["remind_days"])
                )

        case .qiansiAnniversaryArchive:
            let id = draft.payload["id"] ?? ""
            guard !id.isEmpty else { throw IntegrationAPIError.notConfigured }
            try await QiansiClient(baseURL: baseURL, token: credential(for: "qiansi")?.bearer)
                .archiveAnniversary(id: id)

        case .qingyeTaskDone:
            guard let id = Int(draft.payload["task_id"] ?? "") else {
                throw IntegrationAPIError.notConfigured
            }
            _ = try await QingyeClient(baseURL: baseURL).completeTask(
                id: id,
                note: draft.payload["note"] ?? ""
            )

        case .qingyeTaskPostpone:
            guard let id = Int(draft.payload["task_id"] ?? ""),
                  let days = Int(draft.payload["days"] ?? "") else {
                throw IntegrationAPIError.notConfigured
            }
            _ = try await QingyeClient(baseURL: baseURL).postponeTask(
                id: id,
                days: days,
                note: draft.payload["note"] ?? ""
            )

        case .shenshiTaskUpdate:
            guard let id = Int64(draft.payload["id"] ?? "") else {
                throw IntegrationAPIError.notConfigured
            }
            let token = credential(for: "shenshi")?.bearer ?? ""
            _ = try await ShenshiClient(baseURL: baseURL, token: token).updateTask(
                id: id,
                title: draft.payload["title"] ?? "",
                notes: draft.payload["notes"] ?? "",
                dueDate: Self.nonEmpty(draft.payload["due_date"]),
                priority: Int(draft.payload["priority"] ?? "") ?? 0
            )

        case .shenshiTaskDelete:
            guard let id = Int64(draft.payload["id"] ?? "") else {
                throw IntegrationAPIError.notConfigured
            }
            let token = credential(for: "shenshi")?.bearer ?? ""
            try await ShenshiClient(baseURL: baseURL, token: token).deleteTask(id: id)

        case .shenshiTaskBatch:
            let ids = Self.int64List(draft.payload["ids"])
            let action = draft.payload["action"] ?? ""
            guard !ids.isEmpty, !action.isEmpty else { throw IntegrationAPIError.notConfigured }
            let token = credential(for: "shenshi")?.bearer ?? ""
            _ = try await ShenshiClient(baseURL: baseURL, token: token).batchTasks(ids: ids, action: action)

        case .biliHistoryRemark:
            let bvid = draft.payload["bvid"] ?? ""
            guard !bvid.isEmpty, let viewAt = Int64(draft.payload["view_at"] ?? "") else {
                throw IntegrationAPIError.notConfigured
            }
            try await BiliHistoryClient(baseURL: baseURL).updateRemark(
                bvid: bvid,
                viewAt: viewAt,
                remark: draft.payload["remark"] ?? ""
            )

        case .qbhiveAction:
            let hash = draft.payload["hash"] ?? ""
            let action = draft.payload["action"] ?? ""
            guard !hash.isEmpty, !action.isEmpty else { throw IntegrationAPIError.notConfigured }
            try await QbhiveClient(baseURL: baseURL, token: credential(for: "qbhive")?.bearer ?? "")
                .perform(action, hash: hash)

        case .qbhiveUploadLimit:
            let hash = draft.payload["hash"] ?? ""
            guard !hash.isEmpty, let kb = Int(draft.payload["kb"] ?? "") else {
                throw IntegrationAPIError.notConfigured
            }
            try await QbhiveClient(baseURL: baseURL, token: credential(for: "qbhive")?.bearer ?? "")
                .setUploadLimit(hash: hash, kb: kb)

        case .qbhiveDeleteTorrent:
            let hash = draft.payload["hash"] ?? ""
            guard !hash.isEmpty else { throw IntegrationAPIError.notConfigured }
            try await QbhiveClient(baseURL: baseURL, token: credential(for: "qbhive")?.bearer ?? "")
                .deleteTorrent(hash: hash, deleteFiles: draft.payload["delete_files"] == "1")

        case .qbhiveLimiter:
            guard let text = draft.payload["config"],
                  let data = text.data(using: .utf8),
                  let config = try? JSONDecoder().decode(QbhiveLimiterConfig.self, from: data) else {
                throw IntegrationAPIError.notConfigured
            }
            try await QbhiveClient(baseURL: baseURL, token: credential(for: "qbhive")?.bearer ?? "")
                .saveLimiterConfig(config)

        case .chaxinSetMonitored:
            guard let id = Int64(draft.payload["id"] ?? "") else { throw IntegrationAPIError.notConfigured }
            try await ChaxinClient(baseURL: baseURL).setMonitored(
                id: id,
                monitored: draft.payload["monitored"] == "1"
            )

        case .chaxinDeleteRepo:
            guard let id = Int64(draft.payload["id"] ?? "") else { throw IntegrationAPIError.notConfigured }
            try await ChaxinClient(baseURL: baseURL).deleteRepo(id: id)

        case .chaxinRetryNotification:
            guard let id = Int64(draft.payload["id"] ?? "") else { throw IntegrationAPIError.notConfigured }
            try await ChaxinClient(baseURL: baseURL).retryNotification(id: id)

        case .yuexiRecordUpdate:
            guard let id = Int64(draft.payload["id"] ?? "") else { throw IntegrationAPIError.notConfigured }
            guard let cookie = credential(for: "yuexi")?.cookieHeader, !cookie.isEmpty else {
                throw IntegrationAPIError.unauthorized
            }
            try await YuexiClient(baseURL: baseURL, cookie: cookie).updateRecord(
                id: id,
                startDate: draft.payload["start_date"] ?? "",
                endDate: Self.nonEmpty(draft.payload["end_date"]),
                note: draft.payload["note"] ?? ""
            )

        case .yuexiRecordDelete:
            guard let id = Int64(draft.payload["id"] ?? "") else { throw IntegrationAPIError.notConfigured }
            guard let cookie = credential(for: "yuexi")?.cookieHeader, !cookie.isEmpty else {
                throw IntegrationAPIError.unauthorized
            }
            try await YuexiClient(baseURL: baseURL, cookie: cookie).deleteRecord(id: id)

        case .yuexiDailyLogSave:
            guard let personID = Int64(draft.payload["person_id"] ?? "") else {
                throw IntegrationAPIError.notConfigured
            }
            guard let cookie = credential(for: "yuexi")?.cookieHeader, !cookie.isEmpty else {
                throw IntegrationAPIError.unauthorized
            }
            try await YuexiClient(baseURL: baseURL, cookie: cookie).saveDailyLog(
                personID: personID,
                date: draft.payload["date"] ?? "",
                flowLevel: Int(draft.payload["flow_level"] ?? ""),
                symptoms: draft.payload["symptoms"] ?? "",
                note: draft.payload["note"] ?? "",
                weight: Double(draft.payload["weight"] ?? ""),
                temperature: Double(draft.payload["temperature"] ?? "")
            )

        case .yuexiDailyLogDelete:
            guard let personID = Int64(draft.payload["person_id"] ?? "") else {
                throw IntegrationAPIError.notConfigured
            }
            guard let cookie = credential(for: "yuexi")?.cookieHeader, !cookie.isEmpty else {
                throw IntegrationAPIError.unauthorized
            }
            try await YuexiClient(baseURL: baseURL, cookie: cookie).deleteDailyLog(
                personID: personID,
                date: draft.payload["date"] ?? ""
            )

        case .feixiPause, .feixiResume:
            let uuid = draft.payload["uuid"] ?? ""
            guard !uuid.isEmpty else { throw IntegrationAPIError.notConfigured }
            let client = FeixiClient(baseURL: baseURL, token: credential(for: "feixi")?.bearer)
            if draft.kind == .feixiPause {
                _ = try await client.pause(uuid: uuid)
            } else {
                _ = try await client.resume(uuid: uuid)
            }

        case .siwuRunSource:
            guard let id = Int64(draft.payload["id"] ?? "") else { throw IntegrationAPIError.notConfigured }
            _ = try await SiwuClient(baseURL: baseURL, cookie: credential(for: "siwu")?.cookieHeader)
                .runSource(id: id)

        case .siwuDeleteEntry:
            guard let id = Int64(draft.payload["id"] ?? "") else { throw IntegrationAPIError.notConfigured }
            try await SiwuClient(baseURL: baseURL, cookie: credential(for: "siwu")?.cookieHeader)
                .deleteEntry(id: id)
        }
    }

    private static func splitField(_ value: String?) -> [String] {
        guard let value, !value.isEmpty else { return [] }
        return value.split(separator: "\u{1F}").map(String.init)
    }

    private static func intList(_ value: String?) -> [Int] {
        guard let value, !value.isEmpty else { return [] }
        return value.split(separator: ",").compactMap { Int($0) }
    }

    private static func int64List(_ value: String?) -> [Int64] {
        guard let value, !value.isEmpty else { return [] }
        return value.split(separator: ",").compactMap { Int64($0) }
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value, !value.isEmpty else { return nil }
        return value
    }
}

/// 离线草稿的本机持久化。与缓存分开放，避免清理缓存时把未发送的写入丢掉。
private enum OfflineDraftStore {

    private static var fileURL: URL? {
        guard let base = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first else { return nil }
        let directory = base.appendingPathComponent("Zhongmiao", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("offline-drafts.json")
    }

    static func load() -> [OfflineDraft] {
        guard let fileURL,
              let data = try? Data(contentsOf: fileURL) else { return [] }
        return (try? JSONDecoder().decode([OfflineDraft].self, from: data)) ?? []
    }

    static func save(_ drafts: [OfflineDraft]) {
        guard let fileURL else { return }
        guard !drafts.isEmpty else {
            try? FileManager.default.removeItem(at: fileURL)
            return
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(drafts) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
