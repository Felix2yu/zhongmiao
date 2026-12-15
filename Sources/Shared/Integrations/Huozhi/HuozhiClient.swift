import Foundation
import ZhongmiaoCore

struct HuozhiClient: Sendable {

    private let http: IntegrationHTTP

    init(baseURL: URL, jwt: String) {
        self.http = IntegrationHTTP(baseURL: baseURL, basePath: "/api", token: jwt)
    }

    func me() async throws -> HuozhiUser {
        try await get("/auth/me")
    }

    func books() async throws -> [HuozhiBook] {
        let data = try await payload("/books")
        if let list = try? JSONDecoder().decode([HuozhiBook].self, from: data) {
            return list
        }
        if let object = try? JSONDecoder().decode([String: [HuozhiBook]].self, from: data) {
            return object["books"] ?? object.values.first ?? []
        }
        throw IntegrationAPIError.decoding("货殖账本列表")
    }

    func accounts(bookID: Int) async throws -> HuozhiAccountsResponse {
        try await get("/accounts", query: [URLQueryItem(name: "book_id", value: String(bookID))])
    }

    func categories(bookID: Int) async throws -> HuozhiCategoryTree {
        try await get("/categories", query: [URLQueryItem(name: "book_id", value: String(bookID))])
    }

    func assets(bookID: Int) async throws -> HuozhiAssetOverview {
        try await get("/statistics/assets", query: [URLQueryItem(name: "book_id", value: String(bookID))])
    }

    func transactions(
        bookID: Int,
        pageSize: Int = 20,
        page: Int = 1,
        filter: HuozhiTransactionFilter = HuozhiTransactionFilter()
    ) async throws -> HuozhiTransactionPage {
        var query: [URLQueryItem] = [
            URLQueryItem(name: "book_id", value: String(bookID)),
            URLQueryItem(name: "page", value: String(page)),
            URLQueryItem(name: "page_size", value: String(pageSize))
        ]
        if !filter.normalizedKeyword.isEmpty {
            query.append(URLQueryItem(name: "keyword", value: filter.normalizedKeyword))
        }
        if let type = filter.type, !type.isEmpty {
            query.append(URLQueryItem(name: "type", value: type))
        }
        if let accountID = filter.accountID {
            query.append(URLQueryItem(name: "account_id", value: String(accountID)))
        }
        if let categoryID = filter.categoryID {
            query.append(URLQueryItem(name: "category_id", value: String(categoryID)))
        }
        if let start = filter.startDate {
            query.append(URLQueryItem(name: "start_date", value: HuozhiDate.dayString(start)))
        }
        if let end = filter.endDate {
            query.append(URLQueryItem(name: "end_date", value: HuozhiDate.dayString(end)))
        }

        let data = try await payload("/transactions", query: query)
        do {
            let raw = try HuozhiDate.decoder.decode(RawTransactionPage.self, from: data)
            return HuozhiTransactionPage(
                grouped: raw.list?.grouped ?? raw.grouped ?? [],
                summary: raw.list?.summary ?? raw.summary,
                page: raw.pagination?.page,
                pageSize: raw.pagination?.pageSize,
                total: raw.pagination?.total
            )
        } catch {
            throw IntegrationAPIError.decoding("货殖流水：\(error.localizedDescription)")
        }
    }

    private struct RawTransactionPage: Decodable {
        struct List: Decodable {
            var grouped: [HuozhiDayGroup]
            var summary: HuozhiPeriodSummary?
        }

        struct Pagination: Decodable {
            var page: Int?
            var pageSize: Int?
            var total: Int?

            enum CodingKeys: String, CodingKey {
                case page, total
                case pageSize = "page_size"
            }
        }

        var list: List?
        var grouped: [HuozhiDayGroup]?
        var summary: HuozhiPeriodSummary?
        var pagination: Pagination?
    }

