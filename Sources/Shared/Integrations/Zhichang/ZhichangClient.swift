import Foundation
import ZhongmiaoCore

/// 知常 `/api` 只读客户端。可选 Bearer 令牌（ZHICHANG_TOKEN）。
struct ZhichangClient: Sendable {

    private let http: IntegrationHTTP

    init(baseURL: URL, token: String?) {
        self.http = IntegrationHTTP(baseURL: baseURL, basePath: "/api", token: token)
    }

    func metrics() async throws -> ZhichangMetricsResponse {
        try await decode(ZhichangMetricsResponse.self, "/metrics", label: "指标字典")
    }

    func summary(date: String? = nil) async throws -> ZhichangSummaryResponse {
        var query: [URLQueryItem] = []
        if let date {
            query.append(URLQueryItem(name: "date", value: date))
        }
        return try await decode(ZhichangSummaryResponse.self, "/summary", query: query, label: "今日概览")
    }

    func daily(metrics: [String], from: String, to: String) async throws -> ZhichangDailyResponse {
        var query = [
            URLQueryItem(name: "from", value: from),
            URLQueryItem(name: "to", value: to),
        ]
        if !metrics.isEmpty {
            query.append(URLQueryItem(name: "metrics", value: metrics.joined(separator: ",")))
        }
        return try await decode(ZhichangDailyResponse.self, "/daily", query: query, label: "指标趋势")
    }

    func sleep(from: String, to: String) async throws -> ZhichangSleepResponse {
        let query = [
            URLQueryItem(name: "from", value: from),
            URLQueryItem(name: "to", value: to),
        ]
        return try await decode(ZhichangSleepResponse.self, "/sleep", query: query, label: "睡眠记录")
    }

    func workouts(from: String, to: String) async throws -> ZhichangWorkoutResponse {
        let query = [
            URLQueryItem(name: "from", value: from),
            URLQueryItem(name: "to", value: to),
        ]
        return try await decode(ZhichangWorkoutResponse.self, "/workouts", query: query, label: "运动记录")
    }

    func sources() async throws -> ZhichangSourcesResponse {
        try await decode(ZhichangSourcesResponse.self, "/sources", label: "数据来源")
    }

    func syncStatus(days: Int = 30) async throws -> ZhichangSyncStatus {
        try await decode(
            ZhichangSyncStatus.self,
            "/sync/status",
            query: [URLQueryItem(name: "days", value: String(days))],
            label: "同步状态"
        )
    }

    func baseline(date: String? = nil) async throws -> ZhichangBaselineResponse {
        var query: [URLQueryItem] = []
        if let date {
            query.append(URLQueryItem(name: "date", value: date))
        }
        return try await decode(ZhichangBaselineResponse.self, "/baseline", query: query, label: "指标基线")
    }

    func coverage(date: String? = nil, days: Int = 30) async throws -> ZhichangCoverageResponse {
        var query = [URLQueryItem(name: "days", value: String(days))]
        if let date {
            query.append(URLQueryItem(name: "date", value: date))
        }
        return try await decode(ZhichangCoverageResponse.self, "/coverage", query: query, label: "数据覆盖")
    }

    func ecg(from: String? = nil, to: String? = nil) async throws -> ZhichangECGResponse {
        var query: [URLQueryItem] = []
        if let from {
            query.append(URLQueryItem(name: "from", value: from))
        }
        if let to {
            query.append(URLQueryItem(name: "to", value: to))
        }
        return try await decode(ZhichangECGResponse.self, "/ecg", query: query, label: "心电记录")
    }

    func sleepStages(date: String) async throws -> ZhichangSleepStagesResponse {
        try await decode(
            ZhichangSleepStagesResponse.self,
            "/sleep/stages",
            query: [URLQueryItem(name: "date", value: date)],
            label: "睡眠分期"
        )
    }

    func nightMetrics(from: String, to: String) async throws -> ZhichangNightMetricsResponse {
        let query = [
            URLQueryItem(name: "from", value: from),
            URLQueryItem(name: "to", value: to),
        ]
        return try await decode(
            ZhichangNightMetricsResponse.self, "/sleep/night-metrics", query: query, label: "夜间生理指标")
    }

    func workoutSeries(id: Int64) async throws -> ZhichangWorkoutSeries {
        try await decode(
            ZhichangWorkoutSeries.self,
            "/workouts/series",
            query: [URLQueryItem(name: "id", value: String(id))],
            label: "运动心率曲线"
        )
    }

    private func decode<T: Decodable>(
        _ type: T.Type,
        _ path: String,
        query: [URLQueryItem] = [],
        label: String
    ) async throws -> T {
        let data = try await http.data(path, query: query)
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw IntegrationAPIError.decoding("知常\(label)：\(error.localizedDescription)")
        }
    }
}

struct ZhichangMetricsResponse: Codable, Sendable {
    let timezone: String
    let metrics: [ZhichangMetric]
}

struct ZhichangSummaryResponse: Codable, Sendable {
    let date: String
    let today: String
    let timezone: String
    let items: [ZhichangSummaryItem]
}

struct ZhichangDailyResponse: Codable, Sendable {
    let from: String
    let to: String
    let metrics: [String]
    let timezone: String
    let series: [String: [ZhichangDailyPoint]]
}

struct ZhichangSleepResponse: Codable, Sendable {
    let from: String
    let to: String
    let rows: [ZhichangSleepRow]
}

struct ZhichangWorkoutResponse: Codable, Sendable {
    let from: String
    let to: String
    let rows: [ZhichangWorkoutRow]
}

struct ZhichangSourcesResponse: Codable, Sendable {
    let sources: [ZhichangSource]
}
