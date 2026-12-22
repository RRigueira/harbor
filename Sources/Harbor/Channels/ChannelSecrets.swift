import Foundation

/// Keychain accounts and non-secret connection settings. Tokens never go in UserDefaults.
enum ChannelSecrets {
    static let grok = KeychainStore.grokAccount
    static let slack = KeychainStore.slackAccount
    static let teamsAccess = KeychainStore.teamsAccount
    static let teamsRefresh = "com.ruirigueira.harbor.teams.refresh"
    static let gmailAccess = "com.ruirigueira.harbor.gmail"
    static let gmailRefresh = "com.ruirigueira.harbor.gmail.refresh"

    static let gmailClientIdKey = "harbor.gmail.clientId"
    static let microsoftClientIdKey = "harbor.microsoft.clientId"
    static let grokSendAllKey = "harbor.grok.sendAll"
    static let grokBaseURLKey = "harbor.grok.baseURL"

    static var gmailClientId: String {
        get { UserDefaults.standard.string(forKey: gmailClientIdKey) ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: gmailClientIdKey) }
    }

    static var microsoftClientId: String {
        get { UserDefaults.standard.string(forKey: microsoftClientIdKey) ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: microsoftClientIdKey) }
    }

    static var grokSendAll: Bool {
        get { UserDefaults.standard.bool(forKey: grokSendAllKey) }
        set { UserDefaults.standard.set(newValue, forKey: grokSendAllKey) }
    }

    /// Plan default is api.grok.com. Docs also mention api.x.ai; the user may switch the host.
    static var grokBaseURL: String {
        get {
            let stored = UserDefaults.standard.string(forKey: grokBaseURLKey) ?? ""
            return stored.isEmpty ? "https://api.grok.com/v1" : stored
        }
        set { UserDefaults.standard.set(newValue, forKey: grokBaseURLKey) }
    }

    static func token(_ account: String) -> String? {
        let value = KeychainStore.get(account: account)?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value, !value.isEmpty else { return nil }
        return value
    }

    static func save(_ value: String, account: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            KeychainStore.delete(account: account)
        } else {
            KeychainStore.set(trimmed, account: account)
        }
    }

    static func clear(_ account: String) {
        KeychainStore.delete(account: account)
    }
}
