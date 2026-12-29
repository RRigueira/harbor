import Foundation

enum SlackIngestor {
    static let userScopes = [
        "channels:history",
        "groups:history",
        "im:history",
        "mpim:history",
        "channels:read",
        "groups:read",
        "im:read",
        "mpim:read",
        "users:read",
    ]

    /// How far before the newest stored message to look for threads that gained replies.
    private static let threadLookback: TimeInterval = 30 * 24 * 60 * 60

    /// `since` holds the newest stored message per "team/channel".
    static func ingest(since: [String: Date]) async -> (items: [ChannelItem], note: String?) {
        await ChannelSecrets.migrateLegacySlackWorkspace()
        let tokens: [(teamHint: String, token: String)] = ChannelSecrets.slackWorkspaces().compactMap { workspace in
            guard let token = ChannelSecrets.slackToken(teamId: workspace.teamId) else { return nil }
            return (workspace.teamId, token)
        }
        guard !tokens.isEmpty else { return ([], nil) }

        var items: [ChannelItem] = []
        var notes: [String] = []
        for entry in tokens {
            do {
                let result = try await fetch(token: entry.token, since: since)
                items.append(contentsOf: result.items)
                if result.skipped > 0 {
                    notes.append("\(entry.teamHint): \(result.skipped) conversations could not be read and will be tried again.")
                }
            } catch {
                notes.append("\(entry.teamHint): \(error.localizedDescription)")
            }
        }
        return (items, notes.isEmpty ? nil : notes.joined(separator: " "))
    }

    private static func fetch(token: String, since: [String: Date]) async throws -> (items: [ChannelItem], skipped: Int) {
        let auth = try await slack(path: "auth.test", token: token)
        guard (auth["ok"] as? Bool) == true else {
            throw ChannelHTTPError.api((auth["error"] as? String) ?? "Slack auth.test failed.")
        }
        let team = (auth["team_id"] as? String) ?? (auth["team"] as? String) ?? "slack"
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
        var skipped = 0
        // A random order, so a rate limit does not always cut off the same channels.
        let order = channels.shuffled()
        for (position, channel) in order.enumerated() {
            guard let id = channel["id"] as? String else { continue }
            let newest = since["\(team)/\(id)"]
            do {
                if let found = try await messages(in: channel, id: id, team: team, token: token, newest: newest) {
                    items.append(contentsOf: found)
                } else {
                    skipped += 1
                }
            } catch ChannelHTTPError.http(429, _) {
                // The rest would be refused too.
                skipped += order.count - position
                break
            } catch {
                skipped += 1
            }
        }
        return (items, skipped)
    }

    /// Everything new in one conversation, or nil when part of it could not be read.
    /// Keeping only part would move the newest stored date past what was missed.
    private static func messages(in channel: [String: Any], id: String, team: String, token: String, newest: Date?) async throws -> [ChannelItem]? {
        let name = conversationName(channel)
        let start = ChannelText.backfillStart
        let oldest = String(Int(max(start, newest?.addingTimeInterval(-threadLookback) ?? start).timeIntervalSince1970))
        let after = newest?.timeIntervalSince1970 ?? 0
        var found: [ChannelItem] = []
        var cursor = ""
        repeat {
            let json = try await slack(path: "conversations.history?channel=\(id)&limit=200&oldest=\(oldest)\(page(cursor))", token: token)
            guard (json["ok"] as? Bool) == true else { return nil }
            for message in ChannelHTTP.array(json["messages"]) {
                let ts = message["ts"] as? String
                if Double(ts ?? "") ?? .infinity > after {
                    found.append(item(from: message, channelId: id, name: name, team: team))
                }
                let replies = (message["reply_count"] as? Int) ?? 0
                let latest = (message["latest_reply"] as? String).flatMap(Double.init) ?? .infinity
                guard replies > 0, latest > after, let ts else { continue }
                let repliesAfter = newest.map { String($0.timeIntervalSince1970) } ?? oldest
                guard let newReplies = try await thread(channelId: id, ts: ts, name: name, team: team, token: token, oldest: repliesAfter) else { return nil }
                found.append(contentsOf: newReplies)
            }
            cursor = nextCursor(json)
        } while !cursor.isEmpty
        return found
    }

