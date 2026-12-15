import Foundation
import Observation
import ZhongmiaoCore

struct HuozhiCategoryOption: Identifiable, Hashable, Sendable {
    var id: Int
    var title: String
    var depth: Int
}

@MainActor
@Observable
final class HuozhiModel {

    enum SubmitOutcome: Equatable {
        case saved(HuozhiTransaction)
        case queued
        case unknown
        case failed(String)
    }

    let service: ServiceDefinition
    let baseURL: URL
    let center: IntegrationCenter

    private(set) var snapshot: HuozhiSnapshot?
    private(set) var selectedBookID: Int?
    private(set) var lastUpdated: Date?
    private(set) var isLoading = false
    private(set) var isSubmitting = false
    private(set) var error: String?

    // 流水列表独立于快照分页：快照只存首页，翻页与筛选都走这里。
    private(set) var transactionGroups: [HuozhiDayGroup] = []
    private(set) var transactionTotal = 0
    private(set) var transactionSummary: HuozhiPeriodSummary?
    private(set) var transactionFilter = HuozhiTransactionFilter()
    private(set) var transactionError: String?
    private(set) var isLoadingTransactions = false
    private(set) var isLoadingMoreTransactions = false
    private var transactionPage = 1
    /// 每次重置列表都递增；旧请求回来时据此丢弃，避免筛选切换时被过期结果覆盖。
    private var transactionGeneration = 0

    // 统计与资产曲线独立于快照，按需加载。
    private(set) var statistics: HuozhiStatistics?
    private(set) var assetTimeline: [HuozhiAssetTimelinePoint] = []
    private(set) var isLoadingStatistics = false
    private(set) var statisticsError: String?

    // 流水回收站。
    private(set) var deletedTransactions: [HuozhiTransaction] = []
    private(set) var isLoadingDeleted = false
    private(set) var deletedError: String?

    private let transactionPageSize = 30

    init(service: ServiceDefinition, baseURL: URL, center: IntegrationCenter) {
        self.service = service
        self.baseURL = baseURL
        self.center = center
    }

    private func client(jwt: String) -> HuozhiClient {
        HuozhiClient(baseURL: baseURL, jwt: jwt)
    }

    // MARK: - 读取

    func loadCache() async {
        guard snapshot == nil else { return }
        if let cached = await center.cache.load(HuozhiSnapshot.self, serviceID: "huozhi") {
            snapshot = cached.payload
            selectedBookID = cached.payload.selectedBookID
            lastUpdated = cached.fetchedAt
            let page = cached.payload.transactions
            transactionGroups = page.grouped
            transactionTotal = page.total ?? page.transactionCount
            transactionSummary = page.summary
            transactionPage = 1
        }
    }

    func refreshIfNeeded() async {
        if let lastUpdated, Date().timeIntervalSince(lastUpdated) < 120 { return }
        await refresh()
    }

    func refresh() async {
        guard !isLoading else { return }
        guard let jwt = center.credential(for: "huozhi")?.jwt, !jwt.isEmpty else { return }
        isLoading = true
        error = nil
        do {
            let value = try await withAuth { jwt -> HuozhiSnapshot in
                let client = client(jwt: jwt)
                let user = try await client.me()
                let books = try await client.books()
                guard !books.isEmpty else {
                    throw IntegrationAPIError.server(code: -1, message: "货殖没有可用账本")
                }

                let preferred = selectedBookID ?? snapshot?.selectedBookID ?? user.defaultBookID
                let book = books.first { $0.id == preferred }
                    ?? books.first { $0.isDefault == true }
                    ?? books[0]

                async let accountsTask = client.accounts(bookID: book.id)
                async let categoriesTask = client.categories(bookID: book.id)
                async let assetsTask = client.assets(bookID: book.id)
                async let transactionsTask = client.transactions(bookID: book.id, pageSize: transactionPageSize)
                async let budgetsTask = client.budgets(bookID: book.id)

                let accountsValue = try await accountsTask
                let categoriesValue = try await categoriesTask
                let assetsValue = try await assetsTask
                let transactionsValue = try await transactionsTask
                let cards = (try? await client.creditSummary()) ?? []
                let budgets = (try? await budgetsTask) ?? []

                return HuozhiSnapshot(
                    user: user,
                    books: books,
                    selectedBookID: book.id,
                    accounts: accountsValue.accounts,
                    accountSummary: accountsValue.summary,
                    categories: categoriesValue,
                    assets: assetsValue,
                    creditCards: cards,
                    transactions: transactionsValue,
                    budgets: budgets
                )
            }
            snapshot = value
            selectedBookID = value.selectedBookID
            lastUpdated = .now
            center.markValid(serviceID: "huozhi")
            await center.cache.save(value, serviceID: "huozhi")

            if transactionFilter.isActive {
                // 快照永远是"全部流水"首页；筛选态下拉刷新也要按当前条件重取。
                await reloadTransactions()
            } else {
                transactionGeneration += 1
                transactionGroups = value.transactions.grouped
                transactionTotal = value.transactions.total ?? value.transactions.transactionCount
                transactionSummary = value.transactions.summary
                transactionPage = 1
            }
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
            center.reportError(error, for: "huozhi")
        }
        isLoading = false
    }

