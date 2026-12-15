import Foundation
import Security

/// Secrets live in the macOS Keychain, never in the data folder.
enum Keychain {
    static let steamGridDB = "steamgriddb"

    /// What the app was called before it was Orbit.
    private static let formerService = "local.nexus.app"

    private static func query(_ account: String, service: String = "local.orbit.app") -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account]
    }

    private static func stored(_ account: String, service: String) -> String? {
        var query = query(account, service: service)
        query[kSecReturnData] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    static func read(_ account: String) -> String? {
        if let value = stored(account, service: "local.orbit.app") { return value }
        // A key saved under the old name moves across the first time it is read.
        guard let old = stored(account, service: formerService), write(old, account: account) else { return nil }
        SecItemDelete(query(account, service: formerService) as CFDictionary)
        return old
    }

    /// An empty value removes the item.
    @discardableResult
    static func write(_ value: String, account: String) -> Bool {
        SecItemDelete(query(account) as CFDictionary)
        guard !value.isEmpty else { return true }
        var item = query(account)
        item[kSecValueData] = Data(value.utf8)
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }
}