    private static func nextCursor(_ json: [String: Any]) -> String {
        (json["response_metadata"] as? [String: Any])?["next_cursor"] as? String ?? ""
    }

    private static func page(_ cursor: String) -> String {
        guard !cursor.isEmpty else { return "" }
        return "&cursor=\(cursor.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? cursor)"
    }

    /// The person's name, or nil when Slack will not say.
    static func userName(_ userId: String, teamId: String) async -> String? {
        guard let token = ChannelSecrets.slackToken(teamId: teamId),
              let json = try? await slack(path: "users.info?user=\(userId)", token: token),
              let user = json["user"] as? [String: Any]
        else { return nil }
        let profile = user["profile"] as? [String: Any]
        return [profile?["display_name"], profile?["real_name"], user["real_name"], user["name"]]
            .compactMap { $0 as? String }
            .first { !$0.isEmpty }
    }

    static func rejection(for token: String) -> String? {
        if token.hasPrefix("xoxp-") || token.hasPrefix("xoxe.xoxp-") {
            return nil
        }
        if token.hasPrefix("xoxe-1-") {
            return "That is a Slack refresh token. Copy the User OAuth Token from OAuth & Permissions. Harbor cannot refresh tokens."
        }
        if token.hasPrefix("xoxb-") || token.hasPrefix("xoxe.xoxb-") {
            return "That is a bot token. Copy the User OAuth Token so Harbor can read conversations you can see."
        }
        if token.hasPrefix("xapp-") || token.hasPrefix("xoxe.xapp-") {
            return "That is an app-level token. Copy the User OAuth Token from OAuth & Permissions."
        }
        if token.isEmpty {
            return "Paste the User OAuth Token. Harbor does not invent tokens."
        }
        return "Harbor needs a User OAuth Token starting with xoxp-, or a rotated user token starting with xoxe.xoxp-."
    }

    struct Auth: Sendable {
        var teamId: String
        var teamName: String
    }

    static func validate(token: String) async -> String? {
        let result = await authenticate(token: token)
        return result.failure
    }

    static func authenticate(token: String) async -> (auth: Auth?, failure: String?) {
        do {
            let json = try await slack(path: "auth.test", token: token)
            guard (json["ok"] as? Bool) == true else {
                return (nil, explain(json["error"] as? String))
            }
            let teamId = (json["team_id"] as? String) ?? (json["team"] as? String) ?? ""
            guard !teamId.isEmpty else {
                return (nil, "Slack auth.test did not return a workspace id.")
            }
            let teamName = (json["team"] as? String) ?? teamId
            return (Auth(teamId: teamId, teamName: teamName), nil)
        } catch {
            return (nil, error.localizedDescription)
        }
    }

    static func listChannels(teamId: String, workspaceName: String) async -> (channels: [SlackChannelChoice], failure: String?) {
        guard let token = ChannelSecrets.slackToken(teamId: teamId) else {
            return ([], "Slack is not connected for \(workspaceName).")
        }
        do {
            var channels: [SlackChannelChoice] = []
            var cursor: String?
            for _ in 0..<10 {
                var path = "conversations.list?types=public_channel,private_channel&limit=200&exclude_archived=true"
                if let cursor, !cursor.isEmpty {
                    path += "&cursor=\(cursor.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? cursor)"
                }
                let json = try await slack(path: path, token: token)
                guard (json["ok"] as? Bool) == true else {
                    return ([], explain(json["error"] as? String))
                }
                for channel in ChannelHTTP.array(json["channels"]) {
                    guard let id = channel["id"] as? String else { continue }
                    channels.append(
                        SlackChannelChoice(
                            teamId: teamId,
                            channelId: id,
                            channelName: conversationName(channel),
                            workspaceName: workspaceName
                        )
                    )
                }
                cursor = (json["response_metadata"] as? [String: Any])?["next_cursor"] as? String
                if cursor == nil || cursor?.isEmpty == true { break }
            }
            channels.sort { $0.channelName.localizedCaseInsensitiveCompare($1.channelName) == .orderedAscending }
            return (channels, nil)
        } catch {
            return ([], error.localizedDescription)
        }
    }