    /// 局部更新一条流水。未传的字段由服务端保持原值。
    func updateTransaction(id: Int, patch: HuozhiTransactionPatch) async throws -> HuozhiTransaction {
        let body = try JSONEncoder().encode(patch)
        let data = try await http.data("/transactions/\(id)", method: "PUT", body: body)
        let payload = try IntegrationEnvelope.unwrapCode(data)
        do {
            return try HuozhiDate.decoder.decode(HuozhiTransaction.self, from: payload)
        } catch {
            throw IntegrationAPIError.decoding("货殖流水更新：\(error.localizedDescription)")
        }
    }

    func createBudget(_ draft: HuozhiBudgetCreate) async throws -> HuozhiBudget {
        let body = try JSONEncoder().encode(draft)
        let data = try await http.data("/budgets", method: "POST", body: body)
        let payload = try IntegrationEnvelope.unwrapCode(data)
        do {
            return try HuozhiDate.decoder.decode(HuozhiBudget.self, from: payload)
        } catch {
            throw IntegrationAPIError.decoding("货殖新建预算：\(error.localizedDescription)")
        }
    }

    func updateBudget(id: Int, patch: HuozhiBudgetPatch) async throws -> HuozhiBudget {
        let body = try JSONEncoder().encode(patch)
        let data = try await http.data("/budgets/\(id)", method: "PUT", body: body)
        let payload = try IntegrationEnvelope.unwrapCode(data)
        do {
            return try HuozhiDate.decoder.decode(HuozhiBudget.self, from: payload)
        } catch {
            throw IntegrationAPIError.decoding("货殖更新预算：\(error.localizedDescription)")
        }
    }

    func deleteBudget(id: Int) async throws {
        let data = try await http.data("/budgets/\(id)", method: "DELETE")
        _ = try IntegrationEnvelope.unwrapCode(data)
    }

    func deleteTransaction(id: Int) async throws {
        let data = try await http.data("/transactions/\(id)", method: "DELETE")
        _ = try IntegrationEnvelope.unwrapCode(data)
    }

    func recoverTransaction(id: Int) async throws {
        let data = try await http.data("/transactions/\(id)/recover", method: "POST")
        _ = try IntegrationEnvelope.unwrapCode(data)
    }

    /// 回收站：已软删除的流水，按删除时间倒序。
    func deletedTransactions(page: Int = 1, pageSize: Int = 30) async throws -> [HuozhiTransaction] {
        let data = try await payload("/transactions/deleted", query: [
            URLQueryItem(name: "page", value: String(page)),
            URLQueryItem(name: "page_size", value: String(pageSize))
        ])
        if data == Data("null".utf8) { return [] }
        do {
            return try HuozhiDate.decoder.decode([HuozhiTransaction].self, from: data)
        } catch {
            throw IntegrationAPIError.decoding("货殖回收站：\(error.localizedDescription)")
        }
    }

    func creditSummary() async throws -> [HuozhiCreditCard] {
        let data = try await payload("/accounts/credit-summary")
        if let list = try? HuozhiDate.decoder.decode([HuozhiCreditCard].self, from: data) {
            return list
        }
        if let object = try? HuozhiDate.decoder.decode([String: [HuozhiCreditCard]].self, from: data) {
            return object["cards"] ?? object.values.first ?? []
        }
        if data == Data("null".utf8) { return [] }
        throw IntegrationAPIError.decoding("货殖信用卡摘要")
    }

    func budgets(bookID: Int) async throws -> [HuozhiBudget] {
        let data = try await payload("/budgets", query: [URLQueryItem(name: "book_id", value: String(bookID))])
        if data == Data("null".utf8) { return [] }
        do {
            return try HuozhiDate.decoder.decode([HuozhiBudget].self, from: data)
        } catch {
            throw IntegrationAPIError.decoding("货殖预算：\(error.localizedDescription)")
        }
    }

