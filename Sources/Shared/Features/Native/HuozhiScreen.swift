import Charts
import SwiftUI
import ZhongmiaoCore

struct HuozhiScreen: View {

    @Environment(AppModel.self) private var model
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    let service: ServiceDefinition
    let baseURL: URL
    let definition: IntegrationDefinition

    @State private var store: HuozhiModel
    @State private var showCredential = false
    @State private var entry: EntryRequest?
    @State private var expandedTransactionID: Int?
    @State private var editingTransaction: HuozhiTransaction?
    @State private var showTransactionFilter = false
    @State private var keywordText = ""
    @State private var showBookComposer = false
    @State private var bookName = ""
    @State private var actionError: String?
    @State private var showStatistics = false
    @State private var budgetEditRequest: BudgetEditRequest?
    @State private var showDeletedTransactions = false
    @State private var pendingDeleteTransaction: HuozhiTransaction?

    private struct BudgetEditRequest: Identifiable {
        let id = UUID()
        var budget: HuozhiBudget?
    }

    private struct EntryRequest: Identifiable {
        let id = UUID()
        var kind: HuozhiEntryKind
        var creditAccountID: Int?
    }

    init(
        service: ServiceDefinition,
        baseURL: URL,
        definition: IntegrationDefinition,
        center: IntegrationCenter
    ) {
        self.service = service
        self.baseURL = baseURL
        self.definition = definition
        _store = State(initialValue: HuozhiModel(service: service, baseURL: baseURL, center: center))
    }

    var body: some View {
        IntegrationSplitLayout(
            sidebar: {
                if isExpanded {
                    sidebarContent
                } else {
                    sidebarContent
                        .sheet(item: $editingTransaction) { transaction in
                            HuozhiTransactionEditorSheet(store: store, transaction: transaction)
                        }
                }
            },
            detail: {
                if let transaction = editingTransaction {
                    HuozhiTransactionEditorSheet(
                        store: store,
                        transaction: transaction,
                        showsDismiss: false
                    )
                    .id(transaction.id)
                } else {
                    IntegrationSplitPlaceholder(title: service.name)
                }
            }
        )
    }

    private var isExpanded: Bool {
        IntegrationSplitRule.isExpanded(horizontalSizeClass)
    }