    static func importAssets(from channel: ProjectSlackChannel) async -> (assets: [ProjectAsset], failure: String?) {
        guard let token = ChannelSecrets.slackToken(teamId: channel.teamId) else {
            return ([], "Slack is not connected for \(channel.workspaceName).")
        }
        do {
            var assets: [ProjectAsset] = []
            var seen = Set<String>()
            var historyCursor: String?
            for _ in 0..<6 {
                var path = "conversations.history?channel=\(channel.channelId)&limit=200"
                if let historyCursor, !historyCursor.isEmpty {
                    path += "&cursor=\(historyCursor.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? historyCursor)"
                }
                let json = try await slack(path: path, token: token)
                guard (json["ok"] as? Bool) == true else {
                    return ([], explain(json["error"] as? String))
                }
                for message in ChannelHTTP.array(json["messages"]) {
                    for asset in importedAssets(from: message, channel: channel) where seen.insert(asset.id).inserted {
                        assets.append(asset)
                    }
                    let replies = (message["reply_count"] as? Int) ?? (message["reply_count"] as? NSNumber)?.intValue ?? 0
                    if replies > 0, let ts = message["ts"] as? String {
                        let threadAssets = try await threadAssets(channel: channel, ts: ts, token: token)
                        for asset in threadAssets where seen.insert(asset.id).inserted {
                            assets.append(asset)
                        }
                    }
                }
                historyCursor = (json["response_metadata"] as? [String: Any])?["next_cursor"] as? String
                if historyCursor == nil || historyCursor?.isEmpty == true { break }
            }
            return (assets, nil)
        } catch {
            return ([], error.localizedDescription)
        }
    }

    static func explain(_ error: String?) -> String {
        switch error {
        case "invalid_auth", "not_authed":
            return "Slack rejected the token. Copy a fresh User OAuth Token from OAuth & Permissions."
        case "token_expired":
            return "The rotated user token expired. Copy a new User OAuth Token. Harbor cannot refresh xoxe.xoxp- tokens."
        case "token_revoked":
            return "Slack revoked this token. Reinstall the app and copy the User OAuth Token again."
        case "missing_scope":
            return "Slack says a user scope is missing. Add the Harbor user scopes, reinstall, and copy the User OAuth Token."
        case let value?:
            return "Slack auth.test failed: \(value)."
        case nil:
            return "Slack auth.test failed."
        }
    }

    private static func thread(channelId: String, ts: String, name: String, team: String, token: String, oldest: String) async throws -> [ChannelItem]? {
        var found: [ChannelItem] = []
        var cursor = ""
        repeat {
            let json = try await slack(path: "conversations.replies?channel=\(channelId)&ts=\(ts)&limit=200&oldest=\(oldest)\(page(cursor))", token: token)
            guard (json["ok"] as? Bool) == true else { return nil }
            // Slack returns the parent message whatever `oldest` says.
            found += ChannelHTTP.array(json["messages"]).filter { $0["ts"] as? String != ts }.map {
                item(from: $0, channelId: channelId, name: name, team: team)
            }
            cursor = nextCursor(json)
        } while !cursor.isEmpty
        return found
    }

