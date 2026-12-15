import AppIntents
import Foundation
import ZhongmiaoCore

/// 快捷指令调用的「开启演出盯场」。
///
/// 这是无 APNs 场景下**唯一能在后台开岛**的官方路径：
/// `LiveActivityIntent` 允许系统直接拉起 App 进程执行本方法，而不打开界面。
/// 系统因此把它作为快捷指令自动化里的一个动作暴露出来。
///
/// 它只读本地缓存、不联网：被拉起的那十几毫秒里没有时间等幕间响应，
/// 而且自动化在深夜也可能触发，此时未必有网络。缓存由前台刷新写入，见 `ShowStore`。
struct StartShowIntent: LiveActivityIntent {

    // 协议里的这几个静态属性声明为 `var`，但实现必须用 `let`：
    // 全局可变状态在 Swift 6 严格并发下不可通过。
    static let title: LocalizedStringResource = "开启演出盯场"
    static let description = IntentDescription(
        "读取已缓存的演出，若开演时间已进入灵动岛窗口，就把岛亮起来；不在窗口内则什么也不做。"
    )

    /// 必须是 false：为 true 会强制打开 App 界面，自动化就不再是静默的了。
    static let openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult {
        let settings = SettingsStorage.load()
        guard settings.showsEnabled else { return .result() }

        let library = await ShowStore.standard().snapshot()
        let shows = library.upcoming()

        // 顺带重排一次提醒：自动化一天跑两次，正好是排程的兜底时机，
        // 即便某次前台刷新失败，这里也能补上。
        await ShowScheduler().sync(shows, lead: settings.showsReminderLead)

        await ShowIslandController.shared.align(shows: shows, lead: settings.showsIslandLead)
        return .result()
    }
}

// MARK: - 记账 / 加任务 / 写日记

/// 快捷指令：记一笔支出。
struct RecordExpenseIntent: AppIntent {

    static let title: LocalizedStringResource = "记一笔支出"
    static let description = IntentDescription("在货殖里记一笔支出，使用默认账本、第一个支出账户与默认分类。")
    static let openAppWhenRun: Bool = false

    @Parameter(title: "金额", description: "支出的金额，单位元")
    var amount: Double

    @Parameter(title: "备注")
    var note: String?

    @Parameter(title: "日期", description: "默认今天")
    var date: Date?

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let baseURL = intentBaseURL("huozhi") else {
            throw IntentError.notConfigured("货殖还没有配置地址")
        }
        guard let jwt = await intentCredential("huozhi")?.jwt, !jwt.isEmpty else {
            throw IntentError.notConfigured("货殖还没有登录")
        }
        guard amount > 0 else {
            throw IntentError.invalidInput("金额必须大于 0")
        }

        let client = HuozhiClient(baseURL: baseURL, jwt: jwt)
        let books = try await client.books()
        guard let book = books.first(where: { $0.isDefault == true }) ?? books.first else {
            throw IntentError.invalidInput("货殖里还没有账本")
        }
        let accounts = try await client.accounts(bookID: book.id).accounts
        guard let account = accounts.first(where: { !$0.isCredit && $0.isArchived != true })
            ?? accounts.first else {
            throw IntentError.invalidInput("货殖里还没有可用账户")
        }
        let tree = try await client.categories(bookID: book.id)
        guard let category = tree.flattened(kind: "expense").first?.category else {
            throw IntentError.invalidInput("货殖里还没有支出分类")
        }

        let draft = HuozhiDraft(
            kind: .expense,
            amount: Decimal(amount),
            bookID: book.id,
            accountID: account.id,
            categoryID: category.id,
            date: intentDayString(date ?? Date()),
            note: note ?? ""
        )
        _ = try await client.create(draft, currency: book.currency ?? account.currency)
        return .result(dialog: "已记一笔 \(amount) 元")
    }
}

/// 快捷指令：新建任务。
struct AddTaskIntent: AppIntent {

    static let title: LocalizedStringResource = "新建任务"
    static let description = IntentDescription("在慎始里新建一个任务。")
    static let openAppWhenRun: Bool = false

    @Parameter(title: "任务标题")
    var titleText: String

    @Parameter(title: "备注")
    var notes: String?

    @Parameter(title: "截止日期")
    var dueDate: Date?

    @Parameter(title: "优先级", description: "0 普通，1 高，2 紧急", default: 0)
    var priority: Int

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let baseURL = intentBaseURL("shenshi") else {
            throw IntentError.notConfigured("慎始还没有配置地址")
        }
        let token = await intentCredential("shenshi")?.bearer ?? ""
        let trimmed = titleText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw IntentError.invalidInput("任务标题不能为空")
        }
        _ = try await ShenshiClient(baseURL: baseURL, token: token).createTask(
            title: trimmed,
            notes: notes ?? "",
            dueDate: dueDate.map(intentDayString),
            priority: priority,
            clientID: UUID().uuidString
        )
        return .result(dialog: "已新建任务「\(trimmed)」")
    }
}

/// 快捷指令：写一篇日记。
struct WriteDiaryIntent: AppIntent {

    static let title: LocalizedStringResource = "写日记"
    static let description = IntentDescription("把一段文字写进吾身当天的日记。")
    static let openAppWhenRun: Bool = false

    @Parameter(title: "内容")
    var content: String

    @Parameter(title: "日期", description: "默认今天")
    var date: Date?

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let baseURL = intentBaseURL("diarum") else {
            throw IntentError.notConfigured("吾身还没有配置地址")
        }
        guard let jwt = await intentCredential("diarum")?.jwt, !jwt.isEmpty else {
            throw IntentError.notConfigured("吾身还没有登录")
        }
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw IntentError.invalidInput("日记内容不能为空")
        }
        _ = try await DiarumClient(baseURL: baseURL, jwt: jwt).save(
            date: intentDayString(date ?? Date()),
            content: trimmed
        )
        return .result(dialog: "日记已写入吾身")
    }
}

enum IntentError: LocalizedError {
    case notConfigured(String)
    case invalidInput(String)

    var errorDescription: String? {
        switch self {
        case .notConfigured(let message), .invalidInput(let message): message
        }
    }
}

func intentBaseURL(_ serviceID: String) -> URL? {
    guard let service = ServiceCatalog.service(id: serviceID) else { return nil }
    let settings = SettingsStorage.load()
    return ServiceURLResolver.url(
        for: service,
        settings: settings.addressing,
        override: settings.preference(for: service).urlOverride
    )
}

func intentCredential(_ serviceID: String) async -> IntegrationCredential? {
    await MainActor.run {
        SecretStore().credential(for: serviceID)
    }
}

func intentDayString(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy-MM-dd"
    return formatter.string(from: date)
}

struct ZhongmiaoShortcuts: AppShortcutsProvider {

    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: RecordExpenseIntent(),
            phrases: ["用\(.applicationName)记一笔", "记一笔到\(.applicationName)"],
            shortTitle: "记一笔",
            systemImageName: "yensign.circle"
        )
        AppShortcut(
            intent: AddTaskIntent(),
            phrases: ["用\(.applicationName)加任务", "给\(.applicationName)加个任务"],
            shortTitle: "加任务",
            systemImageName: "checklist"
        )
        AppShortcut(
            intent: WriteDiaryIntent(),
            phrases: ["用\(.applicationName)写日记", "写日记到\(.applicationName)"],
            shortTitle: "写日记",
            systemImageName: "book.closed"
        )
    }
}