    private var sidebarContent: some View {
        List {
            Section {
                assetCard
                    .listRowInsets(EdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 14))
            }

            if let state = bannerState {
                Section {
                    IntegrationStatusBanner(
                        state: state,
                        error: store.error ?? store.center.lastErrors["huozhi"],
                        onConfigure: { showCredential = true },
                        onRetry: { Task { await store.refresh() } },
                        isOffline: !model.network.isOnline
                    )
                    .listRowInsets(EdgeInsets())
                }
            }

            if let actionError {
                Section {
                    Text(actionError)
                        .zmFont(.caption)
                        .foregroundStyle(.red)
                }
            }

            if !store.center.drafts(for: "huozhi").isEmpty {
                Section {
                    IntegrationOfflineDraftBanner(drafts: store.center.drafts(for: "huozhi")) {
                        Task { await store.center.flushOfflineDrafts() }
                    }
                }
            }

            if store.books.isEmpty {
                Section {
                    Button {
                        showBookComposer = true
                    } label: {
                        Label("新建账本", systemImage: "book.closed")
                    }
                } footer: {
                    Text("原生记账需要一个账本。新建后会初始化系统分类，可以直接开始记账。")
                }
            }

            Section {
                Button {
                    startEntry(.expense)
                } label: {
                    Label("记一笔", systemImage: "square.and.pencil")
                        .zmFont(.headline)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }

            if store.books.count > 1 {
                Section {
                    Picker(
                        "账本",
                        selection: Binding(
                            get: { store.selectedBookID ?? store.books.first?.id ?? 0 },
                            set: { store.selectBook($0) }
                        )
                    ) {
                        ForEach(store.books) { book in
                            Text(book.name).tag(book.id)
                        }
                    }
                } header: {
                    Text("账本")
                }
            }

            Section {
                ForEach(store.budgets) { budget in
                    Button {
                        budgetEditRequest = BudgetEditRequest(budget: budget)
                    } label: {
                        budgetRow(budget)
                    }
                    .buttonStyle(.plain)
                }
                Button {
                    budgetEditRequest = BudgetEditRequest(budget: nil)
                } label: {
                    Label("新建预算", systemImage: "plus.circle")
                        .zmFont(.subheadline)
                }
            } header: {
                Text("预算")
            }

            if !store.creditCards.isEmpty {
                Section {
                    ForEach(store.creditCards) { card in
                        Button {
                            startEntry(.repayment, creditAccountID: card.id)
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "creditcard")
                                    .foregroundStyle(.orange)
                                    .frame(width: 22)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(card.name)
                                        .zmFont(.subheadline, weight: .medium)
                                    Text(creditSubtitle(card))
                                        .zmFont(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 6)
                                Text(money(card.balance))
                                    .zmFont(.subheadline, monospacedDigit: true)
                                    .foregroundStyle(card.balance > 0 ? .orange : .secondary)
                                Image(systemName: "chevron.right")
                                    .zmFont(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    Text("信用卡还款")
                }
            }

            Section {
                transactionFilterBar
                    .listRowInsets(EdgeInsets(top: 8, leading: 14, bottom: 8, trailing: 14))
            } header: {
                HStack {
                    Text("流水")
                    Spacer()
                    Button("回收站") {
                        showDeletedTransactions = true
                    }
                    .zmFont(.caption2)
                    .textCase(nil)
                }
            }

            if let error = store.transactionError {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("流水加载失败", systemImage: "exclamationmark.triangle")
                            .zmFont(.caption, weight: .medium)
                            .foregroundStyle(.orange)
                        Text(error)
                            .zmFont(.caption2)
                            .foregroundStyle(.secondary)
                        Button("重试") {
                            Task { await store.reloadTransactions() }
                        }
                        .zmFont(.caption)
                    }
                }
            }

            if store.isLoadingTransactions && store.recentGroups.isEmpty {
                Section {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("正在加载流水…")
                            .zmFont(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            } else if store.recentGroups.isEmpty {
                Section {
                    EmptyStateView(
                        symbol: "list.bullet.rectangle",
                        title: store.transactionFilter.isActive ? "没有符合条件的流水" : "还没有流水",
                        message: store.transactionFilter.isActive
                            ? "换个关键词或放宽筛选条件试试。"
                            : "记一笔支出、收入或转账，会直接同步到货殖。"
                    )
                    .listRowBackground(Color.clear)
                }
            } else {
                ForEach(store.recentGroups) { group in
                    Section {
                        ForEach(group.transactions) { transaction in
                            transactionRow(transaction)
                        }
                    } header: {
                        HStack {
                            Text(dayLabel(group.date))
                            Spacer()
                            Text("\(group.transactions.count) 笔")
                                .zmFont(.caption2, monospacedDigit: true)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Section {
                    if store.hasMoreTransactions {
                        Button {
                            Task { await store.loadMoreTransactions() }
                        } label: {
                            HStack(spacing: 6) {
                                if store.isLoadingMoreTransactions {
                                    ProgressView().controlSize(.small)
                                }
                                Text(store.isLoadingMoreTransactions ? "正在加载…" : "加载更多")
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .disabled(store.isLoadingMoreTransactions)
                    } else {
                        Text("已显示全部 \(store.transactionCount) 笔")
                            .zmFont(.caption2)
                            .foregroundStyle(.tertiary)
                            .frame(maxWidth: .infinity)
                    }
                }
            }
        }
        .navigationTitle(service.name)
        .integrationOfflineBanner(model.network.isOnline)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showStatistics = true
                } label: {
                    Image(systemName: "chart.bar.xaxis")
                }
                .accessibilityLabel("收支统计")
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    startEntry(.expense)
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("记一笔")
            }
            ToolbarItem(placement: .primaryAction) {
                IntegrationScreenMenu(service: service, definition: definition) {
                    Task { await store.refresh() }
                }
            }
        }
        .refreshable {
            await store.refresh()
        }
        .task {
            await store.loadCache()
            if model.network.isOnline {
                await store.refreshIfNeeded()
            }
        }
        .refreshWhenIntegrationReady(center: store.center, serviceID: "huozhi") {
            Task {
                guard model.network.isOnline else { return }
                await store.refresh()
            }
        }
        .onChange(of: model.network.isOnline) { _, online in
            if online { Task { await store.refresh() } }
        }
        .onChange(of: store.transactionFilter) { _, filter in
            // 切换账本会重置筛选，输入框要跟着清空。
            if keywordText != filter.keyword { keywordText = filter.keyword }
        }
        .sheet(item: $entry) { request in
            HuozhiEntrySheet(
                store: store,
                initialKind: request.kind,
                presetCreditAccountID: request.creditAccountID
            )
        }
        .sheet(isPresented: $showTransactionFilter) {
            HuozhiTransactionFilterSheet(
                accounts: store.accounts,
                expenseOptions: store.expenseOptions,
                incomeOptions: store.incomeOptions,
                initial: store.transactionFilter
            ) { applied in
                keywordText = applied.keyword
                Task { await store.applyTransactionFilter(applied) }
            }
        }
        .sheet(isPresented: $showCredential) {
            CredentialSheet(definition: definition, service: service)
        }
        .sheet(isPresented: $showStatistics) {
            HuozhiStatisticsSheet(store: store)
        }
        .sheet(item: $budgetEditRequest) { request in
            HuozhiBudgetEditorSheet(store: store, budget: request.budget)
        }
        .sheet(isPresented: $showDeletedTransactions) {
            HuozhiDeletedTransactionsSheet(store: store)
        }
        .confirmationDialog(
            "删除这笔流水？",
            isPresented: Binding(
                get: { pendingDeleteTransaction != nil },
                set: { if !$0 { pendingDeleteTransaction = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("删除", role: .destructive) {
                if let target = pendingDeleteTransaction {
                    Task { actionError = await store.deleteTransaction(id: target.id) }
                }
                pendingDeleteTransaction = nil
            }
            Button("取消", role: .cancel) { pendingDeleteTransaction = nil }
        } message: {
            Text("删除后可在流水回收站恢复。")
        }
        .alert("新建账本", isPresented: $showBookComposer) {
            TextField("账本名称", text: $bookName)
            Button("取消", role: .cancel) { bookName = "" }
            Button("创建") {
                let name = bookName
                bookName = ""
                Task { actionError = await store.createBook(name: name) }
            }
        } message: {
            Text("新账本会初始化系统分类，创建后自动切换过去。")
        }
    }

    private var bannerState: IntegrationCenter.CredentialState? {
        let state = store.center.state(for: "huozhi")
        if state.isUsable && store.error == nil { return nil }
        return state
    }

    private var transactionFilterBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .zmFont(.caption)
                        .foregroundStyle(.secondary)
                    TextField("搜索描述、商户或备注", text: $keywordText)
                        .zmFont(.caption)
                        .textFieldStyle(.plain)
                        .onSubmit { applyFilter(keyword: keywordText) }
                    if !keywordText.isEmpty {
                        Button {
                            keywordText = ""
                            applyFilter(keyword: "")
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("清除关键词")
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Color.zmCard, in: Capsule())

                Button {
                    showTransactionFilter = true
                } label: {
                    Image(systemName: "line.3.horizontal.decrease.circle")
                        .zmFont(.title3)
                        .foregroundStyle(store.transactionFilter.isActive ? Color.accentColor : Color.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("筛选流水")
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(HuozhiTransactionTypeOption.allCases) { option in
                        let selected = store.transactionFilter.type == option.value
                        Button {
                            applyFilter(type: option.value)
                        } label: {
                            Text(option.title)
                                .zmFont(.caption)
                                .foregroundStyle(selected ? Color.white : Color.secondary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(
                                    selected ? Color.accentColor : Color.secondary.opacity(0.12),
                                    in: Capsule()
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if store.transactionFilter.isActive {
                HStack(spacing: 6) {
                    Text("已筛选 \(store.transactionFilter.activeCount) 项")
                        .zmFont(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("清除筛选") {
                        keywordText = ""
                        Task { await store.applyTransactionFilter(HuozhiTransactionFilter()) }
                    }
                    .zmFont(.caption2)
                }
            }

            if let summary = store.transactionSummary, store.transactionFilter.type != "transfer" {
                Divider()
                HStack(spacing: 14) {
                    summaryMetric("收入", value: summary.totalIncome ?? 0, tint: .green)
                    summaryMetric("支出", value: summary.totalExpense ?? 0, tint: .red)
                    summaryMetric("结余", value: summary.net ?? 0, tint: .primary)
                }
            }
        }
    }

    private func summaryMetric(_ title: String, value: Double, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .zmFont(.caption2)
                .foregroundStyle(.secondary)
            Text(money(value))
                .zmFont(.caption, weight: .semibold, monospacedDigit: true)
                .foregroundStyle(tint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func applyFilter(type: String?) {
        var next = store.transactionFilter
        next.type = type
        if type == "transfer" { next.categoryID = nil }
        Task { await store.applyTransactionFilter(next) }
    }

    private func applyFilter(keyword: String) {
        var next = store.transactionFilter
        next.keyword = keyword
        Task { await store.applyTransactionFilter(next) }
    }

    private var assetCard: some View {
        let assets = store.snapshot?.assets
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("净资产")
                        .zmFont(.caption)
                        .foregroundStyle(.secondary)
                    Text(money(assets?.netAsset ?? store.snapshot?.accountSummary?.netAsset ?? 0))
                        .zmFont(.title2, weight: .semibold, monospacedDigit: true)
                }
                Spacer()
                if let last = store.lastUpdated {
                    Text(RelativeTime.short(last))
                        .zmFont(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }

            HStack(spacing: 16) {
                assetMetric("总资产", value: assets?.totalAsset ?? store.snapshot?.accountSummary?.totalAsset ?? 0, tint: .green)
                assetMetric("总负债", value: assets?.totalDebt ?? store.snapshot?.accountSummary?.totalDebt ?? 0, tint: .red)
                assetMetric("本月支出", value: assets?.monthExpense ?? 0, tint: .orange)
            }
        }
        .padding(14)
        .background(Color.zmCard, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(.separator.opacity(0.35))
        }
    }

    private func assetMetric(_ title: String, value: Double, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .zmFont(.caption2)
                .foregroundStyle(.secondary)
            Text(money(value))
                .zmFont(.caption, weight: .semibold, monospacedDigit: true)
                .foregroundStyle(tint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func transactionRow(_ transaction: HuozhiTransaction) -> some View {
        let expanded = expandedTransactionID == transaction.id
        return VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) {
                    expandedTransactionID = expanded ? nil : transaction.id
                }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: typeSymbol(transaction.type))
                        .zmFont(.footnote, weight: .semibold)
                        .foregroundStyle(typeTint(transaction.type))
                        .frame(width: 22)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(transaction.description?.isEmpty == false ? transaction.description! : (transaction.categoryName ?? typeTitle(transaction.type)))
                            .zmFont(.subheadline)
                            .lineLimit(1)
                        Text(subtitle(transaction))
                            .zmFont(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 6)

                    Text(amountText(transaction))
                        .zmFont(.subheadline, monospacedDigit: true)
                        .foregroundStyle(typeTint(transaction.type))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded {
                VStack(alignment: .leading, spacing: 5) {
                    Label(transaction.txDate.replacingOccurrences(of: "T", with: " ").prefix(16).description, systemImage: "clock")
                        .zmFont(.caption2)
                        .foregroundStyle(.secondary)
                    if let category = transaction.categoryName {
                        Label(category, systemImage: "tag")
                            .zmFont(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    if let merchant = transaction.merchant, !merchant.isEmpty {
                        Label(merchant, systemImage: "storefront")
                            .zmFont(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    if let remark = transaction.remark, !remark.isEmpty {
                        Text(remark)
                            .zmFont(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    if let tags = transaction.tags, !tags.isEmpty {
                        Text(tags.map { "#\($0.name)" }.joined(separator: " "))
                            .zmFont(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    Button {
                        editingTransaction = transaction
                    } label: {
                        Label("编辑这笔流水", systemImage: "square.and.pencil")
                            .zmFont(.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!store.center.state(for: "huozhi").isUsable)
                    .padding(.top, 2)

                    Button(role: .destructive) {
                        pendingDeleteTransaction = transaction
                    } label: {
                        Label("删除这笔流水", systemImage: "trash")
                            .zmFont(.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!store.center.state(for: "huozhi").isUsable)
                    .padding(.top, 2)
                }
                .padding(.leading, 32)
                .transition(.opacity)
            }
        }
        .padding(.vertical, 2)
    }

    private func startEntry(_ kind: HuozhiEntryKind, creditAccountID: Int? = nil) {
        guard store.center.state(for: "huozhi").isUsable else {
            showCredential = true
            return
        }
        entry = EntryRequest(kind: kind, creditAccountID: creditAccountID)
    }

    private func budgetRow(_ budget: HuozhiBudget) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(store.budgetTitle(budget))
                    .zmFont(.subheadline, weight: .medium)
                Spacer()
                Text(money(budget.amount))
                    .zmFont(.subheadline, monospacedDigit: true)
                    .foregroundStyle(.secondary)
            }
            ProgressView(value: budget.progress)
                .tint(budget.isOverBudget == true ? .red : .accentColor)
            HStack {
                Text("已用 \(money(budget.usedAmount))")
                Spacer()
                if let remaining = budget.remaining {
                    Text(remaining < 0 ? "超支 \(money(-remaining))" : "剩余 \(money(remaining))")
                        .foregroundStyle(remaining < 0 ? .red : .secondary)
                }
                if let daily = budget.dailyBudget, daily > 0 {
                    Text("日均 \(money(daily))")
                        .foregroundStyle(.tertiary)
                }
            }
            .zmFont(.caption2, monospacedDigit: true)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }

    private func creditSubtitle(_ card: HuozhiCreditCard) -> String {
        var parts: [String] = []
        if let bank = card.bankName, !bank.isEmpty { parts.append(bank) }
        if let day = card.repayDay { parts.append("\(day) 日还款") }
        if let left = card.daysLeft {
            parts.append(left < 0 ? "已逾期 \(abs(left)) 天" : "还有 \(left) 天")
        }
        return parts.isEmpty ? "信用卡" : parts.joined(separator: " · ")
    }

    private func dayLabel(_ raw: String) -> String {
        guard let date = QiansiLocalDate.parse(raw) else { return raw }
        if Calendar.current.isDateInToday(date) { return "今天" }
        if Calendar.current.isDateInYesterday(date) { return "昨天" }
        return date.formatted(.dateTime.month().day().weekday(.abbreviated))
    }

    private func subtitle(_ transaction: HuozhiTransaction) -> String {
        var parts: [String] = []
        if let account = transaction.accountName, !account.isEmpty { parts.append(account) }
        if let to = transaction.toAccountName, !to.isEmpty { parts.append("→ \(to)") }
        if parts.isEmpty { parts.append(typeTitle(transaction.type)) }
        return parts.joined(separator: " ")
    }

    private func amountText(_ transaction: HuozhiTransaction) -> String {
        let sign = transaction.isExpenseLike ? "-" : (transaction.isIncomeLike ? "+" : "")
        return sign + money(transaction.amount)
    }

    private func typeTint(_ type: String) -> Color {
        switch type {
        case "expense", "reimburse": .red
        case "income", "refund": .green
        case "transfer": .blue
        default: .secondary
        }
    }

    private func typeSymbol(_ type: String) -> String {
        switch type {
        case "expense", "reimburse": "arrow.up.right"
        case "income", "refund": "arrow.down.left"
        case "transfer": "arrow.left.arrow.right"
        default: "circle"
        }
    }

    private func typeTitle(_ type: String) -> String {
        huozhiTypeTitle(type)
    }
}

private struct HuozhiEntrySheet: View {

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    let store: HuozhiModel
    let presetCreditAccountID: Int?

    @State private var draft: HuozhiDraft
    @State private var amountText = ""
    @State private var entryDate = Date()
    @State private var note = ""
    @State private var isSaving = false
    @State private var message: String?
    @State private var didPrepare = false

    init(store: HuozhiModel, initialKind: HuozhiEntryKind, presetCreditAccountID: Int?) {
        self.store = store
        self.presetCreditAccountID = presetCreditAccountID
        _draft = State(initialValue: HuozhiDraft(
            kind: initialKind,
            date: QiansiLocalDate.dayString(Date())
        ))
    }

    private var book: HuozhiBook? {
        store.books.first { $0.id == draft.bookID }
    }

    private var categoryOptions: [HuozhiCategoryOption] {
        draft.kind == .income ? store.incomeOptions : store.expenseOptions
    }

    private var sourceAccounts: [HuozhiAccount] {
        if draft.kind == .repayment { return store.paymentAccounts }
        return store.accounts
    }

    private var targetAccounts: [HuozhiAccount] {
        if draft.kind == .repayment { return store.creditAccounts }
        return store.accounts.filter { $0.id != draft.accountID }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("类型", selection: $draft.kind) {
                        ForEach(HuozhiEntryKind.allCases) { kind in
                            Text(kind.title).tag(kind)
                        }
                    }
                    .pickerStyle(.segmented)

                    TextField("金额", text: $amountText)
                        #if os(iOS)
                        .keyboardType(.decimalPad)
                        #endif
                        .zmFont(.title3, monospacedDigit: true)

                    DatePicker("日期", selection: $entryDate, displayedComponents: .date)

                    if let book {
                        LabeledContent("账本", value: book.name)
                    }
                } header: {
                    Text("记账")
                } footer: {
                    if let book {
                        Text("记入「\(book.name)」；要换账本请先在列表页切换。")
                    } else {
                        Text("还没有可用账本，请先在网页版创建。")
                    }
                }

                if draft.kind == .expense || draft.kind == .income {
                    Section {
                        Picker("分类", selection: $draft.categoryID) {
                            Text("未分类").tag(0)
                            ForEach(categoryOptions) { option in
                                Text(option.title).tag(option.id)
                            }
                        }
                        Picker("账户", selection: $draft.accountID) {
                            ForEach(sourceAccounts) { account in
                                Text(account.name).tag(account.id)
                            }
                        }
                    } header: {
                        Text("分类与账户")
                    }
                }

                if draft.kind == .transfer {
                    Section {
                        Picker("转出账户", selection: $draft.accountID) {
                            ForEach(sourceAccounts) { account in
                                Text(account.name).tag(account.id)
                            }
                        }
                        Picker("转入账户", selection: Binding(
                            get: { draft.toAccountID ?? 0 },
                            set: { draft.toAccountID = $0 == 0 ? nil : $0 }
                        )) {
                            Text("请选择").tag(0)
                            ForEach(targetAccounts) { account in
                                Text(account.name).tag(account.id)
                            }
                        }
                    } header: {
                        Text("转账账户")
                    }
                }

                if draft.kind == .repayment {
                    Section {
                        Picker("付款账户", selection: $draft.accountID) {
                            ForEach(sourceAccounts) { account in
                                Text(account.name).tag(account.id)
                            }
                        }
                        Picker("信用卡", selection: Binding(
                            get: { draft.toAccountID ?? 0 },
                            set: { draft.toAccountID = $0 == 0 ? nil : $0 }
                        )) {
                            Text("请选择").tag(0)
                            ForEach(targetAccounts) { account in
                                Text(account.name).tag(account.id)
                            }
                        }
                    } header: {
                        Text("还款账户")
                    } footer: {
                        Text("信用卡还款会记为一笔转账，从付款账户转到信用卡，直接减少欠款。")
                    }
                }

                Section {
                    TextField("备注（可选）", text: $note)
                } header: {
                    Text("备注")
                }

                if let message {
                    Section {
                        Text(message)
                            .zmFont(.caption)
                            .foregroundStyle(draft.needsReconciliation ? .orange : .red)
                    }
                }

                if draft.needsReconciliation {
                    Section {
                        Button("重新核对流水") {
                            Task { await reconcile() }
                        }
                        .disabled(isSaving)
                        Button("确认未保存，重新提交") {
                            draft.allowResubmit()
                            message = nil
                        }
                        .disabled(isSaving)
                    }
                }

                Section {
                    Button {
                        Task { await submit() }
                    } label: {
                        HStack {
                            if isSaving { ProgressView().controlSize(.small) }
                            Text(isSaving ? "正在提交…" : "保存到货殖")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(isSaving || !draft.canSubmit || draft.bookID == 0)
                }
            }
            .navigationTitle("记一笔")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .disabled(isSaving)
                }
            }
            .task { prepare() }
            .onChange(of: draft.kind) { _, kind in
                draft.categoryID = 0
                draft.toAccountID = nil
                if kind == .repayment {
                    draft.toAccountID = presetCreditAccountID ?? store.creditAccounts.first?.id
                    draft.accountID = store.paymentAccounts.first?.id ?? draft.accountID
                } else if kind == .transfer {
                    draft.accountID = store.accounts.first?.id ?? draft.accountID
                }
                updateDraftFromFields()
            }
            .onChange(of: draft.accountID) { _, _ in
                if draft.kind == .transfer, draft.toAccountID == draft.accountID {
                    draft.toAccountID = nil
                }
                updateDraftFromFields()
            }
            .onChange(of: draft.toAccountID) { _, _ in
                if draft.kind == .repayment, let account = store.account(id: draft.toAccountID) {
                    amountText = String(format: "%.2f", account.balance)
                    updateDraftFromFields()
                }
            }
            .onChange(of: amountText) { _, _ in updateDraftFromFields() }
            .interactiveDismissDisabled(isSaving)
        }
    }

    private func prepare() {
        guard !didPrepare else { return }
        didPrepare = true
        draft.bookID = store.selectedBookID ?? store.books.first?.id ?? 0
        draft.accountID = store.accounts.first?.id ?? 0
        if draft.kind == .transfer {
            draft.toAccountID = store.accounts.first { $0.id != draft.accountID }?.id
        }
        if draft.kind == .repayment {
            draft.accountID = store.paymentAccounts.first?.id ?? draft.accountID
            draft.toAccountID = presetCreditAccountID ?? store.creditAccounts.first?.id
            if let account = store.account(id: draft.toAccountID) {
                amountText = String(format: "%.2f", account.balance)
            }
        }
        updateDraftFromFields()
    }

    private func updateDraftFromFields() {
        let normalized = amountText.replacingOccurrences(of: ",", with: ".")
        draft.amount = Decimal(string: normalized, locale: Locale(identifier: "en_US_POSIX")) ?? 0
        draft.date = QiansiLocalDate.dayString(entryDate)
        draft.note = note.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func submit() async {
        updateDraftFromFields()
        guard let book else {
            message = "没有可用账本"
            return
        }
        if note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            draft.note = draft.kind == .repayment ? "信用卡还款" : ""
        }
        draft.beginSubmit()
        isSaving = true
        message = nil

        let outcome = await store.submit(
            draft,
            currency: book.currency ?? store.currency(for: draft.accountID),
            isOffline: !model.network.isOnline
        )
        isSaving = false

        switch outcome {
        case .saved:
            model.toast = "已记账"
            dismiss()
        case .queued:
            model.toast = "已离线保存，联网后自动补记"
            dismiss()
        case .unknown:
            draft.markUnknown()
            message = "请求超时，可能已经保存。先核对最近流水，确认没有这笔再重新提交。"
        case .failed(let reason):
            draft.state = .draft
            message = reason
        }
    }

    private func reconcile() async {
        isSaving = true
        let found = await store.reconcile(draft)
        isSaving = false
        if found {
            model.toast = "已找到这笔流水"
            dismiss()
        } else {
            message = "最近流水里没有找到这笔，可能是服务端也没保存。可以确认后重新提交。"
        }
    }
}

private func money(_ value: Double) -> String {
    value.formatted(.number.precision(.fractionLength(2)))
}

private func huozhiTypeTitle(_ type: String) -> String {
    switch type {
    case "expense": "支出"
    case "income": "收入"
    case "transfer": "转账"
    case "refund": "退款"
    case "reimburse": "报销"
    case "adjust": "余额调整"
    default: type
    }
}

private enum HuozhiTransactionTypeOption: String, CaseIterable, Identifiable {
    case all
    case expense
    case income
    case transfer

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: "全部"
        case .expense: "支出"
        case .income: "收入"
        case .transfer: "转账"
        }
    }

    var value: String? {
        self == .all ? nil : rawValue
    }
}

private enum HuozhiDateRangePreset: String, CaseIterable, Identifiable {
    case all
    case thisMonth
    case lastThreeMonths
    case thisYear
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: "全部时间"
        case .thisMonth: "本月"
        case .lastThreeMonths: "近三个月"
        case .thisYear: "今年"
        case .custom: "自定义"
        }
    }

    func range(now: Date = Date()) -> (start: Date, end: Date)? {
        let calendar = Calendar.current
        switch self {
        case .all, .custom:
            return nil
        case .thisMonth:
            guard let start = calendar.date(from: calendar.dateComponents([.year, .month], from: now)) else {
                return nil
            }
            return (start, now)
        case .lastThreeMonths:
            guard let monthStart = calendar.date(from: calendar.dateComponents([.year, .month], from: now)),
                  let start = calendar.date(byAdding: .month, value: -2, to: monthStart) else {
                return nil
            }
            return (start, now)
        case .thisYear:
            guard let start = calendar.date(from: DateComponents(
                year: calendar.component(.year, from: now),
                month: 1,
                day: 1
            )) else {
                return nil
            }
            return (start, now)
        }
    }

    static func infer(start: Date?, end: Date?) -> HuozhiDateRangePreset {
        guard let start, let end else { return .all }
        let calendar = Calendar.current
        for preset in [HuozhiDateRangePreset.thisMonth, .lastThreeMonths, .thisYear] {
            if let range = preset.range(),
               calendar.isDate(start, inSameDayAs: range.start),
               calendar.isDate(end, inSameDayAs: range.end) {
                return preset
            }
        }
        return .custom
    }
}

// MARK: - 编辑单条流水

private struct HuozhiTransactionEditorSheet: View {

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    let store: HuozhiModel
    let original: HuozhiTransaction

    /// 窄屏 sheet 呈现（需要关闭按钮）；双栏右栏传 false——右栏里 dismiss
    /// 会把整个服务页从外层栈 pop 掉，且保存成功后直接回占位。
    var showsDismiss = true

    @State private var amountText: String
    @State private var entryDate: Date
    @State private var categoryID: Int
    @State private var accountID: Int
    @State private var note: String
    @State private var remark: String
    @State private var isSaving = false
    @State private var message: String?

    init(store: HuozhiModel, transaction: HuozhiTransaction, showsDismiss: Bool = true) {
        self.store = store
        self.original = transaction
        self.showsDismiss = showsDismiss
        _amountText = State(initialValue: String(format: "%.2f", transaction.amount))
        _entryDate = State(initialValue: HuozhiDate.date(from: transaction.txDate) ?? Date())
        _categoryID = State(initialValue: transaction.categoryId ?? 0)
        _accountID = State(initialValue: transaction.accountId ?? 0)
        _note = State(initialValue: transaction.description ?? "")
        _remark = State(initialValue: transaction.remark ?? "")
    }

    private var supportsCategory: Bool {
        original.type == "expense" || original.type == "income"
    }

    private var categoryOptions: [HuozhiCategoryOption] {
        var options = original.type == "income" ? store.incomeOptions : store.expenseOptions
        if categoryID > 0, !options.contains(where: { $0.id == categoryID }) {
            options.insert(
                HuozhiCategoryOption(
                    id: categoryID,
                    title: original.categoryName ?? "当前分类",
                    depth: 0
                ),
                at: 0
            )
        }
        return options
    }

    private var accountOptions: [HuozhiAccount] {
        store.editableAccounts
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("类型", value: huozhiTypeTitle(original.type))
                    TextField("金额", text: $amountText)
                        #if os(iOS)
                        .keyboardType(.decimalPad)
                        #endif
                        .zmFont(.title3, monospacedDigit: true)
                    DatePicker("日期", selection: $entryDate, displayedComponents: .date)
                }

                if supportsCategory {
                    Section {
                        Picker("分类", selection: $categoryID) {
                            Text("未分类").tag(0)
                            ForEach(categoryOptions) { option in
                                Text(option.title).tag(option.id)
                            }
                        }
                        Picker("账户", selection: $accountID) {
                            ForEach(accountOptions) { account in
                                Text(account.name).tag(account.id)
                            }
                            if accountID > 0, !accountOptions.contains(where: { $0.id == accountID }) {
                                Text(original.accountName ?? "当前账户").tag(accountID)
                            }
                        }
                    } header: {
                        Text("分类与账户")
                    }
                } else if original.type == "transfer" {
                    Section {
                        LabeledContent("转出账户", value: original.accountName ?? "—")
                        LabeledContent("转入账户", value: original.toAccountName ?? "—")
                    } footer: {
                        Text("转账的账户关系请在网页版调整；这里可以改金额、日期与备注。")
                    }
                }

                Section {
                    TextField("描述", text: $note, axis: .vertical)
                    TextField("补充说明（可选）", text: $remark, axis: .vertical)
                } header: {
                    Text("备注")
                }

                if let message {
                    Section {
                        Text(message)
                            .zmFont(.caption)
                            .foregroundStyle(.red)
                    }
                }

                Section {
                    Button {
                        Task { await save() }
                    } label: {
                        HStack {
                            if isSaving { ProgressView().controlSize(.small) }
                            Text(isSaving ? "正在保存…" : "保存修改")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(isSaving)
                }
            }
            .navigationTitle("编辑流水")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                if showsDismiss {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { dismiss() }
                            .disabled(isSaving)
                    }
                }
            }
            .interactiveDismissDisabled(isSaving)
        }
    }

    private func save() async {
        let normalized = amountText.replacingOccurrences(of: ",", with: ".")
        guard let amount = Decimal(string: normalized, locale: Locale(identifier: "en_US_POSIX")),
              amount > 0 else {
            message = "金额必须大于 0"
            return
        }

        var patch = HuozhiTransactionPatch()
        let newAmount = NSDecimalNumber(decimal: amount).doubleValue
        if abs(newAmount - original.amount) > 0.000_001 {
            patch.amount = newAmount
        }

        let day = HuozhiDate.dayString(entryDate)
        if day != original.day {
            patch.txDate = day
        }

        let trimmedNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedNote != (original.description ?? "") {
            patch.description = trimmedNote
        }

        let trimmedRemark = remark.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedRemark != (original.remark ?? "") {
            patch.remark = trimmedRemark
        }

        if supportsCategory {
            if categoryID != (original.categoryId ?? 0) {
                patch.categoryID = categoryID
            }
            if accountID > 0, accountID != (original.accountId ?? 0) {
                patch.accountID = accountID
            }
        }

        guard patch.hasChanges else {
            if showsDismiss { dismiss() }
            return
        }

        isSaving = true
        message = nil
        if let error = await store.updateTransaction(id: original.id, patch: patch) {
            message = error
            isSaving = false
        } else {
            model.toast = "流水已更新"
            if showsDismiss { dismiss() }
        }
    }
}

// MARK: - 预算编辑

private struct HuozhiBudgetEditorSheet: View {

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    let store: HuozhiModel
    let budget: HuozhiBudget?

    @State private var periodType: String
    @State private var categoryID: Int
    @State private var amountText: String
    @State private var startDate: Date
    @State private var endDate: Date
    @State private var isSaving = false
    @State private var message: String?
    @State private var showDeleteConfirm = false

    init(store: HuozhiModel, budget: HuozhiBudget?) {
        self.store = store
        self.budget = budget

        let calendar = Calendar.current
        let now = Date()
        let monthStart = calendar.date(from: calendar.dateComponents([.year, .month], from: now)) ?? now
        let monthEnd = calendar.date(byAdding: DateComponents(month: 1, day: -1), to: monthStart) ?? now
        let parsedStart = budget?.startDate.flatMap(HuozhiDate.date(from:)) ?? monthStart
        let parsedEnd = budget?.endDate.flatMap(HuozhiDate.date(from:)) ?? monthEnd

        _periodType = State(initialValue: budget?.periodType ?? "monthly")
        _categoryID = State(initialValue: budget?.categoryId ?? 0)
        _amountText = State(initialValue: budget.map { String(format: "%.2f", $0.amount) } ?? "")
        _startDate = State(initialValue: parsedStart)
        _endDate = State(initialValue: parsedEnd)
    }

    private var isEditing: Bool { budget != nil }

    private var categoryOptions: [HuozhiCategoryOption] {
        store.expenseOptions
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("周期", selection: $periodType) {
                        Text("每月").tag("monthly")
                        Text("每年").tag("yearly")
                        Text("自定义").tag("custom")
                    }
                    Picker("分类", selection: $categoryID) {
                        Text("总预算").tag(0)
                        ForEach(categoryOptions) { option in
                            Text(option.title).tag(option.id)
                        }
                    }
                    TextField("金额", text: $amountText)
                        #if os(iOS)
                        .keyboardType(.decimalPad)
                        #endif
                        .zmFont(.title3, monospacedDigit: true)
                } header: {
                    Text("预算范围")
                } footer: {
                    Text("总预算统计全部支出；分类预算只统计所选分类。")
                }

                Section {
                    DatePicker("开始", selection: $startDate, displayedComponents: .date)
                    DatePicker("结束", selection: $endDate, displayedComponents: .date)
                } header: {
                    Text("时间区间")
                } footer: {
                    Text("新建时可按周期自动推导；这里也可以手动调整具体区间。")
                }

                if let message {
                    Section {
                        Text(message)
                            .zmFont(.caption)
                            .foregroundStyle(.red)
                    }
                }

                if isEditing {
                    Section {
                        Button(role: .destructive) {
                            showDeleteConfirm = true
                        } label: {
                            Text("删除预算")
                                .frame(maxWidth: .infinity)
                        }
                        .disabled(isSaving)
                    }
                }
            }
            .navigationTitle(isEditing ? "编辑预算" : "新建预算")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .disabled(isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        Task { await save() }
                    } label: {
                        if isSaving {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("保存")
                        }
                    }
                    .disabled(isSaving)
                }
            }
            .onChange(of: periodType) { old, new in
                guard old != new else { return }
                adjustDates(for: new)
            }
            .confirmationDialog("删除这个预算？", isPresented: $showDeleteConfirm, titleVisibility: .visible) {
                Button("删除", role: .destructive) {
                    Task { await delete() }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("删除后无法恢复，已用金额与历史流水不受影响。")
            }
            .interactiveDismissDisabled(isSaving)
        }
    }

    private func adjustDates(for period: String) {
        let calendar = Calendar.current
        switch period {
        case "monthly":
            let start = calendar.date(from: calendar.dateComponents([.year, .month], from: Date())) ?? Date()
            startDate = start
            endDate = calendar.date(byAdding: DateComponents(month: 1, day: -1), to: start) ?? start
        case "yearly":
            let start = calendar.date(from: DateComponents(
                year: calendar.component(.year, from: Date()),
                month: 1,
                day: 1
            )) ?? Date()
            startDate = start
            endDate = calendar.date(byAdding: DateComponents(year: 1, day: -1), to: start) ?? start
        default:
            break
        }
    }

    private func save() async {
        let normalized = amountText.replacingOccurrences(of: ",", with: ".")
        guard let amount = Decimal(string: normalized, locale: Locale(identifier: "en_US_POSIX")),
              amount > 0 else {
            message = "预算金额必须大于 0"
            return
        }

        isSaving = true
        message = nil
        let error = await store.saveBudget(
            existing: budget,
            periodType: periodType,
            categoryID: categoryID,
            amount: NSDecimalNumber(decimal: amount).doubleValue,
            startDate: startDate,
            endDate: endDate
        )
        isSaving = false
        if let error {
            message = error
        } else {
            model.toast = isEditing ? "预算已更新" : "预算已创建"
            dismiss()
        }
    }

    private func delete() async {
        guard let budget else { return }
        isSaving = true
        message = nil
        let error = await store.deleteBudget(id: budget.id)
        isSaving = false
        if let error {
            message = error
        } else {
            model.toast = "预算已删除"
            dismiss()
        }
    }
}

// MARK: - 流水回收站

private struct HuozhiDeletedTransactionsSheet: View {

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    let store: HuozhiModel

    @State private var recoveringID: Int?
    @State private var message: String?

    var body: some View {
        NavigationStack {
            List {
                if store.isLoadingDeleted && store.deletedTransactions.isEmpty {
                    Section {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("正在加载…")
                                .zmFont(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                } else if let error = store.deletedError {
                    Section {
                        Label("回收站加载失败", systemImage: "exclamationmark.triangle")
                            .zmFont(.caption, weight: .medium)
                            .foregroundStyle(.orange)
                        Text(error)
                            .zmFont(.caption2)
                            .foregroundStyle(.secondary)
                        Button("重试") {
                            Task { await store.loadDeletedTransactions() }
                        }
                    }
                } else if store.deletedTransactions.isEmpty {
                    Section {
                        EmptyStateView(
                            symbol: "trash",
                            title: "回收站是空的",
                            message: "删除流水后会先放到这里，可以随时恢复。"
                        )
                        .listRowBackground(Color.clear)
                    }
                } else {
                    Section {
                        ForEach(store.deletedTransactions) { transaction in
                            deletedRow(transaction)
                        }
                    } footer: {
                        Text("恢复后流水会回到原来的账户与预算统计中。")
                    }
                }

                if let message {
                    Section {
                        Text(message)
                            .zmFont(.caption)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("流水回收站")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .task { await store.loadDeletedTransactions() }
            .refreshable { await store.loadDeletedTransactions() }
        }
    }

    private func deletedRow(_ transaction: HuozhiTransaction) -> some View {
        HStack(spacing: 10) {
            Image(systemName: typeSymbol(transaction.type))
                .zmFont(.footnote, weight: .semibold)
                .foregroundStyle(.secondary)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(transaction.description?.isEmpty == false
                    ? transaction.description!
                    : (transaction.categoryName ?? huozhiTypeTitle(transaction.type)))
                    .zmFont(.subheadline)
                    .lineLimit(1)
                Text("\(transaction.day) · \(transaction.accountName ?? "—")")
                    .zmFont(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            VStack(alignment: .trailing, spacing: 2) {
                Text(money(transaction.amount))
                    .zmFont(.subheadline, monospacedDigit: true)
                Button {
                    Task { await recover(transaction) }
                } label: {
                    if recoveringID == transaction.id {
                        ProgressView().controlSize(.small)
                    } else {
                        Text("恢复")
                            .zmFont(.caption2)
                    }
                }
                .buttonStyle(.borderless)
                .disabled(recoveringID != nil)
            }
        }
        .padding(.vertical, 2)
    }

    private func recover(_ transaction: HuozhiTransaction) async {
        recoveringID = transaction.id
        message = nil
        if let error = await store.recoverTransaction(id: transaction.id) {
            message = error
        } else {
            model.toast = "流水已恢复"
        }
        recoveringID = nil
    }

    private func typeSymbol(_ type: String) -> String {
        switch type {
        case "expense", "reimburse": "arrow.up.right"
        case "income", "refund": "arrow.down.left"
        case "transfer": "arrow.left.arrow.right"
        default: "circle"
        }
    }
}

// MARK: - 收支统计与资产时间线

private enum HuozhiStatisticsRange: String, CaseIterable, Identifiable {
    case thisMonth
    case lastThreeMonths
    case thisYear

    var id: String { rawValue }

    var title: String {
        switch self {
        case .thisMonth: "本月"
        case .lastThreeMonths: "近三月"
        case .thisYear: "今年"
        }
    }

    func dates(now: Date = Date()) -> (start: Date, end: Date) {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        switch self {
        case .thisMonth:
            let start = calendar.date(from: calendar.dateComponents([.year, .month], from: today)) ?? today
            return (start, today)
        case .lastThreeMonths:
            let monthStart = calendar.date(from: calendar.dateComponents([.year, .month], from: today)) ?? today
            let start = calendar.date(byAdding: .month, value: -2, to: monthStart) ?? monthStart
            return (start, today)
        case .thisYear:
            let start = calendar.date(from: DateComponents(
                year: calendar.component(.year, from: today),
                month: 1,
                day: 1
            )) ?? today
            return (start, today)
        }
    }
}

private struct HuozhiStatisticsSheet: View {

    @Environment(\.dismiss) private var dismiss

    let store: HuozhiModel

    @State private var range: HuozhiStatisticsRange = .thisMonth

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("范围", selection: $range) {
                        ForEach(HuozhiStatisticsRange.allCases) { item in
                            Text(item.title).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                if store.isLoadingStatistics && store.statistics == nil {
                    Section {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("正在统计…")
                                .zmFont(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                } else if let error = store.statisticsError {
                    Section {
                        Label("统计加载失败", systemImage: "exclamationmark.triangle")
                            .zmFont(.caption, weight: .medium)
                            .foregroundStyle(.orange)
                        Text(error)
                            .zmFont(.caption2)
                            .foregroundStyle(.secondary)
                        Button("重试") {
                            Task { await load() }
                        }
                        .zmFont(.caption)
                    }
                } else if let stats = store.statistics {
                    summarySection(stats)
                    trendSection(stats)
                    categorySection(stats)
                    assetTimelineSection
                } else {
                    Section {
                        EmptyStateView(
                            symbol: "chart.bar.xaxis",
                            title: "还没有统计数据",
                            message: "记几笔流水后，这里会显示分类占比、每日趋势与资产曲线。"
                        )
                        .listRowBackground(Color.clear)
                    }
                }
            }
            .navigationTitle("收支统计")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .refreshable { await load() }
            .task(id: range) { await load() }
        }
    }

    private func load() async {
        let dates = range.dates()
        await store.loadStatistics(startDate: dates.start, endDate: dates.end)
    }

    private func summarySection(_ stats: HuozhiStatistics) -> some View {
        Section {
            let summary = stats.summary
            HStack(spacing: 14) {
                statisticMetric("收入", value: summary?.totalIncome ?? 0, tint: .green)
                statisticMetric("支出", value: summary?.totalExpense ?? 0, tint: .red)
                statisticMetric("结余", value: summary?.net ?? 0, tint: .primary)
            }
            HStack(spacing: 14) {
                statisticMetric("日均支出", value: summary?.avgDailyExpense ?? 0, tint: .orange)
                statisticMetric("笔数", value: Double(summary?.transactionCount ?? 0), tint: .secondary, isMoney: false)
            }
        } header: {
            Text("汇总")
        } footer: {
            if let range = stats.range, let start = range.start, let end = range.end {
                Text("\(start) 至 \(end) · 共 \(range.days ?? 0) 天")
            }
        }
    }

    private func statisticMetric(
        _ title: String,
        value: Double,
        tint: Color,
        isMoney: Bool = true
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .zmFont(.caption2)
                .foregroundStyle(.secondary)
            Text(isMoney ? money(value) : "\(Int(value))")
                .zmFont(.subheadline, weight: .semibold, monospacedDigit: true)
                .foregroundStyle(tint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func trendSection(_ stats: HuozhiStatistics) -> some View {
        let points = (stats.trend ?? []).filter {
            ($0.expense ?? 0) > 0 || ($0.income ?? 0) > 0
        }
        if points.count >= 2 {
            Section {
                Chart {
                    ForEach(points) { point in
                        BarMark(
                            x: .value("日期", point.date),
                            y: .value("支出", point.expense ?? 0)
                        )
                        .foregroundStyle(Color.red.opacity(0.55))
                    }
                    ForEach(points) { point in
                        LineMark(
                            x: .value("日期", point.date),
                            y: .value("收入", point.income ?? 0)
                        )
                        .foregroundStyle(Color.green)
                    }
                }
                .chartXAxis(.hidden)
                .frame(height: 160)
                .padding(.vertical, 4)

                HStack(spacing: 16) {
                    legendDot(color: .red.opacity(0.55), title: "支出")
                    legendDot(color: .green, title: "收入")
                }
                .zmFont(.caption2)
                .foregroundStyle(.secondary)
            } header: {
                Text("收支趋势")
            }
        }
    }

    @ViewBuilder
    private func categorySection(_ stats: HuozhiStatistics) -> some View {
        let expense = Array((stats.byCategoryExpense ?? []).prefix(8))
        if !expense.isEmpty {
            Section {
                ForEach(expense) { item in
                    rankRow(item, tint: .red)
                }
            } header: {
                Text("支出分类")
            }
        }

        let income = Array((stats.byCategoryIncome ?? []).prefix(5))
        if !income.isEmpty {
            Section {
                ForEach(income) { item in
                    rankRow(item, tint: .green)
                }
            } header: {
                Text("收入分类")
            }
        }
    }

    private func rankRow(_ item: HuozhiStatistics.CategoryRank, tint: Color) -> some View {
        let percent = min(max(item.percent ?? 0, 0), 100)
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(item.name.isEmpty ? "未分类" : item.name)
                    .zmFont(.subheadline)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text(money(item.amount))
                    .zmFont(.subheadline, monospacedDigit: true)
                Text("\(percent.formatted(.number.precision(.fractionLength(0))))%")
                    .zmFont(.caption2, monospacedDigit: true)
                    .foregroundStyle(.secondary)
                    .frame(width: 40, alignment: .trailing)
            }
            ProgressView(value: percent / 100)
                .tint(tint)
            if let count = item.count {
                Text("\(count) 笔")
                    .zmFont(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private var assetTimelineSection: some View {
        let points = store.assetTimeline
        if !points.isEmpty {
            Section {
                Chart {
                    ForEach(points) { point in
                        LineMark(
                            x: .value("月份", point.month),
                            y: .value("资产", point.totalAsset ?? 0),
                            series: .value("类型", "总资产")
                        )
                        .foregroundStyle(by: .value("类型", "总资产"))
                    }
                    ForEach(points) { point in
                        LineMark(
                            x: .value("月份", point.month),
                            y: .value("资产", point.totalDebt ?? 0),
                            series: .value("类型", "总负债")
                        )
                        .foregroundStyle(by: .value("类型", "总负债"))
                    }
                }
                .frame(height: 160)
                .padding(.vertical, 4)

                ForEach(points.reversed()) { point in
                    HStack {
                        Text(point.month)
                            .zmFont(.caption, monospacedDigit: true)
                        Spacer()
                        Text("净 \(money(point.netAsset ?? 0))")
                            .zmFont(.caption, monospacedDigit: true)
                            .foregroundStyle((point.netAsset ?? 0) < 0 ? .red : .secondary)
                    }
                }
            } header: {
                Text("资产时间线")
            }
        }
    }

    private func legendDot(color: Color, title: String) -> some View {
        HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
            Text(title)
        }
    }
}


private struct HuozhiTransactionFilterSheet: View {

    @Environment(\.dismiss) private var dismiss

    let accounts: [HuozhiAccount]
    let expenseOptions: [HuozhiCategoryOption]
    let incomeOptions: [HuozhiCategoryOption]
    let onApply: (HuozhiTransactionFilter) -> Void

    @State private var keyword: String
    @State private var type: String
    @State private var accountID: Int
    @State private var categoryID: Int
    @State private var preset: HuozhiDateRangePreset
    @State private var customStart: Date
    @State private var customEnd: Date

    init(
        accounts: [HuozhiAccount],
        expenseOptions: [HuozhiCategoryOption],
        incomeOptions: [HuozhiCategoryOption],
        initial: HuozhiTransactionFilter,
        onApply: @escaping (HuozhiTransactionFilter) -> Void
    ) {
        self.accounts = accounts
        self.expenseOptions = expenseOptions
        self.incomeOptions = incomeOptions
        self.onApply = onApply
        _keyword = State(initialValue: initial.keyword)
        _type = State(initialValue: initial.type ?? "")
        _accountID = State(initialValue: initial.accountID ?? 0)
        _categoryID = State(initialValue: initial.categoryID ?? 0)
        _preset = State(initialValue: HuozhiDateRangePreset.infer(start: initial.startDate, end: initial.endDate))
        let now = Date()
        _customStart = State(initialValue: initial.startDate
            ?? Calendar.current.date(byAdding: .month, value: -1, to: now)
            ?? now)
        _customEnd = State(initialValue: initial.endDate ?? now)
    }

    private var visibleCategories: [HuozhiCategoryOption] {
        if type == "income" { return incomeOptions }
        if type == "expense" { return expenseOptions }
        return expenseOptions + incomeOptions
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("描述、商户、备注或金额", text: $keyword)
                } header: {
                    Text("关键词")
                }

                Section {
                    Picker("类型", selection: $type) {
                        ForEach(HuozhiTransactionTypeOption.allCases) { option in
                            Text(option.title).tag(option.value ?? "")
                        }
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text("类型")
                }

                Section {
                    Picker("账户", selection: $accountID) {
                        Text("全部账户").tag(0)
                        ForEach(accounts) { account in
                            Text(account.name).tag(account.id)
                        }
                        if accountID > 0, !accounts.contains(where: { $0.id == accountID }) {
                            Text("当前账户").tag(accountID)
                        }
                    }
                    Picker("分类", selection: $categoryID) {
                        Text("全部分类").tag(0)
                        ForEach(visibleCategories) { option in
                            Text(option.title).tag(option.id)
                        }
                    }
                    .disabled(type == "transfer")
                } header: {
                    Text("账户与分类")
                } footer: {
                    if type == "transfer" {
                        Text("转账没有分类，筛选时只看账户与时间。")
                    }
                }

                Section {
                    Picker("范围", selection: $preset) {
                        ForEach(HuozhiDateRangePreset.allCases) { preset in
                            Text(preset.title).tag(preset)
                        }
                    }
                    if preset == .custom {
                        DatePicker("开始", selection: $customStart, displayedComponents: .date)
                        DatePicker("结束", selection: $customEnd, displayedComponents: .date)
                    }
                } header: {
                    Text("时间范围")
                }
            }
            .navigationTitle("筛选流水")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("重置") { reset() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("应用") { apply() }
                }
            }
        }
    }

    private func reset() {
        keyword = ""
        type = ""
        accountID = 0
        categoryID = 0
        preset = .all
    }

    private func apply() {
        var filter = HuozhiTransactionFilter()
        filter.keyword = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        filter.type = type.isEmpty ? nil : type
        filter.accountID = accountID == 0 ? nil : accountID
        filter.categoryID = (type == "transfer" || categoryID == 0) ? nil : categoryID

        if preset == .custom {
            let calendar = Calendar.current
            let start = calendar.startOfDay(for: min(customStart, customEnd))
            let end = calendar.startOfDay(for: max(customStart, customEnd))
            filter.startDate = start
            filter.endDate = end
        } else if let range = preset.range() {
            filter.startDate = range.start
            filter.endDate = range.end
        }

        onApply(filter)
        dismiss()
    }
}
