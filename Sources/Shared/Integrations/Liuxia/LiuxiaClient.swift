import Foundation
import ZhongmiaoCore

struct LiuxiaClient: Sendable {

    private let http: IntegrationHTTP

    init(baseURL: URL) {
        self.http = IntegrationHTTP(baseURL: baseURL, basePath: "/api")
    }

    func today(city: String? = nil) async throws -> LiuxiaToday {
        var query: [URLQueryItem] = []
        if let city, !city.isEmpty {
            query.append(URLQueryItem(name: "city", value: city))
        }
        let data = try await http.data("/today", query: query)
        do {
            return try JSONDecoder().decode(LiuxiaToday.self, from: data)
        } catch {
            throw IntegrationAPIError.decoding("流霞今明预报：\(error.localizedDescription)")
        }
    }

    func cities() async throws -> [String] {
        let data = try await http.data("/cities")
        do {
            return try JSONDecoder().decode([String].self, from: data)
        } catch {
            throw IntegrationAPIError.decoding("流霞城市：\(error.localizedDescription)")
        }
    }

    /// 历史归档查询；日期格式 yyyy-MM-dd，eventType 为 nil / "morning" / "evening"。
    func archiveRecords(
        city: String? = nil,
        eventType: String? = nil,
        start: String = "",
        end: String = ""
    ) async throws -> [LiuxiaArchiveRecord] {
        let data = try await http.data(
            "/data",
            query: archiveQuery(city: city, eventType: eventType, start: start, end: end),
            timeout: 30
        )
        do {
            return try JSONDecoder().decode([LiuxiaArchiveRecord].self, from: data)
        } catch {
            throw IntegrationAPIError.decoding("流霞历史归档：\(error.localizedDescription)")
        }
    }

    func statistics(
        city: String? = nil,
        eventType: String? = nil,
        start: String = "",
        end: String = ""
    ) async throws -> LiuxiaStatistics {
        let data = try await http.data(
            "/statistics",
            query: archiveQuery(city: city, eventType: eventType, start: start, end: end),
            timeout: 30
        )
        do {
            return try JSONDecoder().decode(LiuxiaStatistics.self, from: data)
        } catch {
            throw IntegrationAPIError.decoding("流霞统计：\(error.localizedDescription)")
        }
    }

    func cityComparison(
        eventType: String? = nil,
        start: String = "",
        end: String = ""
    ) async throws -> [LiuxiaCityComparison] {
        let data = try await http.data(
            "/city-comparison",
            query: archiveQuery(city: nil, eventType: eventType, start: start, end: end),
            timeout: 30
        )
        do {
            return try JSONDecoder().decode([LiuxiaCityComparison].self, from: data)
        } catch {
            throw IntegrationAPIError.decoding("流霞城市对比：\(error.localizedDescription)")
        }
    }

    func exportData(
        format: String,
        city: String? = nil,
        eventType: String? = nil,
        start: String = "",
        end: String = ""
    ) async throws -> Data {
        var query = archiveQuery(city: city, eventType: eventType, start: start, end: end)
        query.append(URLQueryItem(name: "format", value: format))
        return try await http.data("/export", query: query, timeout: 60)
    }

    private func archiveQuery(
        city: String?,
        eventType: String?,
        start: String,
        end: String
    ) -> [URLQueryItem] {
        var query = [
            URLQueryItem(name: "start", value: start),
            URLQueryItem(name: "end", value: end)
        ]
        if let city, !city.isEmpty { query.append(URLQueryItem(name: "city", value: city)) }
        if let eventType, !eventType.isEmpty { query.append(URLQueryItem(name: "event_type", value: eventType)) }
        return query
    }

    /// 区间内质量最高的场次。用来找「即将到来的优质朝霞晚霞」。
    func rankings(
        city: String? = nil,
        eventType: LiuxiaEvent.Kind? = nil,
        start: String,
        end: String
    ) async throws -> LiuxiaRankings {
        var query = [
            URLQueryItem(name: "start", value: start),
            URLQueryItem(name: "end", value: end)
        ]
        if let city, !city.isEmpty {
            query.append(URLQueryItem(name: "city", value: city))
        }
        if let eventType {
            query.append(URLQueryItem(name: "event_type", value: eventType.rawValue))
        }
        let data = try await http.data("/rankings", query: query)
        do {
            return try JSONDecoder().decode(LiuxiaRankings.self, from: data)
        } catch {
            throw IntegrationAPIError.decoding("流霞排行：\(error.localizedDescription)")
        }
    }
}
