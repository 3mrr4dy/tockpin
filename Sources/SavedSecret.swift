import Foundation
import Security

/// A generic password in the login keychain. Builds signed ad hoc change identity with every update, so macOS
/// asks before a new build may read, change or delete what an older one saved. Only an `interactive` read shows that
/// question; anything else fails instead. So a new value always goes under a new account name.
enum SavedSecret {
    private static func query(_ service: String, _ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    /// A dialog would stop the whole app, timers included, until it's answered. The login keychain ignores
    /// LAContext.interactionNotAllowed and obeys only this older, deprecated switch.
    private static func withoutDialogs<Result>(_ work: () throws -> Result) rethrows -> Result {
        SecKeychainSetUserInteractionAllowed(false)
        defer { SecKeychainSetUserInteractionAllowed(true) }
        return try work()
    }

    static func read(service: String, account: String, interactive: Bool) throws -> Data? {
        var query = query(service, account)
        query[kSecReturnData as String] = true
        var item: CFTypeRef?
        let result = interactive ? SecItemCopyMatching(query as CFDictionary, &item)
            : withoutDialogs { SecItemCopyMatching(query as CFDictionary, &item) }
        if result == errSecItemNotFound { return nil }
        guard result == errSecSuccess, let data = item as? Data else { throw URLError(.userAuthenticationRequired) }
        return data
    }

    static func add(_ data: Data, service: String, account: String) throws {
        var item = query(service, account)
        item[kSecValueData as String] = data
        guard withoutDialogs({ SecItemAdd(item as CFDictionary, nil) }) == errSecSuccess else { throw URLError(.cannotCreateFile) }
    }

    static func delete(service: String, account: String) -> Bool {
        let result = withoutDialogs { SecItemDelete(query(service, account) as CFDictionary) }
        return result == errSecSuccess || result == errSecItemNotFound
    }
}