    func selectBook(_ id: Int) {
        guard id != selectedBookID else { return }
        selectedBookID = id
        // 账户与分类属于旧账本，切换后旧筛选会全部失效。
        transactionFilter = HuozhiTransactionFilter()
        Task { await refresh() }
    }

    /// 新建账本后选中它并刷新。返回错误文案；nil 表示成功。
    func createBook(name: String) async -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "账本名称不能为空" }
        do {
            let book = try await withAuth { jwt in
                try await client(jwt: jwt).createBook(name: trimmed)
            }
            selectedBookID = book.id
            await refresh()
            return nil
        } catch {
            let message = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
            center.reportError(error, for: "huozhi")
            return message
        }
    }

    // MARK: - 写入

    func submit(_ draft: HuozhiDraft, currency: String?, isOffline: Bool = false) async -> SubmitOutcome {
        let validated: HuozhiDraft
        do {
            validated = try draft.validated()
        } catch {
            return .failed((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        }

        guard !isSubmitting else { return .failed("正在提交，请稍候") }
        isSubmitting = true
        defer { isSubmitting = false }

        // 确认离线时先落本地，绝不发请求：这样不存在“服务端可能已写入”的歧义。
        if isOffline {
            let amountText = NSDecimalNumber(decimal: validated.amount).stringValue
            center.enqueueDraft(OfflineDraft(
                serviceID: "huozhi",
                kind: .huozhiTransaction,
                title: "\(validated.kind.title) \(amountText)",
                payload: [
                    "kind": validated.kind.rawValue,
                    "amount": amountText,
                    "book_id": String(validated.bookID),
                    "account_id": String(validated.accountID),
                    "to_account_id": validated.toAccountID.map(String.init) ?? "",
                    "category_id": String(validated.categoryID),
                    "date": validated.date,
                    "note": validated.note,
                    "currency": currency ?? ""
                ]
            ))
            return .queued
        }

        do {
            let created = try await withAuth { jwt in
                try await client(jwt: jwt).create(validated, currency: currency)
            }
            await refresh()
            return .saved(created)
        } catch {
            let apiError = error as? IntegrationAPIError ?? .transport(error.localizedDescription)
            if isAmbiguous(apiError) {
                if await reconcile(validated) {
                    return .saved(HuozhiTransaction(
                        id: 0,
                        type: validated.kind.isTransfer ? "transfer" : validated.kind.rawValue,
                        amount: NSDecimalNumber(decimal: validated.amount).doubleValue,
                        txDate: validated.date,
                        description: validated.note
                    ))
                }
                return .unknown
            }
            if apiError.needsReauthorization {
                center.reportError(apiError, for: "huozhi")
            }
            self.error = apiError.userMessage
            return .failed(apiError.userMessage)
        }
    }

    /// 超时/5xx 时服务端可能已经写入；拉最近流水核对，找到就当成功，找不到就交给用户决定。
    func reconcile(_ draft: HuozhiDraft) async -> Bool {
        do {
            let page = try await withAuth { jwt in
                try await client(jwt: jwt).transactions(bookID: draft.bookID, pageSize: 50)
            }
            let candidates = page.grouped.flatMap(\.transactions).map { transaction in
                HuozhiReconcileCandidate(
                    id: transaction.id,
                    amount: HuozhiDate.decimal(from: transaction.amount),
                    accountID: transaction.accountId ?? 0,
                    toAccountID: transaction.toAccountId,
                    day: transaction.day,
                    note: [transaction.description, transaction.remark]
                        .compactMap { $0 }
                        .joined(separator: " ")
                )
            }
            guard candidates.contains(where: { draft.matches($0) }) else {
                return false
            }
            await refresh()
            return true
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
            return false
        }
    }

    // MARK: - 流水列表（分页与筛选）

    var transactionCount: Int {
        transactionGroups.reduce(0) { $0 + $1.transactions.count }
    }

    var hasMoreTransactions: Bool {
        transactionTotal > 0 && transactionCount < transactionTotal
    }

    /// 编辑时用完整账户列表，避免隐藏/归档账户不在候选里导致选择器失配。
    var editableAccounts: [HuozhiAccount] {
        snapshot?.accounts ?? []
    }

    func applyTransactionFilter(_ filter: HuozhiTransactionFilter) async {
        transactionFilter = filter
        await reloadTransactions()
    }

    func reloadTransactions() async {
        guard let bookID = selectedBookID ?? snapshot?.selectedBookID, bookID > 0 else { return }
        guard center.credential(for: "huozhi")?.jwt?.isEmpty == false else { return }

        transactionGeneration += 1
        let generation = transactionGeneration
        isLoadingTransactions = true
        transactionError = nil
        defer { isLoadingTransactions = false }

        do {
            let page = try await withAuth { jwt in
                try await client(jwt: jwt).transactions(
                    bookID: bookID,
                    pageSize: transactionPageSize,
                    page: 1,
                    filter: transactionFilter
                )
            }
            guard generation == transactionGeneration else { return }
            transactionGroups = page.grouped
            transactionTotal = page.total ?? page.transactionCount
            transactionSummary = page.summary
            transactionPage = 1
        } catch {
            guard generation == transactionGeneration else { return }
            let message = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
            transactionError = message
            center.reportError(error, for: "huozhi")
        }
    }

    func loadMoreTransactions() async {
        guard hasMoreTransactions, !isLoadingTransactions, !isLoadingMoreTransactions else { return }
        guard let bookID = selectedBookID ?? snapshot?.selectedBookID, bookID > 0 else { return }

        let generation = transactionGeneration
        isLoadingMoreTransactions = true
        defer { isLoadingMoreTransactions = false }

        let nextPage = transactionPage + 1
        do {
            let page = try await withAuth { jwt in
                try await client(jwt: jwt).transactions(
                    bookID: bookID,
                    pageSize: transactionPageSize,
                    page: nextPage,
                    filter: transactionFilter
                )
            }
            guard generation == transactionGeneration else { return }
            merge(page.grouped)
            transactionPage = nextPage
            if let total = page.total {
                transactionTotal = total
            }
        } catch {
            guard generation == transactionGeneration else { return }
            transactionError = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
        }
    }

    /// 页与页之间可能落在同一天；按日期合并并去掉重复 id。
    private func merge(_ incoming: [HuozhiDayGroup]) {
        var indexByDate: [String: Int] = [:]
        for (index, group) in transactionGroups.enumerated() {
            indexByDate[group.date] = index
        }
        for group in incoming {
            if let index = indexByDate[group.date] {
                let existing = Set(transactionGroups[index].transactions.map(\.id))
                let additions = group.transactions.filter { !existing.contains($0.id) }
                transactionGroups[index].transactions.append(contentsOf: additions)
            } else {
                transactionGroups.append(group)
                indexByDate[group.date] = transactionGroups.count - 1
            }
        }
        transactionGroups.sort { $0.date > $1.date }
    }

    /// 保存单条流水的局部修改。返回错误文案；nil 表示成功。
    func updateTransaction(id: Int, patch: HuozhiTransactionPatch) async -> String? {
        guard patch.hasChanges else { return nil }
        do {
            _ = try await withAuth { jwt in
                try await client(jwt: jwt).updateTransaction(id: id, patch: patch)
            }
            await refresh()
            return nil
        } catch {
            let apiError = error as? IntegrationAPIError ?? .transport(error.localizedDescription)
            if apiError.needsReauthorization {
                center.reportError(apiError, for: "huozhi")
            }
            return apiError.userMessage
        }
    }

    /// 加载收支统计与资产时间线。
    func loadStatistics(startDate: Date, endDate: Date, months: Int = 6) async {
        guard let bookID = selectedBookID ?? snapshot?.selectedBookID, bookID > 0 else { return }
        guard center.credential(for: "huozhi")?.jwt?.isEmpty == false else { return }

        isLoadingStatistics = true
        statisticsError = nil
        defer { isLoadingStatistics = false }

        do {
            async let statsTask = withAuth { jwt in
                try await client(jwt: jwt).statistics(
                    bookID: bookID,
                    startDate: startDate,
                    endDate: endDate
                )
            }
            async let timelineTask = withAuth { jwt in
                try await client(jwt: jwt).assetTimeline(months: months)
            }
            let stats = try await statsTask
            let timeline = try await timelineTask
            statistics = stats
            assetTimeline = timeline
        } catch {
            statisticsError = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
            center.reportError(error, for: "huozhi")
        }
    }

    /// 保存预算。`existing` 为空表示新建，否则按补丁更新。返回错误文案；nil 表示成功。
    func saveBudget(
        existing: HuozhiBudget?,
        periodType: String,
        categoryID: Int,
        amount: Double,
        startDate: Date,
        endDate: Date
    ) async -> String? {
        guard amount > 0 else { return "预算金额必须大于 0" }
        let start = HuozhiDate.dayString(startDate)
        let end = HuozhiDate.dayString(endDate)
        guard start <= end else { return "结束日期不能早于开始日期" }

        do {
            _ = try await withAuth { jwt -> HuozhiBudget in
                let client = client(jwt: jwt)
                if let existing {
                    var patch = HuozhiBudgetPatch()
                    if periodType != (existing.periodType ?? "monthly") { patch.periodType = periodType }
                    if categoryID != (existing.categoryId ?? 0) { patch.categoryID = categoryID }
                    if abs(amount - existing.amount) > 0.000_001 { patch.amount = amount }
                    if start.prefix(10) != (existing.startDate ?? "").prefix(10) {
                        patch.startDate = start
                    }
                    if end.prefix(10) != (existing.endDate ?? "").prefix(10) {
                        patch.endDate = end
                    }
                    guard patch.hasChanges else { return existing }
                    return try await client.updateBudget(id: existing.id, patch: patch)
                }

                guard let bookID = selectedBookID ?? snapshot?.selectedBookID, bookID > 0 else {
                    throw IntegrationAPIError.server(code: -1, message: "还没有可用账本")
                }
                return try await client.createBudget(HuozhiBudgetCreate(
                    bookID: bookID,
                    periodType: periodType,
                    categoryID: categoryID,
                    amount: amount,
                    startDate: start,
                    endDate: end
                ))
            }
            await refresh()
            return nil
        } catch {
            let message = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
            center.reportError(error, for: "huozhi")
            return message
        }
    }

    func deleteBudget(id: Int) async -> String? {
        do {
            try await withAuth { jwt in
                try await client(jwt: jwt).deleteBudget(id: id)
            }
            await refresh()
            return nil
        } catch {
            let message = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
            center.reportError(error, for: "huozhi")
            return message
        }
    }

    func deleteTransaction(id: Int) async -> String? {
        do {
            try await withAuth { jwt in
                try await client(jwt: jwt).deleteTransaction(id: id)
            }
            await refresh()
            return nil
        } catch {
            let message = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
            center.reportError(error, for: "huozhi")
            return message
        }
    }

    /// 从回收站恢复一条流水。
    func recoverTransaction(id: Int) async -> String? {
        do {
            try await withAuth { jwt in
                try await client(jwt: jwt).recoverTransaction(id: id)
            }
            deletedTransactions.removeAll { $0.id == id }
            await refresh()
            return nil
        } catch {
            let message = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
            center.reportError(error, for: "huozhi")
            return message
        }
    }

    func loadDeletedTransactions() async {
        guard !isLoadingDeleted else { return }
        isLoadingDeleted = true
        deletedError = nil
        defer { isLoadingDeleted = false }
        do {
            deletedTransactions = try await withAuth { jwt in
                try await client(jwt: jwt).deletedTransactions()
            }
        } catch {
            deletedError = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
            center.reportError(error, for: "huozhi")
        }
    }

    private func withAuth<T>(_ operation: (String) async throws -> T) async throws -> T {
        guard let jwt = center.credential(for: "huozhi")?.jwt, !jwt.isEmpty else {
            throw IntegrationAPIError.unauthorized
        }
        do {
            return try await operation(jwt)
        } catch let error as IntegrationAPIError where error.needsReauthorization {
            await center.validateIfConfigured(serviceID: "huozhi", baseURL: baseURL)
            guard let refreshed = center.credential(for: "huozhi")?.jwt,
                  !refreshed.isEmpty,
                  refreshed != jwt else {
                throw error
            }
            return try await operation(refreshed)
        }
    }

    private func isAmbiguous(_ error: IntegrationAPIError) -> Bool {
        switch error {
        case .transport, .decoding:
            true
        case .http(let status, _):
            status >= 500
        default:
            false
        }
    }

    // MARK: - 派生数据

    var books: [HuozhiBook] { snapshot?.books ?? [] }

    var accounts: [HuozhiAccount] {
        (snapshot?.accounts ?? []).filter { $0.isArchived != true && $0.isHidden != true }
    }

    var creditAccounts: [HuozhiAccount] {
        accounts.filter(\.isCredit)
    }

    var paymentAccounts: [HuozhiAccount] {
        accounts.filter { !$0.isCredit }
    }

    var expenseOptions: [HuozhiCategoryOption] {
        options(kind: "expense")
    }

    var incomeOptions: [HuozhiCategoryOption] {
        options(kind: "income")
    }

    var recentGroups: [HuozhiDayGroup] {
        transactionGroups
    }

    var creditCards: [HuozhiCreditCard] {
        if let cards = snapshot?.creditCards, !cards.isEmpty { return cards }
        return creditAccounts.map { account in
            HuozhiCreditCard(
                id: account.id,
                name: account.name,
                bankName: account.bankName,
                cardNo4: account.cardNo4,
                repayDay: account.repayDay,
                billDay: account.billDay,
                balance: account.balance,
                creditLimit: account.creditLimit
            )
        }
    }

    var budgets: [HuozhiBudget] {
        snapshot?.budgets ?? []
    }

    /// 预算行显示的分类名；总预算（categoryId = 0）显示「总预算」。
    func budgetTitle(_ budget: HuozhiBudget) -> String {
        guard let categoryID = budget.categoryId, categoryID != 0 else { return "总预算" }
        guard let tree = snapshot?.categories else { return "分类预算" }
        let all = tree.expense + tree.income + tree.system
        func find(_ nodes: [HuozhiCategory]) -> String? {
            for node in nodes {
                if node.id == categoryID { return node.name }
                if let children = node.children, let name = find(children) { return name }
            }
            return nil
        }
        return find(all) ?? "分类预算"
    }

    func account(id: Int?) -> HuozhiAccount? {
        guard let id else { return nil }
        return accounts.first { $0.id == id }
    }

    func accountName(id: Int?) -> String? {
        guard let id else { return nil }
        return snapshot?.accounts.first { $0.id == id }?.name
    }

    func currency(for accountID: Int?) -> String? {
        account(id: accountID)?.currency
    }

    private func options(kind: String) -> [HuozhiCategoryOption] {
        guard let tree = snapshot?.categories else { return [] }
        return tree.flattened(kind: kind)
            .filter { $0.category.isHidden != true }
            .map { item in
                HuozhiCategoryOption(
                    id: item.category.id,
                    title: String(repeating: "　", count: item.depth) + item.category.name,
                    depth: item.depth
                )
            }
    }
}
