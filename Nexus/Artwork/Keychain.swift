import Foundation
import Security

/// Secrets live in the macOS Keychain, never in the data folder.
enum Keychain {
    static let steamGridDB = "steamgriddb"

    private static func query(_ account: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "local.nexus.app", kSecAttrAccount: account]
    }

    static func read(_ account: String) -> String? {
        var query = query(account)
        query[kSecReturnData] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(decoding: data, as: UTF8.self)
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
