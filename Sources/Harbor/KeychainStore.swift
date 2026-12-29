import Foundation
import Security

enum KeychainStore {
    static let grokAccount = "com.ruirigueira.harbor.grok"
    static let slackAccount = "com.ruirigueira.harbor.slack"
    static let teamsAccount = "com.ruirigueira.harbor.teams"

    /// Returns false when the value was not stored; an earlier value stays.
    @discardableResult
    static func set(_ value: String, account: String) -> Bool {
        let match: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "Harbor",
            kSecAttrAccount as String: account,
        ]
        let data: [String: Any] = [kSecValueData as String: Data(value.utf8)]
        var status = SecItemUpdate(match as CFDictionary, data as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(match.merging(data) { _, new in new } as CFDictionary, nil)
        }
        return status == errSecSuccess
    }

    static func get(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "Harbor",
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func delete(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "Harbor",
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }
}
