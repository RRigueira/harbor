import Foundation

struct SlackWorkspace: Codable, Hashable, Identifiable, Sendable {
    var teamId: String
    var name: String
    var id: String { teamId }
}

/// Keychain accounts and non-secret connection settings. Tokens never go in UserDefaults.
enum ChannelSecrets {
    static let grok = KeychainStore.grokAccount
    static let slack = KeychainStore.slackAccount
    static let slackWorkspacesKey = "harbor.slack.workspaces"
    static let legacySlackTeamId = "legacy"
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

    static func slackAccount(teamId: String) -> String {
        "\(slack).\(teamId)"
    }

    static func slackToken(teamId: String) -> String? {
        if teamId == legacySlackTeamId { return token(slack) }
        return token(slackAccount(teamId: teamId))
    }

    static func savedSlackWorkspaces() -> [SlackWorkspace] {
        storedSlackWorkspaces()
    }

    static func slackWorkspaces() -> [SlackWorkspace] {
        var list = storedSlackWorkspaces().filter { slackToken(teamId: $0.teamId) != nil }
        if token(slack) != nil {
            list.append(SlackWorkspace(teamId: legacySlackTeamId, name: "Saved workspace"))
        }
        return list
    }

    static func saveSlackWorkspace(teamId: String, name: String, token: String) {
        save(token, account: slackAccount(teamId: teamId))
        var list = storedSlackWorkspaces().filter { $0.teamId != teamId }
        list.append(SlackWorkspace(teamId: teamId, name: name.isEmpty ? teamId : name))
        persistSlackWorkspaces(list)
    }

    static func removeSlackWorkspace(teamId: String) {
        if teamId == legacySlackTeamId {
            clear(slack)
            return
        }
        clear(slackAccount(teamId: teamId))
        persistSlackWorkspaces(storedSlackWorkspaces().filter { $0.teamId != teamId })
    }

    static func migrateLegacySlackWorkspace() async {
        guard let legacy = token(slack) else { return }
        let result = await SlackIngestor.authenticate(token: legacy)
        guard let auth = result.auth else { return }
        saveSlackWorkspace(teamId: auth.teamId, name: auth.teamName, token: legacy)
        clear(slack)
    }

    private static func storedSlackWorkspaces() -> [SlackWorkspace] {
        guard let data = UserDefaults.standard.data(forKey: slackWorkspacesKey),
              let decoded = try? JSONDecoder().decode([SlackWorkspace].self, from: data)
        else { return [] }
        return decoded
    }

    private static func persistSlackWorkspaces(_ workspaces: [SlackWorkspace]) {
        if workspaces.isEmpty {
            UserDefaults.standard.removeObject(forKey: slackWorkspacesKey)
            return
        }
        if let data = try? JSONEncoder().encode(workspaces) {
            UserDefaults.standard.set(data, forKey: slackWorkspacesKey)
        }
    }
}
