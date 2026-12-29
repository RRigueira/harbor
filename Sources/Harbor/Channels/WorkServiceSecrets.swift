import Foundation

struct JiraCloudSite: Codable, Hashable, Identifiable, Sendable {
    var url: String
    var cloudId: String
    var name: String
    var id: String { url }
}

struct JiraCloudAccount: Codable, Hashable, Identifiable, Sendable {
    var id: String
    var email: String
    var displayName: String
    var sites: [JiraCloudSite]
}

struct JiraDataCenterInstance: Codable, Hashable, Identifiable, Sendable {
    var id: String
    var host: String
    var displayName: String
}

struct TrelloAccount: Codable, Hashable, Identifiable, Sendable {
    var id: String
    var name: String
    var username: String
    var workspaces: [String]
    var boards: [String]
}

struct MiroTeam: Codable, Hashable, Identifiable, Sendable {
    var teamId: String
    var name: String
    var userName: String
    var id: String { teamId }
}

struct TrelloCredential: Codable, Sendable {
    var key: String
    var token: String
}

/// Non-secret labels live in UserDefaults. Tokens, API keys, and PATs stay in Keychain.
enum WorkServiceSecrets {
    static let jiraCloudKey = "harbor.jira.cloud.accounts"
    static let jiraDataCenterKey = "harbor.jira.datacenter.instances"
    static let trelloKey = "harbor.trello.accounts"
    static let miroKey = "harbor.miro.teams"

    static func jiraCloudTokenAccount(_ id: String) -> String {
        "com.ruirigueira.harbor.jira.cloud.\(id)"
    }

    static func jiraDataCenterTokenAccount(_ id: String) -> String {
        "com.ruirigueira.harbor.jira.dc.\(id)"
    }

    static func trelloAccount(_ id: String) -> String {
        "com.ruirigueira.harbor.trello.\(id)"
    }

    static func miroAccount(_ teamId: String) -> String {
        "com.ruirigueira.harbor.miro.\(teamId)"
    }

    static func jiraCloudAccounts() -> [JiraCloudAccount] {
        load([JiraCloudAccount].self, key: jiraCloudKey).filter {
            ChannelSecrets.token(jiraCloudTokenAccount($0.id)) != nil
        }
    }

    static func jiraCloudToken(id: String) -> String? {
        ChannelSecrets.token(jiraCloudTokenAccount(id))
    }

    static func saveJiraCloudAccount(_ account: JiraCloudAccount, token: String) {
        ChannelSecrets.save(token, account: jiraCloudTokenAccount(account.id))
        var list = load([JiraCloudAccount].self, key: jiraCloudKey).filter { $0.id != account.id }
        list.append(account)
        persist(list, key: jiraCloudKey)
    }

    static func removeJiraCloudAccount(id: String) {
        ChannelSecrets.clear(jiraCloudTokenAccount(id))
        persist(load([JiraCloudAccount].self, key: jiraCloudKey).filter { $0.id != id }, key: jiraCloudKey)
    }

    static func jiraDataCenterInstances() -> [JiraDataCenterInstance] {
        load([JiraDataCenterInstance].self, key: jiraDataCenterKey).filter {
            ChannelSecrets.token(jiraDataCenterTokenAccount($0.id)) != nil
        }
    }

    static func jiraDataCenterToken(id: String) -> String? {
        ChannelSecrets.token(jiraDataCenterTokenAccount(id))
    }

    static func saveJiraDataCenter(_ instance: JiraDataCenterInstance, token: String) {
        ChannelSecrets.save(token, account: jiraDataCenterTokenAccount(instance.id))
        var list = load([JiraDataCenterInstance].self, key: jiraDataCenterKey).filter { $0.id != instance.id }
        list.append(instance)
        persist(list, key: jiraDataCenterKey)
    }

    static func removeJiraDataCenter(id: String) {
        ChannelSecrets.clear(jiraDataCenterTokenAccount(id))
        persist(load([JiraDataCenterInstance].self, key: jiraDataCenterKey).filter { $0.id != id }, key: jiraDataCenterKey)
    }

    static func trelloAccounts() -> [TrelloAccount] {
        load([TrelloAccount].self, key: trelloKey).filter { trelloCredential(id: $0.id) != nil }
    }