    private static func item(from message: [String: Any], channelId: String, name: String, team: String) -> ChannelItem {
        let ts = (message["ts"] as? String) ?? UUID().uuidString
        let text = (message["text"] as? String) ?? ""
        let user = (message["user"] as? String) ?? (message["username"] as? String) ?? "slack"
        let date = Date(timeIntervalSince1970: Double(ts) ?? Date().timeIntervalSince1970)
        return ChannelItem(
            id: "slack::\(team)::\(channelId)::\(ts)",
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

    private static func threadAssets(channel: ProjectSlackChannel, ts: String, token: String) async throws -> [ProjectAsset] {
        let path = "conversations.replies?channel=\(channel.channelId)&ts=\(ts)&limit=200"
        let json = try await slack(path: path, token: token)
        guard (json["ok"] as? Bool) == true else { return [] }
        return ChannelHTTP.array(json["messages"]).dropFirst().flatMap { importedAssets(from: $0, channel: channel) }
    }

    private static func importedAssets(from message: [String: Any], channel: ProjectSlackChannel) -> [ProjectAsset] {
        var found: [ProjectAsset] = []
        let ts = (message["ts"] as? String) ?? UUID().uuidString
        let created = Date(timeIntervalSince1970: Double(ts) ?? Date().timeIntervalSince1970)
        var files = ChannelHTTP.array(message["files"])
        if let file = message["file"] as? [String: Any] {
            files.append(file)
        }
        for file in files {
            let title = ((file["title"] as? String) ?? (file["name"] as? String) ?? "Slack file")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let target = ((file["permalink"] as? String) ?? (file["url_private"] as? String) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !target.isEmpty else { continue }
            let fileId = (file["id"] as? String) ?? target
            found.append(
                ProjectAsset(
                    id: "slack-file::\(channel.teamId)::\(channel.channelId)::\(fileId)",
                    projectId: channel.projectId,
                    title: title.isEmpty ? "Slack file" : title,
                    target: target,
                    createdAt: created,
                    channelName: channel.channelName
                )
            )
        }
        for attachment in ChannelHTTP.array(message["attachments"]) {
            let target = ((attachment["title_link"] as? String) ?? (attachment["from_url"] as? String) ?? (attachment["original_url"] as? String) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard isImportableLink(target) else { continue }
            let title = ((attachment["title"] as? String) ?? target).trimmingCharacters(in: .whitespacesAndNewlines)
            found.append(linkAsset(title: title, target: target, channel: channel, createdAt: created))
        }
        let text = (message["text"] as? String) ?? ""
        for link in links(in: text) {
            found.append(linkAsset(title: link.title, target: link.url, channel: channel, createdAt: created))
        }
        for link in blockLinks(message["blocks"]) {
            found.append(linkAsset(title: link.title, target: link.url, channel: channel, createdAt: created))
        }
        return found
    }

    private static func blockLinks(_ value: Any?) -> [(title: String, url: String)] {
        var found: [(title: String, url: String)] = []
        if let items = value as? [[String: Any]] {
            for item in items {
                found.append(contentsOf: blockLinks(item))
            }
            return found
        }
        guard let item = value as? [String: Any] else { return [] }
        if (item["type"] as? String) == "link", let url = item["url"] as? String, isImportableLink(url) {
            let title = ((item["text"] as? String) ?? url).trimmingCharacters(in: .whitespacesAndNewlines)
            found.append((title.isEmpty ? url : title, url))
        }
        found.append(contentsOf: blockLinks(item["elements"]))
        found.append(contentsOf: blockLinks(item["element"]))
        return found
    }

    private static func linkAsset(title: String, target: String, channel: ProjectSlackChannel, createdAt: Date) -> ProjectAsset {
        ProjectAsset(
            id: "slack-link::\(channel.teamId)::\(channel.channelId)::\(target)",
            projectId: channel.projectId,
            title: title.isEmpty ? target : title,
            target: target,
            createdAt: createdAt,
            channelName: channel.channelName
        )
    }

    private static func links(in text: String) -> [(title: String, url: String)] {
        var found: [(title: String, url: String)] = []
        let pattern = #"<((?:https?://)[^>|]+)(?:\|([^>]+))?>|(https?://[^\s<>]+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = text as NSString
        for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let bracketURL = match.range(at: 1).location != NSNotFound ? ns.substring(with: match.range(at: 1)) : ""
            let label = match.range(at: 2).location != NSNotFound ? ns.substring(with: match.range(at: 2)) : ""
            let bare = match.range(at: 3).location != NSNotFound ? ns.substring(with: match.range(at: 3)) : ""
            let url = (bracketURL.isEmpty ? bare : bracketURL)
                .trimmingCharacters(in: CharacterSet(charactersIn: ".,);:]"))
            guard isImportableLink(url) else { continue }
            found.append((label.isEmpty ? url : label, url))
        }
        return found
    }

    private static func isImportableLink(_ raw: String) -> Bool {
        guard let url = URL(string: raw), let scheme = url.scheme?.lowercased() else { return false }
        return scheme == "http" || scheme == "https"
    }

    private static func slack(path: String, token: String) async throws -> [String: Any] {
        guard let url = URL(string: "https://slack.com/api/\(path)") else { throw ChannelHTTPError.badURL }
        let json = try await ChannelHTTP.getJSON(url: url, token: token)
        return ChannelHTTP.dictionary(json) ?? [:]
    }
}
