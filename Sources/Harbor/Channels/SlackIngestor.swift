import Foundation

enum SlackIngestor {
    static func ingest() async -> (items: [ChannelItem], note: String?) {
        guard let token = ChannelSecrets.token(ChannelSecrets.slack) else {
            return ([], nil)
        }
        do {
            let items = try await fetch(token: token)
            return (items, nil)
        } catch {
            return ([], error.localizedDescription)
        }
    }

    private static func fetch(token: String) async throws -> [ChannelItem] {
        let auth = try await slack(path: "auth.test", token: token)
        guard (auth["ok"] as? Bool) == true else {
            throw ChannelHTTPError.api((auth["error"] as? String) ?? "Slack auth.test failed.")
        }
        let team = (auth["team_id"] as? String) ?? (auth["team"] as? String) ?? "slack"
        let oldest = String(Int(ChannelText.backfillStart.timeIntervalSince1970))
        var channels: [[String: Any]] = []
        var cursor: String?
        for _ in 0..<10 {
            var path = "conversations.list?types=public_channel,private_channel,im,mpim&limit=200&exclude_archived=true"
            if let cursor, !cursor.isEmpty {
                path += "&cursor=\(cursor.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? cursor)"
            }
            let json = try await slack(path: path, token: token)
            guard (json["ok"] as? Bool) == true else {
                throw ChannelHTTPError.api((json["error"] as? String) ?? "conversations.list failed.")
            }
            channels.append(contentsOf: ChannelHTTP.array(json["channels"]))
            cursor = (json["response_metadata"] as? [String: Any])?["next_cursor"] as? String
            if cursor == nil || cursor?.isEmpty == true { break }
        }

        var items: [ChannelItem] = []
        for channel in channels {
            guard let id = channel["id"] as? String else { continue }
            let name = conversationName(channel)
            var historyCursor: String?
            for _ in 0..<6 {
                var path = "conversations.history?channel=\(id)&limit=200&oldest=\(oldest)"
                if let historyCursor, !historyCursor.isEmpty {
                    path += "&cursor=\(historyCursor.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? historyCursor)"
                }
                let json = try await slack(path: path, token: token)
                guard (json["ok"] as? Bool) == true else { break }
                let messages = ChannelHTTP.array(json["messages"])
                for message in messages {
                    items.append(item(from: message, channelId: id, name: name, team: team))
                    if let replies = message["reply_count"] as? Int, replies > 0, let ts = message["ts"] as? String {
                        items.append(contentsOf: try await thread(channelId: id, ts: ts, name: name, team: team, token: token, oldest: oldest))
                    }
                }
                historyCursor = (json["response_metadata"] as? [String: Any])?["next_cursor"] as? String
                if historyCursor == nil || historyCursor?.isEmpty == true { break }
            }
        }
        return items
    }

    private static func thread(channelId: String, ts: String, name: String, team: String, token: String, oldest: String) async throws -> [ChannelItem] {
        let path = "conversations.replies?channel=\(channelId)&ts=\(ts)&limit=200&oldest=\(oldest)"
        let json = try await slack(path: path, token: token)
        guard (json["ok"] as? Bool) == true else { return [] }
        return ChannelHTTP.array(json["messages"]).dropFirst().map {
            item(from: $0, channelId: channelId, name: name, team: team)
        }
    }

    private static func item(from message: [String: Any], channelId: String, name: String, team: String) -> ChannelItem {
        let ts = (message["ts"] as? String) ?? UUID().uuidString
        let text = (message["text"] as? String) ?? ""
        let user = (message["user"] as? String) ?? (message["username"] as? String) ?? "slack"
        let date = Date(timeIntervalSince1970: Double(ts) ?? Date().timeIntervalSince1970)
        return ChannelItem(
            id: "slack::\(channelId)::\(ts)",
            source: .slack,
            accountId: team,
            conversationId: channelId,
            receivedAt: date,
            author: user,
            title: name,
            bodyText: text,
            permalink: "https://app.slack.com/client/\(team)/\(channelId)/p\(ts.replacingOccurrences(of: ".", with: ""))",
            projectIds: []
        )
    }

    private static func conversationName(_ channel: [String: Any]) -> String {
        if let name = channel["name"] as? String, !name.isEmpty { return "#\(name)" }
        if let user = channel["user"] as? String { return user }
        return (channel["id"] as? String) ?? "slack"
    }

    private static func slack(path: String, token: String) async throws -> [String: Any] {
        guard let url = URL(string: "https://slack.com/api/\(path)") else { throw ChannelHTTPError.badURL }
        let json = try await ChannelHTTP.getJSON(url: url, token: token)
        return ChannelHTTP.dictionary(json) ?? [:]
    }
}
