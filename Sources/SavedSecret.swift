import Foundation
import LocalAuthentication
import Security

/// A generic password in the login keychain. Builds signed ad hoc change identity with every update, so macOS
/// asks before a new build may read what an older one saved. Without `interactive` that question is an error, never a dialog.
enum SavedSecret {
    private static func query(_ service: String, _ account: String, interactive: Bool) -> [String: Any] {
        let context = LAContext()
        context.interactionNotAllowed = !interactive
        return [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                kSecAttrAccount as String: account, kSecUseAuthenticationContext as String: context]
    }

    static func read(service: String, account: String, interactive: Bool) throws -> Data? {
        var query = query(service, account, interactive: interactive)
        query[kSecReturnData as String] = true
        var item: CFTypeRef?
        let result = SecItemCopyMatching(query as CFDictionary, &item)
        if result == errSecItemNotFound { return nil }
        guard result == errSecSuccess, let data = item as? Data else { throw URLError(.userAuthenticationRequired) }
        return data
    }

    static func add(_ data: Data, service: String, account: String) throws {
        var item = query(service, account, interactive: false)
        item[kSecValueData as String] = data
        guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw URLError(.cannotCreateFile) }
    }

    static func delete(service: String, account: String) -> Bool {
        [errSecSuccess, errSecItemNotFound].contains(SecItemDelete(query(service, account, interactive: false) as CFDictionary))
    }

    /// Saves again after an interactive read, so this build owns the item and the next launch needn't ask.
    static func replace(_ data: Data, service: String, account: String) throws {
        _ = delete(service: service, account: account)
        try add(data, service: service, account: account)
    }
}
