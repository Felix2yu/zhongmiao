import Foundation
import ZhongmiaoCore

/// 飞檄 `/api/v3` 客户端。`FEIXI_TOKEN` 配置后通过 Bearer 访问。
struct FeixiClient: Sendable {

    private let http: IntegrationHTTP

    init(baseURL: URL, token: String?) {
        self.http = IntegrationHTTP(baseURL: baseURL, basePath: "/api/v3", token: token)
    }

    func checks() async throws -> [FeixiCheck] {
        let data = try await http.data("/checks/")
        do {
            return try JSONDecoder().decode(FeixiCheckList.self, from: data).checks
        } catch {
            throw IntegrationAPIError.decoding("飞檄检查项：\(error.localizedDescription)")
        }
    }

    func pause(uuid: String) async throws -> FeixiCheck {
        let data = try await http.data("/checks/\(uuid)/pause", method: "POST")
        do {
            return try JSONDecoder().decode(FeixiCheck.self, from: data)
        } catch {
            throw IntegrationAPIError.decoding("飞檄暂停：\(error.localizedDescription)")
        }
    }

    func resume(uuid: String) async throws -> FeixiCheck {
        let data = try await http.data("/checks/\(uuid)/resume", method: "POST")
        do {
            return try JSONDecoder().decode(FeixiCheck.self, from: data)
        } catch {
            throw IntegrationAPIError.decoding("飞檄恢复：\(error.localizedDescription)")
        }
    }

    func pings(uuid: String) async throws -> [FeixiPing] {
        let data = try await http.data("/checks/\(uuid)/pings/")
        do {
            return try JSONDecoder().decode(FeixiPingList.self, from: data).pings
        } catch {
            throw IntegrationAPIError.decoding("飞檄心跳记录：\(error.localizedDescription)")
        }
    }

    func flips(uuid: String, seconds: Int = 7 * 24 * 3600) async throws -> [FeixiFlip] {
        let data = try await http.data(
            "/checks/\(uuid)/flips/",
            query: [URLQueryItem(name: "seconds", value: String(seconds))]
        )
        do {
            return try JSONDecoder().decode(FeixiFlipList.self, from: data).flips
        } catch {
            throw IntegrationAPIError.decoding("飞檄状态翻转：\(error.localizedDescription)")
        }
    }
}
