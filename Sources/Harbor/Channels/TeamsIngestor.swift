import Foundation

enum TeamsIngestor {
    static func ingest() async -> (items: [ChannelItem], note: String?) {
        guard ChannelSecrets.token(ChannelSecrets.teamsRefresh) != nil
                || ChannelSecrets.token(ChannelSecrets.teamsAccess) != nil
        else {
            return ([], nil)
        }
        do {
            let token = try await ChannelOAuth.refreshMicrosoftAccess()
            var items: [ChannelItem] = []
            var notes: [String] = []
            do {
                items.append(contentsOf: try await outlook(token: token))
            } catch {
                notes.append("Outlook: \(error.localizedDescription)")
            }
            do {
                let result = try await chats(token: token)
                items.append(contentsOf: result.items)
                if result.skipped > 0 { notes.append("Teams: \(result.skipped) chats could not be read.") }
            } catch {
                notes.append("Teams chats: \(error.localizedDescription)")
            }
            do {
                let result = try await channels(token: token)
                items.append(contentsOf: result.items)
                if result.skipped > 0 { notes.append("Teams: \(result.skipped) channels or threads could not be read.") }
            } catch {
                notes.append("Teams channels need ChannelMessage.Read.All admin consent. \(error.localizedDescription)")
            }
            return (items, notes.isEmpty ? nil : notes.joined(separator: " "))
        } catch {
            return ([], error.localizedDescription)
        }
    }

    private static func outlook(token: String) async throws -> [ChannelItem] {
        let start = ISO8601DateFormatter().string(from: ChannelText.backfillStart)
        var components = URLComponents(string: "https://graph.microsoft.com/v1.0/me/messages")!
        components.queryItems = [
            URLQueryItem(name: "$top", value: "50"),
            URLQueryItem(name: "$orderby", value: "receivedDateTime desc"),
            URLQueryItem(name: "$filter", value: "receivedDateTime ge \(start)"),
        ]
        var url: URL? = components.url
        var items: [ChannelItem] = []
        for _ in 0..<8 {
            guard let current = url else { break }
            let json = try await ChannelHTTP.getJSON(url: current, token: token)
            let dict = ChannelHTTP.dictionary(json) ?? [:]
            for message in ChannelHTTP.array(dict["value"]) {
                items.append(mailItem(message))
            }
            url = (dict["@odata.nextLink"] as? String).flatMap(URL.init(string:))
        }
        return items
    }

