import Foundation

/// 一个应用的原生凭据。整包作为 JSON 存进 Keychain，不落 UserDefaults。
struct IntegrationCredential: Codable, Hashable, Sendable {

    /// 共享 Token / API Key（牵丝、幕间、慎始、蜂巢、传言）。
    var token: String?
    var username: String?
    var password: String?
    /// 登录换来的 JWT（货殖、吾身）。
    var jwt: String?
    /// 会话 Cookie 的值（不含 Cookie 名）。默认 Cookie 名为 `session`（月汐）。
    var sessionCookie: String?
    /// 会话 Cookie 名；为空时按 `session` 处理（司寤为 `siwu_session`）。
    var sessionCookieName: String?
    var expiresAt: Date?
    var updatedAt: Date?

    init(
        token: String? = nil,
        username: String? = nil,
        password: String? = nil,
        jwt: String? = nil,
        sessionCookie: String? = nil,
        sessionCookieName: String? = nil,
        expiresAt: Date? = nil,
        updatedAt: Date? = nil
    ) {
        self.token = token
        self.username = username
        self.password = password
        self.jwt = jwt
        self.sessionCookie = sessionCookie
        self.sessionCookieName = sessionCookieName
        self.expiresAt = expiresAt
        self.updatedAt = updatedAt
    }

    /// 没有任何可用于鉴权的凭据。
    ///
    /// 登录型应用（货殖、吾身、月汐）在拿到 JWT / Cookie 之前只有账号密码，
    /// 这同样是「已配置」——否则开机时的静默重登会被跳过，界面还会误报「未配置」。
    var isEmpty: Bool {
        let hasSecret = [token, jwt, sessionCookie].contains { value in
            !(value ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        if hasSecret { return false }
        // 口令型登录（例如司寤）只需要密码；账号密码型仍要求两者齐全才算已配置。
        return (password ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var bearer: String {
        (jwt ?? token ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var cookieHeader: String? {
        guard let sessionCookie, !sessionCookie.isEmpty else { return nil }
        return "\(sessionCookieName ?? "session")=\(sessionCookie)"
    }

    var isExpired: Bool {
        guard let expiresAt else { return false }
        return expiresAt <= .now
    }
}
