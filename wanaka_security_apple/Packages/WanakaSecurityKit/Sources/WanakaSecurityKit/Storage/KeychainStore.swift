import Foundation
import Security

public struct SavedSession: Codable, Sendable, Equatable {
    public let token: String
    public let username: String
    public let serverURL: String

    public init(token: String, username: String, serverURL: String) {
        self.token = token
        self.username = username
        self.serverURL = serverURL
    }
}

public protocol SessionStoreProtocol: Sendable {
    func loadSession() -> SavedSession?
    func saveSession(_ session: SavedSession)
    func clearSession()
    func loadLastServerURL() -> String
    func saveLastServerURL(_ url: String)
}

public final class KeychainSessionStore: SessionStoreProtocol, Sendable {
    private let service = "com.mtirao.wanakasecurity"
    private let account = "auth_session_v1"
    private let serverURLKey = "wanaka_security_server_url_v1"

    public init() {}

    public func loadSession() -> SavedSession? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else {
            return nil
        }
        return try? JSONDecoder().decode(SavedSession.self, from: data)
    }

    public func saveSession(_ session: SavedSession) {
        saveLastServerURL(session.serverURL)
        guard let data = try? JSONEncoder().encode(session) else { return }

        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(baseQuery as CFDictionary)

        var addQuery = baseQuery
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(addQuery as CFDictionary, nil)
    }

    public func clearSession() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }

    public func loadLastServerURL() -> String {
        UserDefaults.standard.string(forKey: serverURLKey) ?? "http://wanaka.local:8000"
    }

    public func saveLastServerURL(_ url: String) {
        UserDefaults.standard.set(url, forKey: serverURLKey)
    }
}
