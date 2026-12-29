import Foundation

enum SlackDesktopCacheError: Error, LocalizedError {
    case decode(String)
    case missing

    var errorDescription: String? {
        switch self {
        case .decode(let message): return message
        case .missing: return "Slack desktop cache was not found on this Mac."
        }
    }
}

struct SlackDesktopChannel: Identifiable, Hashable, Sendable {
    var id: String
    var name: String
    var isPrivate: Bool
}

struct SlackDesktopWorkspace: Identifiable, Hashable, Sendable {
    var id: String
    var name: String
    var domain: String
    var namedChannels: [SlackDesktopChannel]
    var conversationCount: Int
    var cachedMessageConversations: Int
}

struct SlackDesktopScan: Sendable {
    var workspaces: [SlackDesktopWorkspace]
    var sourcePath: String
    var note: String
}

enum SlackDesktopCache {
    private static let snapshotStore = SnapshotStore()

    static func scan() -> SlackDesktopScan {
        let state = decodedSnapshots(refresh: true)
        let roots = candidateRoots()
        let workspaces = state.snapshots.map(\.workspace).sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
        let source = state.snapshots.first?.path ?? roots.first?.path ?? ""

        if !state.foundRoot {
            return SlackDesktopScan(
                workspaces: [],
                sourcePath: "",
                note: "Slack desktop cache was not found. Open Slack on this Mac, then scan again."
            )
        }
        if workspaces.isEmpty {
            let detail = state.failure ?? "Harbor could not decode the Slack desktop snapshot."
            return SlackDesktopScan(workspaces: [], sourcePath: source, note: detail)
        }
        let channelCount = workspaces.reduce(0) { $0 + $1.namedChannels.count }
        return SlackDesktopScan(
            workspaces: workspaces,
            sourcePath: source,
            note: "Found \(workspaces.count) cached workspace\(workspaces.count == 1 ? "" : "s") and \(channelCount) named channel\(channelCount == 1 ? "" : "s"). This is a local snapshot of channels Slack has already opened."
        )
    }

    static func candidateRoots() -> [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [
            home.appendingPathComponent("Library/Application Support/Slack"),
            home.appendingPathComponent("Library/Containers/com.tinyspeck.slackmacgap/Data/Library/Application Support/Slack"),
        ]
    }

