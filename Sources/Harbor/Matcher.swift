import Foundation

enum Matcher {
    static func match(_ item: ChannelItem, projects: [TrackedProject], store: HarborStore) -> [String] {
        if let mapped = store.mappedProject(for: "\(item.source.rawValue)::\(item.conversationId)") {
            return [mapped]
        }
        let haystack = "\(item.title)\n\(item.bodyText)\n\(item.permalink ?? "")"
        var hits: [String] = []
        for project in projects {
            let needles = [
                "https://\(project.hostname)/\(project.owner)/\(project.repo)",
                "\(project.hostname)/\(project.owner)/\(project.repo)",
                "\(project.owner)/\(project.repo)",
                "git@\(project.hostname):\(project.owner)/\(project.repo)",
            ]
            if needles.contains(where: { haystack.localizedCaseInsensitiveContains($0) }) {
                hits.append(project.id)
            }
        }
        if hits.isEmpty {
            let uniqueNames = Dictionary(grouping: projects, by: { $0.repo.lowercased() })
            for project in projects {
                let name = project.repo
                guard uniqueNames[name.lowercased()]?.count == 1 else { continue }
                if haystack.range(of: "\\b\(NSRegularExpression.escapedPattern(for: name))\\b", options: [.regularExpression, .caseInsensitive]) != nil {
                    hits.append(project.id)
                }
            }
        }
        return Array(Set(hits))
    }
}

enum MailIngest {
    static func canReadMail() -> (Bool, String) {
        let mail = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Mail")
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: mail.path, isDirectory: &isDir) else {
            return (false, "Mail data was not found on this Mac.")
        }
        do {
            _ = try FileManager.default.contentsOfDirectory(atPath: mail.path)
            return (true, "Mail store is readable.")
        } catch {
            return (false, "Grant Full Disk Access to Harbor to read Mail.")
        }
    }

    static func recentMessages(limit: Int = 80) -> [ChannelItem] {
        let mailRoot = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Mail")
        guard let enumerator = FileManager.default.enumerator(at: mailRoot, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]) else {
            return []
        }
        var files: [(URL, Date)] = []
        for case let url as URL in enumerator {
            guard url.pathExtension == "emlx" else { continue }
            let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            files.append((url, date))
            if files.count > 400 { break }
        }
        let cutoff = Date().addingTimeInterval(-90 * 24 * 3600)
        return files
            .filter { $0.1 >= cutoff }
            .sorted { $0.1 > $1.1 }
            .prefix(limit)
            .compactMap { parse(url: $0.0, date: $0.1) }
    }

    private static func parse(url: URL, date: Date) -> ChannelItem? {
        guard let raw = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let headers = raw.split(separator: "\n", maxSplits: 80, omittingEmptySubsequences: false).map(String.init)
        func header(_ name: String) -> String {
            headers.first(where: { $0.lowercased().hasPrefix(name.lowercased() + ":") })?
                .split(separator: ":", maxSplits: 1).last?
                .trimmingCharacters(in: .whitespaces) ?? ""
        }
        let subject = header("Subject")
        let from = header("From")
        let messageId = header("Message-ID").isEmpty ? url.path : header("Message-ID")
        let bodyStart = raw.range(of: "\n\n")?.upperBound ?? raw.startIndex
        let body = String(raw[bodyStart...]).prefix(4000)
        return ChannelItem(
            id: "mail::\(messageId)",
            source: .mail,
            accountId: "mail.app",
            conversationId: header("In-Reply-To").isEmpty ? messageId : header("In-Reply-To"),
            receivedAt: date,
            author: from,
            title: subject.isEmpty ? "(no subject)" : subject,
            bodyText: String(body),
            permalink: nil,
            projectIds: []
        )
    }
}

enum SlackClient {
    static func ingest(token: String) async -> [ChannelItem] {
        guard let list = await getJSON(path: "conversations.list?types=public_channel,private_channel,im,mpim&limit=50", token: token),
              let channels = list["channels"] as? [[String: Any]]
        else { return [] }
        var items: [ChannelItem] = []
        for channel in channels.prefix(12) {
            guard let id = channel["id"] as? String else { continue }
            let name = (channel["name"] as? String) ?? id
            guard let history = await getJSON(path: "conversations.history?channel=\(id)&limit=20", token: token),
                  let messages = history["messages"] as? [[String: Any]]
            else { continue }
            for message in messages {
                let ts = (message["ts"] as? String) ?? UUID().uuidString
                let text = (message["text"] as? String) ?? ""
                let user = (message["user"] as? String) ?? "slack"
                let date = Date(timeIntervalSince1970: Double(ts) ?? Date().timeIntervalSince1970)
                items.append(
                    ChannelItem(
                        id: "slack::\(id)::\(ts)",
                        source: .slack,
                        accountId: "slack",
                        conversationId: id,
                        receivedAt: date,
                        author: user,
                        title: name,
                        bodyText: text,
                        permalink: nil,
                        projectIds: []
                    )
                )
            }
        }
        return items
    }

    private static func getJSON(path: String, token: String) async -> [String: Any]? {
        guard let url = URL(string: "https://slack.com/api/\(path)") else { return nil }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        guard let (data, _) = try? await URLSession.shared.data(for: request) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
}

enum GrokClient {
    static func classify(snippet: String, projects: [TrackedProject], key: String) async -> [String] {
        guard let url = URL(string: "https://api.grok.com/v1/responses") else { return [] }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let catalog = projects.map { ["id": $0.id, "name": $0.title] }
        let schema: [String: Any] = [
            "type": "object",
            "properties": [
                "projectIds": ["type": "array", "items": ["type": "string"]],
                "confidence": ["type": "number"],
            ],
            "required": ["projectIds", "confidence"],
            "additionalProperties": false,
        ]
        let body: [String: Any] = [
            "model": "grok-4.7",
            "input": "Match this message to zero or more projects. Catalog: \(catalog). Message: \(snippet)",
            "text": [
                "format": [
                    "type": "json_schema",
                    "name": "project_match",
                    "schema": schema,
                ],
            ],
        ]
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return [] }
        let text = extractText(json)
        guard let payload = text.data(using: .utf8),
              let parsed = try? JSONSerialization.jsonObject(with: payload) as? [String: Any],
              let confidence = parsed["confidence"] as? Double,
              confidence >= 0.75,
              let ids = parsed["projectIds"] as? [String]
        else { return [] }
        let known = Set(projects.map(\.id))
        return ids.filter { known.contains($0) }
    }

    private static func extractText(_ json: [String: Any]) -> String {
        if let output = json["output"] as? [[String: Any]] {
            for item in output {
                if let content = item["content"] as? [[String: Any]] {
                    for part in content {
                        if let text = part["text"] as? String { return text }
                    }
                }
            }
        }
        if let text = json["output_text"] as? String { return text }
        return ""
    }
}