    func createBook(name: String) async throws -> HuozhiBook {
        let body = try JSONSerialization.data(withJSONObject: ["name": name])
        let data = try await http.data("/books", method: "POST", body: body)
        let payload = try IntegrationEnvelope.unwrapCode(data)
        do {
            return try HuozhiDate.decoder.decode(HuozhiBook.self, from: payload)
        } catch {
            throw IntegrationAPIError.decoding("货殖新建账本：\(error.localizedDescription)")
        }
    }

    func create(_ draft: HuozhiDraft, currency: String?) async throws -> HuozhiTransaction {
        let body = try JSONEncoder().encode(
            CreateBody(
                book_id: draft.bookID,
                type: draft.kind.isTransfer ? "transfer" : draft.kind.rawValue,
                amount: NSDecimalNumber(decimal: draft.amount).doubleValue,
                account_id: draft.accountID,
                to_account_id: draft.kind.isTransfer ? draft.toAccountID : nil,
                category_id: draft.kind.isTransfer ? nil : (draft.categoryID > 0 ? draft.categoryID : nil),
                tx_date: draft.date,
                description: draft.note,
                currency: currency,
                include_in_balance: true,
                include_in_budget: true
            )
        )
        let data = try await http.data("/transactions", method: "POST", body: body)
        let payload = try IntegrationEnvelope.unwrapCode(data)
        do {
            return try HuozhiDate.decoder.decode(HuozhiTransaction.self, from: payload)
        } catch {
            throw IntegrationAPIError.decoding("货殖记账响应：\(error.localizedDescription)")
        }
    }

    private struct CreateBody: Encodable {
        let book_id: Int
        let type: String
        let amount: Double
        let account_id: Int
        let to_account_id: Int?
        let category_id: Int?
        let tx_date: String
        let description: String
        let currency: String?
        let include_in_balance: Bool
        let include_in_budget: Bool
    }

    /// 收支统计。`dimension` 传 `all` 时同时返回分类排行与按天趋势。
    func statistics(
        bookID: Int,
        startDate: Date,
        endDate: Date,
        dimension: String = "all"
    ) async throws -> HuozhiStatistics {
        let query: [URLQueryItem] = [
            URLQueryItem(name: "book_id", value: String(bookID)),
            URLQueryItem(name: "start_date", value: HuozhiDate.dayString(startDate)),
            URLQueryItem(name: "end_date", value: HuozhiDate.dayString(endDate)),
            URLQueryItem(name: "dimension", value: dimension)
        ]
        let data = try await payload("/statistics", query: query)
        do {
            return try HuozhiDate.decoder.decode(HuozhiStatistics.self, from: data)
        } catch {
            throw IntegrationAPIError.decoding("货殖统计：\(error.localizedDescription)")
        }
    }

    /// 资产负债曲线，按月份倒推。
    func assetTimeline(months: Int = 6) async throws -> [HuozhiAssetTimelinePoint] {
        let data = try await payload("/statistics/assets/timeline", query: [
            URLQueryItem(name: "months", value: String(months))
        ])
        if data == Data("null".utf8) { return [] }
        do {
            return try HuozhiDate.decoder.decode([HuozhiAssetTimelinePoint].self, from: data)
        } catch {
            throw IntegrationAPIError.decoding("货殖资产时间线：\(error.localizedDescription)")
        }
    }

    private func get<T: Decodable>(
        _ path: String,
        query: [URLQueryItem] = []
    ) async throws -> T {
        let data = try await payload(path, query: query)
        do {
            return try HuozhiDate.decoder.decode(T.self, from: data)
        } catch {
            throw IntegrationAPIError.decoding("货殖 \(path)：\(error.localizedDescription)")
        }
    }

    private func payload(
        _ path: String,
        query: [URLQueryItem] = []
    ) async throws -> Data {
        let data = try await http.data(path, query: query)
        return try IntegrationEnvelope.unwrapCode(data)
    }
}
