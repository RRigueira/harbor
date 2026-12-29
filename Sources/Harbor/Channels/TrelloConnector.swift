import Foundation

enum TrelloConnector {
    static func connect(key: String, token: String) async -> (account: TrelloAccount?, failure: String?) {
        let trimmedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            return (nil, "Paste a Trello Power-Up API key. Harbor does not invent credentials.")
        }
        guard !trimmedToken.isEmpty else {
            return (nil, "Paste a Trello user token. Harbor does not invent tokens.")
        }
        do {
            let headers = WorkServiceHTTP.trelloHeaders(key: trimmedKey, token: trimmedToken)
            guard let meURL = URL(string: "https://api.trello.com/1/members/me") else {
                throw ChannelHTTPError.badURL
            }
            let meJSON = try await WorkServiceHTTP.getJSON(url: meURL, headers: headers)
            let me = ChannelHTTP.dictionary(meJSON) ?? [:]
            let id = (me["id"] as? String) ?? ""
            guard !id.isEmpty else {
                return (nil, "Trello did not return an account id.")
            }
            let workspaces = try await names(
                url: "https://api.trello.com/1/members/me/organizations?fields=displayName,name",
                headers: headers,
                keys: ["displayName", "name"]
            )
            let boards = try await names(
                url: "https://api.trello.com/1/members/me/boards?fields=name&filter=open",
                headers: headers,
                keys: ["name"]
            )
            let account = TrelloAccount(
                id: id,
                name: (me["fullName"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? (me["username"] as? String) ?? id,
                username: (me["username"] as? String) ?? id,
                workspaces: workspaces,
                boards: boards
            )
            return (account, nil)
        } catch {
            return (nil, WorkServiceHTTP.explain(error, service: "Trello"))
        }
    }

    static func authorizeURL(key: String) -> String? {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var components = URLComponents(string: "https://trello.com/1/authorize")
        components?.queryItems = [
            URLQueryItem(name: "expiration", value: "never"),
            URLQueryItem(name: "scope", value: "read"),
            URLQueryItem(name: "response_type", value: "token"),
            URLQueryItem(name: "key", value: trimmed),
        ]
        return components?.url?.absoluteString
    }

    private static func names(url: String, headers: [String: String], keys: [String]) async throws -> [String] {
        guard let parsed = URL(string: url) else { throw ChannelHTTPError.badURL }
        let json = try await WorkServiceHTTP.getJSON(url: parsed, headers: headers)
        let rows = json as? [[String: Any]] ?? ChannelHTTP.array(json)
        return rows.compactMap { row in
            for key in keys {
                if let value = row[key] as? String, !value.isEmpty { return value }
            }
            return nil
        }
    }
}