    private static func blobFiles(in root: URL) -> [URL] {
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }
        var files: [URL] = []
        for case let url as URL in enumerator {
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey])
            if values?.isRegularFile == true {
                files.append(url)
            }
        }
        return files.sorted { $0.path < $1.path }
    }

    static func decodeBlob(at url: URL) throws -> SlackCacheValue {
        let raw = try Data(contentsOf: url)
        let payload = try unwrapIndexedDB(raw)
        let start = try v8StreamStart(payload)
        return try V8ValueDeserializer.decode(payload.subdata(in: start..<payload.count))
    }

    private static func unwrapIndexedDB(_ data: Data) throws -> Data {
        guard data.count >= 3, data[0] == 0xFF, data[1] == 0x11 else { return data }
        switch data[2] {
        case 0x02:
            return try SnappyBlock.decompress(data.subdata(in: 3..<data.count))
        case 0x01:
            throw SlackDesktopCacheError.decode("IndexedDB value points at another blob.")
        default:
            throw SlackDesktopCacheError.decode("Unknown IndexedDB wrapper.")
        }
    }

    private static func v8StreamStart(_ data: Data) throws -> Int {
        guard data.first == 0xFF else {
            throw SlackDesktopCacheError.decode("Missing serializer version header.")
        }
        var pos = 1
        _ = try SnappyBlock.varint(data, pos: &pos)
        if pos < data.count, data[pos] == 0xFE {
            pos += 1 + 8 + 4
        }
        if pos < data.count, data[pos] == 0xFF {
            return pos
        }
        return 0
    }

    private static func workspace(from value: SlackCacheValue) -> SlackDesktopWorkspace? {
        guard let root = value.object else { return nil }
        let teams = root["teams"]?.object ?? [:]
        let selfTeam = root["selfTeamIds"]?["teamId"]?.string
        let teamId = selfTeam ?? teams.keys.sorted().first
        guard let teamId, !teamId.isEmpty else { return nil }
        let team = teams[teamId]?.object ?? [:]
        let name = team["name"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines)
        let domain = team["domain"]?.string ?? ""
        let channels = root["channels"]?.object ?? [:]
        let messages = root["messages"]?.object ?? [:]
        var named: [SlackDesktopChannel] = []
        for (id, raw) in channels {
            guard let channel = raw.object else { continue }
            if channel["is_im"]?.bool == true || channel["is_mpim"]?.bool == true { continue }
            let channelName = channel["name"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !channelName.isEmpty else { continue }
            let isPrivate = channel["is_private"]?.bool == true || channel["is_group"]?.bool == true
            named.append(
                SlackDesktopChannel(
                    id: id,
                    name: channelName.hasPrefix("#") ? channelName : "#\(channelName)",
                    isPrivate: isPrivate
                )
            )
        }
        named.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        return SlackDesktopWorkspace(
            id: teamId,
            name: (name?.isEmpty == false ? name! : teamId),
            domain: domain,
            namedChannels: named,
            conversationCount: channels.count,
            cachedMessageConversations: messages.count
        )
    }

    static func channelChoices() -> [SlackChannelChoice] {
        decodedSnapshots().snapshots.flatMap { snapshot in
            snapshot.workspace.namedChannels.map { channel in
                SlackChannelChoice(
                    teamId: snapshot.workspace.id,
                    channelId: channel.id,
                    channelName: channel.name,
                    workspaceName: snapshot.workspace.name
                )
            }
        }
    }

    static func importAssets(from channel: ProjectSlackChannel) -> (assets: [ProjectAsset], note: String?) {
        let snapshots = decodedSnapshots().snapshots
        guard let snapshot = snapshots.first(where: { $0.workspace.id == channel.teamId }) else {
            return ([], "\(channel.workspaceName) is not in the Slack desktop cache. Open that workspace in Slack, then import again.")
        }
        guard let root = snapshot.root.object else {
            return ([], "Harbor could not read the Slack desktop snapshot.")
        }
        let messages = root["messages"]?.object ?? [:]
        guard let bucket = messages[channel.channelId] else {
            return ([], "\(channel.channelName) has no cached messages. Open that channel in Slack, then import again.")
        }
        let files = root["files"]?.object ?? [:]
        var assets: [ProjectAsset] = []
        var seen = Set<String>()
        for message in messageList(bucket) {
            for asset in assetsFromMessage(message, files: files, channel: channel) where seen.insert(asset.id).inserted {
                assets.append(asset)
            }
        }
        let incomplete = "Imported from the Slack desktop snapshot. Cached history can be incomplete, and thread replies may be missing."
        if assets.isEmpty {
            return ([], "\(channel.channelName) was in the cache, but no files or links were found. \(incomplete)")
        }
        return (assets, incomplete)
    }

    /// Messages Slack has cached for the linked channels. Slack keeps more than one
    /// snapshot, each with a different slice of history, so all of them are read
    /// and the most recently written copy of a message wins.
    static func messages(in channels: [ProjectSlackChannel]) -> [ChannelItem] {
        guard !channels.isEmpty else { return [] }
        let all = decodedSnapshots(refresh: true).all.sorted { $0.modified < $1.modified }
        var found: [String: ChannelItem] = [:]
        for snapshot in all {
            guard let root = snapshot.root.object else { continue }
            let members = root["members"]?.object ?? [:]
            for channel in channels where channel.teamId == snapshot.workspace.id {
                guard let bucket = root["messages"]?.object?[channel.channelId] else { continue }
                for message in messageList(bucket) {
                    guard let item = item(from: message, members: members, channel: channel),
                          item.receivedAt >= ChannelText.backfillStart else { continue }
                    found[item.id] = item
                }
            }
        }
        return Array(found.values)
    }

    /// Nil for join notices and other entries with nothing to read.
    private static func item(
        from message: SlackCacheValue,
        members: [String: SlackCacheValue],
        channel: ProjectSlackChannel
    ) -> ChannelItem? {
        let skipped: Set<String> = ["channel_join", "channel_leave", "group_join", "group_leave"]
        if let subtype = message["subtype"]?.string, skipped.contains(subtype) { return nil }
        guard let ts = message["ts"]?.string ?? message["ts"]?.double.map({ String(format: "%.6f", $0) }),
              let seconds = Double(ts) else { return nil }
        var text = message["text"]?.string ?? ""
        if text.isEmpty {
            text = (message["files"]?.array ?? [])
                .compactMap { $0["title"]?.string ?? $0["name"]?.string }
                .joined(separator: ", ")
        }
        guard !text.isEmpty else { return nil }
        // Same markup the API returns, with the names filled in from the cache.
        for match in text.matches(of: /<@([UW][A-Z0-9]{4,})>/).reversed() {
            let userId = String(match.1)
            guard let name = memberName(userId, members: members) else { continue }
            text.replaceSubrange(match.range, with: "<@\(userId)|\(name)>")
        }
        let user = message["user"]?.string ?? message["username"]?.string ?? "slack"
        return ChannelItem(
            id: "slack::\(channel.teamId)::\(channel.channelId)::\(ts)",
            source: .slack,
            accountId: channel.teamId,
            conversationId: channel.channelId,
            receivedAt: Date(timeIntervalSince1970: seconds),
            author: memberName(user, members: members) ?? user,
            title: channel.channelName,
            bodyText: text,
            permalink: "https://app.slack.com/client/\(channel.teamId)/\(channel.channelId)/p\(ts.replacingOccurrences(of: ".", with: ""))",
            projectIds: []
        )
    }

    private static func memberName(_ userId: String, members: [String: SlackCacheValue]) -> String? {
        let member = members[userId]
        return [member?["profile"]?["display_name"], member?["profile"]?["real_name"], member?["real_name"], member?["name"]]
            .compactMap { $0?.string }
            .first { !$0.isEmpty }
    }

    private struct DecodedSnapshot {
        var workspace: SlackDesktopWorkspace
        var root: SlackCacheValue
        var path: String
        var score: Int
        var modified: Date
    }

    private static func decodedSnapshots(refresh: Bool = false) -> SnapshotState {
        snapshotStore.snapshots(refresh: refresh) {
            let roots = candidateRoots()
            var decoded: [DecodedSnapshot] = []
            var foundRoot = false
            var failure: String?
            for root in roots {
                let blobRoot = root.appendingPathComponent("IndexedDB/https_app.slack.com_0.indexeddb.blob")
                guard FileManager.default.fileExists(atPath: blobRoot.path) else { continue }
                foundRoot = true
                for blob in blobFiles(in: blobRoot) {
                    do {
                        let value = try decodeBlob(at: blob)
                        guard let workspace = workspace(from: value) else { continue }
                        decoded.append(
                            DecodedSnapshot(
                                workspace: workspace,
                                root: value,
                                path: root.path,
                                score: workspace.conversationCount * 1000 + workspace.cachedMessageConversations,
                                modified: (try? blob.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                            )
                        )
                    } catch {
                        if failure == nil {
                            failure = error.localizedDescription
                        }
                    }
                }
            }
            var best: [String: DecodedSnapshot] = [:]
            let liveRoot = roots.first?.path
            for item in decoded {
                if let current = best[item.workspace.id] {
                    let itemIsLive = item.path == liveRoot
                    let currentIsLive = current.path == liveRoot
                    if currentIsLive, !itemIsLive { continue }
                    if currentIsLive == itemIsLive, current.score >= item.score { continue }
                }
                best[item.workspace.id] = item
            }
            return SnapshotState(snapshots: Array(best.values), all: decoded, foundRoot: foundRoot, failure: failure)
        }
    }

    private struct SnapshotState {
        var snapshots: [DecodedSnapshot]
        var all: [DecodedSnapshot]
        var foundRoot: Bool
        var failure: String?
    }

    private final class SnapshotStore: @unchecked Sendable {
        private let lock = NSLock()
        private var cached: SnapshotState?

        func snapshots(refresh: Bool, decode: () -> SnapshotState) -> SnapshotState {
            lock.lock()
            defer { lock.unlock() }
            if !refresh, let cached {
                return cached
            }
            let state = decode()
            cached = state
            return state
        }
    }

    private static func messageList(_ bucket: SlackCacheValue) -> [SlackCacheValue] {
        if let array = bucket.array { return array }
        guard let object = bucket.object else { return [] }
        if let nested = object["messages"]?.array { return nested }
        return object.values.filter { value in
            value["ts"] != nil || value["text"] != nil || value["files"] != nil
        }
    }

    private static func assetsFromMessage(
        _ message: SlackCacheValue,
        files: [String: SlackCacheValue],
        channel: ProjectSlackChannel
    ) -> [ProjectAsset] {
        var found: [ProjectAsset] = []
        let created = Date(timeIntervalSince1970: message["ts"]?.double ?? Date().timeIntervalSince1970)
        var fileValues = message["files"]?.array ?? []
        if let fileMap = message["files"]?.object {
            fileValues.append(contentsOf: fileMap.values)
        }
        if let file = message["file"] {
            fileValues.append(file)
        }
        for fileValue in fileValues {
            guard let file = resolvedFile(fileValue, files: files) else { continue }
            let title = (file["title"]?.string ?? file["name"]?.string ?? "Slack file")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let target = (file["permalink"]?.string ?? file["url_private"]?.string ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !target.isEmpty else { continue }
            let fileId = file["id"]?.string ?? target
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
        for attachment in message["attachments"]?.array ?? [] {
            let target = (attachment["title_link"]?.string ?? attachment["from_url"]?.string ?? attachment["original_url"]?.string ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard isImportableLink(target) else { continue }
            let title = (attachment["title"]?.string ?? target).trimmingCharacters(in: .whitespacesAndNewlines)
            found.append(linkAsset(title: title, target: target, channel: channel, createdAt: created))
        }
        if let text = message["text"]?.string {
            for link in links(in: text) {
                found.append(linkAsset(title: link.title, target: link.url, channel: channel, createdAt: created))
            }
        }
        for link in blockLinks(message["blocks"]) {
            found.append(linkAsset(title: link.title, target: link.url, channel: channel, createdAt: created))
        }
        return found
    }

    private static func resolvedFile(_ value: SlackCacheValue, files: [String: SlackCacheValue]) -> SlackCacheValue? {
        if let id = value.string { return files[id] }
        if let object = value.object {
            if object["permalink"] != nil || object["name"] != nil || object["title"] != nil {
                return value
            }
            if let id = object["id"]?.string {
                return files[id] ?? value
            }
        }
        return nil
    }

    private static func blockLinks(_ value: SlackCacheValue?) -> [(title: String, url: String)] {
        guard let value else { return [] }
        if let array = value.array {
            return array.flatMap { blockLinks($0) }
        }
        guard let object = value.object else { return [] }
        var found: [(title: String, url: String)] = []
        if object["type"]?.string == "link", let url = object["url"]?.string, isImportableLink(url) {
            let title = (object["text"]?.string ?? url).trimmingCharacters(in: .whitespacesAndNewlines)
            found.append((title.isEmpty ? url : title, url))
        }
        found.append(contentsOf: blockLinks(object["elements"]))
        found.append(contentsOf: blockLinks(object["element"]))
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
}
