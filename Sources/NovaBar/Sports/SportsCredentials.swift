import Foundation
import Security

/// 两个平台的账号和登录态。
///
/// 密码和 token 都只存本机钥匙串，不落 UserDefaults ——
/// 写进 plist 等于明文躺在磁盘上。邮箱也放钥匙串，和密码成对管理。
enum SportsCredentials {
    private static let service = "app.novabar.sports"

    enum Key: String {
        case myWhooshEmail = "mywhoosh-email"
        case myWhooshPassword = "mywhoosh-password"
        case myWhooshSession = "mywhoosh-session"
        case corosEmail = "coros-email"
        case corosPassword = "coros-password"
        case corosSession = "coros-session"
        case corosCookie = "coros-cookie"
    }

    static func emailKey(for kind: SportsAccountKind) -> Key {
        switch kind {
        case .myWhoosh: return .myWhooshEmail
        case .coros: return .corosEmail
        }
    }

    static func passwordKey(for kind: SportsAccountKind) -> Key {
        switch kind {
        case .myWhoosh: return .myWhooshPassword
        case .coros: return .corosPassword
        }
    }

    static func sessionKey(for kind: SportsAccountKind) -> Key {
        switch kind {
        case .myWhoosh: return .myWhooshSession
        case .coros: return .corosSession
        }
    }

    // MARK: - 账号

    static func saveAccount(email: String, password: String, for kind: SportsAccountKind) {
        save(email, for: emailKey(for: kind))
        save(password, for: passwordKey(for: kind))
    }

    static func loadEmail(_ kind: SportsAccountKind) -> String? {
        load(emailKey(for: kind))
    }

    static func loadPassword(_ kind: SportsAccountKind) -> String? {
        load(passwordKey(for: kind))
    }

    /// 网页登录后只存登录态，不存密码 —— 有没有登录态就是有没有连接
    static func hasAccount(_ kind: SportsAccountKind) -> Bool {
        switch kind {
        case .myWhoosh: return loadMyWhooshSession() != nil
        case .coros: return loadCorosSession() != nil
        }
    }

    // MARK: - 登录态

    static func saveMyWhooshSession(_ session: MyWhooshSession) {
        guard let data = try? JSONEncoder().encode(session),
              let text = String(data: data, encoding: .utf8)
        else { return }
        save(text, for: .myWhooshSession)
    }

    static func loadMyWhooshSession() -> MyWhooshSession? {
        guard let text = load(.myWhooshSession),
              let data = text.data(using: .utf8)
        else { return nil }
        return try? JSONDecoder().decode(MyWhooshSession.self, from: data)
    }

    static func saveCorosSession(_ session: CorosSession) {
        guard let data = try? JSONEncoder().encode(session),
              let text = String(data: data, encoding: .utf8)
        else { return }
        save(text, for: .corosSession)
    }

    static func loadCorosSession() -> CorosSession? {
        guard let text = load(.corosSession),
              let data = text.data(using: .utf8),
              var session = try? JSONDecoder().decode(CorosSession.self, from: data)
        else { return nil }
        // 早期版本只把 Cookie 存在单独的 key 里，读出来时补进会话
        if session.cookie.isEmpty, let cookie = load(.corosCookie) {
            session.cookie = cookie
        }
        return session
    }

    static func clearSession(_ kind: SportsAccountKind) {
        delete(sessionKey(for: kind))
    }

    // MARK: - 钥匙串读写

    static func save(_ value: String, for key: Key) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        delete(key)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key.rawValue,
            kSecValueData as String: data,
        ]
        SecItemAdd(query as CFDictionary, nil)
    }

    static func load(_ key: Key) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key.rawValue,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let text = String(data: data, encoding: .utf8),
              !text.isEmpty
        else { return nil }
        return text
    }

    static func delete(_ key: Key) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key.rawValue,
        ]
        SecItemDelete(query as CFDictionary)
    }

    /// 断开连接：账号、密码、登录态一起清掉。
    static func delete(for kind: SportsAccountKind) {
        delete(emailKey(for: kind))
        delete(passwordKey(for: kind))
        delete(sessionKey(for: kind))
        if kind == .coros { delete(.corosCookie) }
    }
}