    static func trelloCredential(id: String) -> TrelloCredential? {
        guard let raw = ChannelSecrets.token(trelloAccount(id)),
              let data = raw.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(TrelloCredential.self, from: data),
              !decoded.key.isEmpty,
              !decoded.token.isEmpty
        else { return nil }
        return decoded
    }

    static func saveTrelloAccount(_ account: TrelloAccount, key: String, token: String) {
        let payload = TrelloCredential(key: key, token: token)
        if let data = try? JSONEncoder().encode(payload), let raw = String(data: data, encoding: .utf8) {
            ChannelSecrets.save(raw, account: trelloAccount(account.id))
        }
        var list = load([TrelloAccount].self, key: trelloKey).filter { $0.id != account.id }
        list.append(account)
        persist(list, key: trelloKey)
    }

    static func removeTrelloAccount(id: String) {
        ChannelSecrets.clear(trelloAccount(id))
        persist(load([TrelloAccount].self, key: trelloKey).filter { $0.id != id }, key: trelloKey)
    }

    static func miroTeams() -> [MiroTeam] {
        load([MiroTeam].self, key: miroKey).filter { ChannelSecrets.token(miroAccount($0.teamId)) != nil }
    }

    static func miroToken(teamId: String) -> String? {
        ChannelSecrets.token(miroAccount(teamId))
    }

    static func saveMiroTeam(_ team: MiroTeam, token: String) {
        ChannelSecrets.save(token, account: miroAccount(team.teamId))
        var list = load([MiroTeam].self, key: miroKey).filter { $0.teamId != team.teamId }
        list.append(team)
        persist(list, key: miroKey)
    }

    static func removeMiroTeam(teamId: String) {
        ChannelSecrets.clear(miroAccount(teamId))
        persist(load([MiroTeam].self, key: miroKey).filter { $0.teamId != teamId }, key: miroKey)
    }

    static func accountId(for email: String) -> String {
        email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    static func instanceId(for host: String) -> String {
        host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func load<T: Decodable>(_ type: T.Type, key: String) -> T where T: ExpressibleByArrayLiteral {
        guard let data = UserDefaults.standard.data(forKey: key),
              let decoded = try? JSONDecoder().decode(T.self, from: data)
        else { return [] }
        return decoded
    }

    private static func persist<T: Encodable>(_ value: T, key: String) where T: Collection {
        if value.isEmpty {
            UserDefaults.standard.removeObject(forKey: key)
            return
        }
        if let data = try? JSONEncoder().encode(value) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}

enum WorkServiceHTTP {
    static func getJSON(url: URL, headers: [String: String]) async throws -> Any {
        try await ChannelHTTP.getJSON(url: url, extraHeaders: headers)
    }

    static func basicHeaders(email: String, token: String) -> [String: String] {
        let raw = Data("\(email):\(token)".utf8).base64EncodedString()
        return [
            "Authorization": "Basic \(raw)",
            "Accept": "application/json",
        ]
    }

    static func bearerHeaders(_ token: String) -> [String: String] {
        [
            "Authorization": "Bearer \(token)",
            "Accept": "application/json",
        ]
    }

    static func trelloHeaders(key: String, token: String) -> [String: String] {
        [
            "Authorization": "OAuth oauth_consumer_key=\"\(key)\", oauth_token=\"\(token)\"",
            "Accept": "application/json",
        ]
    }

    static func explain(_ error: Error, service: String) -> String {
        if let http = error as? ChannelHTTPError {
            switch http {
            case .http(let code, _) where code == 401 || code == 403:
                return "\(service) rejected the credential. Paste a fresh value. Harbor does not invent tokens."
            case .http(let code, _):
                return "\(service) returned HTTP \(code)."
            case .badURL:
                return "The \(service) URL was invalid."
            case .decode:
                return "\(service) did not return JSON."
            case .api(let message):
                return message
            }
        }
        return "\(service) could not be reached."
    }

    static func normalizeHTTPS(_ raw: String) -> URL? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if !text.contains("://") {
            text = "https://\(text)"
        }
        guard var components = URLComponents(string: text),
              let scheme = components.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              let host = components.host,
              !host.isEmpty
        else { return nil }
        components.scheme = "https"
        components.path = ""
        components.query = nil
        components.fragment = nil
        components.user = nil
        components.password = nil
        return components.url
    }
}