    private static func chats(token: String) async throws -> (items: [ChannelItem], skipped: Int) {
        var url: URL? = URL(string: "https://graph.microsoft.com/v1.0/me/chats?$top=50")
        var items: [ChannelItem] = []
        var chatIds: [(String, String)] = []
        for _ in 0..<6 {
            guard let current = url else { break }
            let json = try await ChannelHTTP.getJSON(url: current, token: token)
            let dict = ChannelHTTP.dictionary(json) ?? [:]
            for chat in ChannelHTTP.array(dict["value"]) {
                guard let id = chat["id"] as? String else { continue }
                let topic = (chat["topic"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                chatIds.append((id, (topic?.isEmpty == false ? topic! : "Teams chat")))
            }
            url = (dict["@odata.nextLink"] as? String).flatMap(URL.init(string:))
        }
        var skipped = 0
        for (position, chat) in chatIds.enumerated() {
            do {
                items.append(contentsOf: try await chatMessages(chatId: chat.0, topic: chat.1, token: token))
            } catch ChannelHTTPError.http(429, _) {
                // The rest would be refused too.
                skipped += chatIds.count - position
                break
            } catch {
                skipped += 1
            }
        }
        return (items, skipped)
    }

    private static func chatMessages(chatId: String, topic: String, token: String) async throws -> [ChannelItem] {
        let encoded = chatId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? chatId
        var url: URL? = URL(string: "https://graph.microsoft.com/v1.0/me/chats/\(encoded)/messages?$top=50")
        var items: [ChannelItem] = []
        for _ in 0..<4 {
            guard let current = url else { break }
            let json = try await ChannelHTTP.getJSON(url: current, token: token)
            let dict = ChannelHTTP.dictionary(json) ?? [:]
            for message in ChannelHTTP.array(dict["value"]) {
                if let item = chatItem(message, conversationId: chatId, title: topic) {
                    items.append(item)
                }
            }
            url = (dict["@odata.nextLink"] as? String).flatMap(URL.init(string:))
        }
        return items.filter { $0.receivedAt >= ChannelText.backfillStart }
    }

    private static func channels(token: String) async throws -> (items: [ChannelItem], skipped: Int) {
        let teamsJSON = try await ChannelHTTP.getJSON(url: URL(string: "https://graph.microsoft.com/v1.0/me/joinedTeams")!, token: token)
        let teams = ChannelHTTP.array(ChannelHTTP.dictionary(teamsJSON)?["value"])
        var items: [ChannelItem] = []
        var skipped = 0
        for team in teams {
            guard let teamId = team["id"] as? String else { continue }
            let teamName = (team["displayName"] as? String) ?? "Team"
            let encodedTeam = teamId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? teamId
            let channelsJSON: Any
            do {
                channelsJSON = try await ChannelHTTP.getJSON(
                    url: URL(string: "https://graph.microsoft.com/v1.0/teams/\(encodedTeam)/channels")!,
                    token: token
                )
            } catch {
                skipped += 1
                continue
            }
            for channel in ChannelHTTP.array(ChannelHTTP.dictionary(channelsJSON)?["value"]) {
                guard let channelId = channel["id"] as? String else { continue }
                let channelName = (channel["displayName"] as? String) ?? "Channel"
                do {
                    let result = try await channelMessages(
                        teamId: teamId,
                        channelId: channelId,
                        title: "\(teamName) / \(channelName)",
                        token: token
                    )
                    items.append(contentsOf: result.items)
                    skipped += result.skipped
                } catch {
                    skipped += 1
                }
            }
        }
        return (items, skipped)
    }

    private static func channelMessages(teamId: String, channelId: String, title: String, token: String) async throws -> (items: [ChannelItem], skipped: Int) {
        let encodedTeam = teamId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? teamId
        let encodedChannel = channelId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? channelId
        var url: URL? = URL(string: "https://graph.microsoft.com/v1.0/teams/\(encodedTeam)/channels/\(encodedChannel)/messages?$top=50")
        var items: [ChannelItem] = []
        var skipped = 0
        for _ in 0..<4 {
            guard let current = url else { break }
            let json = try await ChannelHTTP.getJSON(url: current, token: token)
            let dict = ChannelHTTP.dictionary(json) ?? [:]
            for message in ChannelHTTP.array(dict["value"]) {
                if let item = chatItem(message, conversationId: "\(teamId)::\(channelId)", title: title) {
                    items.append(item)
                    if let id = message["id"] as? String {
                        do {
                            items.append(contentsOf: try await replies(
                                teamId: encodedTeam,
                                channelId: encodedChannel,
                                messageId: id,
                                conversationId: "\(teamId)::\(channelId)",
                                title: title,
                                token: token
                            ))
                        } catch {
                            skipped += 1
                        }
                    }
                }
            }
            url = (dict["@odata.nextLink"] as? String).flatMap(URL.init(string:))
        }
        return (items.filter { $0.receivedAt >= ChannelText.backfillStart }, skipped)
    }

    private static func replies(
        teamId: String,
        channelId: String,
        messageId: String,
        conversationId: String,
        title: String,
        token: String
    ) async throws -> [ChannelItem] {
        let encodedMessage = messageId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? messageId
        var url = URL(string: "https://graph.microsoft.com/v1.0/teams/\(teamId)/channels/\(channelId)/messages/\(encodedMessage)/replies?$top=50")
        var items: [ChannelItem] = []
        while let current = url {
            let json = try await ChannelHTTP.getJSON(url: current, token: token)
            let dict = ChannelHTTP.dictionary(json) ?? [:]
            items += ChannelHTTP.array(dict["value"]).compactMap {
                chatItem($0, conversationId: conversationId, title: title)
            }
            url = (dict["@odata.nextLink"] as? String).flatMap(URL.init(string:))
        }
        return items
    }

    private static func mailItem(_ message: [String: Any]) -> ChannelItem {
        let id = (message["internetMessageId"] as? String)?.trimmingCharacters(in: CharacterSet(charactersIn: "<> "))
            ?? (message["id"] as? String)
            ?? UUID().uuidString
        let from = ((message["from"] as? [String: Any])?["emailAddress"] as? [String: Any])
        let author = [from?["name"] as? String, from?["address"] as? String].compactMap { $0 }.joined(separator: " ")
        let body = ChannelText.stripHTML(((message["body"] as? [String: Any])?["content"] as? String) ?? "")
        let received = parseGraphDate(message["receivedDateTime"] as? String) ?? Date()
        return ChannelItem(
            id: "mail::\(id)",
            source: .mail,
            accountId: "microsoft",
            conversationId: (message["conversationId"] as? String) ?? id,
            receivedAt: received,
            author: author.isEmpty ? "Outlook" : author,
            title: (message["subject"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "(no subject)",
            bodyText: String(body.prefix(8000)),
            permalink: message["webLink"] as? String,
            projectIds: []
        )
    }

    private static func chatItem(_ message: [String: Any], conversationId: String, title: String) -> ChannelItem? {
        if (message["messageType"] as? String) == "systemEventMessage" { return nil }
        let id = (message["id"] as? String) ?? UUID().uuidString
        let from = ((message["from"] as? [String: Any])?["user"] as? [String: Any])
        let author = (from?["displayName"] as? String) ?? "Teams"
        let body = ChannelText.stripHTML(((message["body"] as? [String: Any])?["content"] as? String) ?? "")
        let received = parseGraphDate(message["createdDateTime"] as? String) ?? Date()
        return ChannelItem(
            id: "teams::\(conversationId)::\(id)",
            source: .teams,
            accountId: "microsoft",
            conversationId: conversationId,
            receivedAt: received,
            author: author,
            title: title,
            bodyText: String(body.prefix(8000)),
            permalink: message["webUrl"] as? String,
            projectIds: []
        )
    }

    private static func parseGraphDate(_ value: String?) -> Date? {
        guard let value else { return nil }
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFraction.date(from: value) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: value)
    }
}
