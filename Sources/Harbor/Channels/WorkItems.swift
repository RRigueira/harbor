import Foundation

/// A Jira project or Trello board, and the account that can read it.
struct WorkSource: Identifiable, Hashable, Sendable {
    enum Kind: String, Sendable {
        case jiraCloud, jiraDataCenter, trello
    }

    var kind: Kind
    var accountId: String
    /// The Jira site. Empty for Trello.
    var site: String
    /// The Jira project key or the Trello board id.
    var key: String
    var name: String

    var id: String { "\(kind.rawValue)::\(site)::\(key)" }
    var label: String { kind == .trello ? "Trello · \(name)" : "Jira · \(name)" }
}

/// A ticket or card. Read from the service each time, never stored.
struct WorkItem: Identifiable, Hashable, Sendable {
    var id: String
    var sourceId: String
    var key: String
    var title: String
    var status: String
    var assignee: String
    var isMine: Bool
    var updated: Date
    var url: String
}

enum WorkItems {
    private static let limit = 500

    /// Every Jira project and Trello board the connected accounts can see.
    static func choices() async -> (sources: [WorkSource], notes: [String]) {
        var sources: [WorkSource] = []
        var notes: [String] = []
        for account in WorkServiceSecrets.jiraCloudAccounts() {
            guard let token = WorkServiceSecrets.jiraCloudToken(id: account.id) else { continue }
            let headers = WorkServiceHTTP.basicHeaders(email: account.email, token: token)
            for site in account.sites {
                do {
                    let base = try await jiraCloudBase(site, headers: headers)
                    var startAt = 0
                    while startAt < 1000 {
                        let json = try await get(base, path: "/rest/api/3/project/search", query: ["maxResults": "100", "startAt": "\(startAt)", "orderBy": "name"], headers: headers) as? [String: Any] ?? [:]
                        let rows = ChannelHTTP.array(json["values"])
                        sources += rows.compactMap { project($0, kind: .jiraCloud, accountId: account.id, site: site.url) }
                        startAt += rows.count
                        if (json["isLast"] as? Bool) != false || rows.isEmpty { break }
                    }
                } catch {
                    notes.append(WorkServiceHTTP.explain(error, service: site.name))
                }
            }
        }
        for instance in WorkServiceSecrets.jiraDataCenterInstances() {
            guard let token = WorkServiceSecrets.jiraDataCenterToken(id: instance.id) else { continue }
            do {
                let json = try await get(instance.host, path: "/rest/api/2/project", query: [:], headers: WorkServiceHTTP.bearerHeaders(token))
                sources += ChannelHTTP.array(json).compactMap { project($0, kind: .jiraDataCenter, accountId: instance.id, site: instance.host) }
            } catch {
                notes.append(WorkServiceHTTP.explain(error, service: instance.host))
            }
        }
        for account in WorkServiceSecrets.trelloAccounts() {
            guard let credential = WorkServiceSecrets.trelloCredential(id: account.id) else { continue }
            do {
                let json = try await get("https://api.trello.com", path: "/1/members/me/boards", query: ["fields": "name", "filter": "open"], headers: WorkServiceHTTP.trelloHeaders(key: credential.key, token: credential.token))
                sources += ChannelHTTP.array(json).compactMap { board in
                    guard let id = board["id"] as? String, let name = board["name"] as? String else { return nil }
                    return WorkSource(kind: .trello, accountId: account.id, site: "", key: id, name: name)
                }
            } catch {
                notes.append(WorkServiceHTTP.explain(error, service: "Trello"))
            }
        }
        var seen = Set<String>()
        // Two accounts can see the same board; a picker needs each once.
        let unique = sources.filter { seen.insert($0.id).inserted }
        return (unique, notes)
    }

    /// The open tickets or cards of one linked source, most recently changed first.
    static func fetch(_ source: WorkSource) async -> (items: [WorkItem], note: String?) {
        do {
            let items: [WorkItem]?
            switch source.kind {
            case .jiraCloud: items = try await jiraCloudIssues(source)
            case .jiraDataCenter: items = try await jiraDataCenterIssues(source)
            case .trello: items = try await trelloCards(source)
            }
            guard let items else { return ([], "\(source.name): connect this account again under Connections.") }
            let note = items.count >= limit ? "\(source.name): showing the \(limit) most recently changed." : nil
            return (Array(items.sorted { $0.updated > $1.updated }.prefix(limit)), note)
        } catch {
            return ([], "\(source.name): \(WorkServiceHTTP.explain(error, service: source.kind == .trello ? "Trello" : "Jira"))")
        }
    }

    private static func jiraCloudIssues(_ source: WorkSource) async throws -> [WorkItem]? {
        guard let account = WorkServiceSecrets.jiraCloudAccounts().first(where: { $0.id == source.accountId }),
              let site = account.sites.first(where: { $0.url == source.site }),
              let token = WorkServiceSecrets.jiraCloudToken(id: account.id)
        else { return nil }
        let headers = WorkServiceHTTP.basicHeaders(email: account.email, token: token)
        let base = try await jiraCloudBase(site, headers: headers)
        var found: [WorkItem] = []
        var next: String?
        repeat {
            var query = ["jql": openIssues(source.key), "fields": "summary,status,assignee,updated", "maxResults": "100"]
            query["nextPageToken"] = next
            let json = try await get(base, path: "/rest/api/3/search/jql", query: query, headers: headers) as? [String: Any] ?? [:]
            found += ChannelHTTP.array(json["issues"]).compactMap { issue($0, source: source, me: account.displayName) }
            next = json["nextPageToken"] as? String
        } while next != nil && found.count < limit
        return found
    }

    private static func jiraDataCenterIssues(_ source: WorkSource) async throws -> [WorkItem]? {
        guard let instance = WorkServiceSecrets.jiraDataCenterInstances().first(where: { $0.id == source.accountId }),
              let token = WorkServiceSecrets.jiraDataCenterToken(id: instance.id)
        else { return nil }
        let headers = WorkServiceHTTP.bearerHeaders(token)
        var found: [WorkItem] = []
        while found.count < limit {
            let query = ["jql": openIssues(source.key), "fields": "summary,status,assignee,updated", "maxResults": "100", "startAt": "\(found.count)"]
            let json = try await get(instance.host, path: "/rest/api/2/search", query: query, headers: headers) as? [String: Any] ?? [:]
            let page = ChannelHTTP.array(json["issues"]).compactMap { issue($0, source: source, me: instance.displayName) }
            found += page
            if page.isEmpty || found.count >= (json["total"] as? Int ?? 0) { break }
        }
        return found
    }

    private static func trelloCards(_ source: WorkSource) async throws -> [WorkItem]? {
        guard let credential = WorkServiceSecrets.trelloCredential(id: source.accountId) else { return nil }
        let json = try await get(
            "https://api.trello.com",
            path: "/1/boards/\(source.key)/lists",
            query: ["cards": "open", "card_fields": "name,shortUrl,idMembers,dateLastActivity", "fields": "name"],
            headers: WorkServiceHTTP.trelloHeaders(key: credential.key, token: credential.token)
        )
        return ChannelHTTP.array(json).flatMap { list in
            ChannelHTTP.array(list["cards"]).compactMap { card -> WorkItem? in
                guard let id = card["id"] as? String, let name = card["name"] as? String else { return nil }
                return WorkItem(
                    id: "\(source.id)::\(id)",
                    sourceId: source.id,
                    key: "",
                    title: name,
                    status: list["name"] as? String ?? "",
                    assignee: "",
                    isMine: (card["idMembers"] as? [String])?.contains(source.accountId) == true,
                    updated: date(card["dateLastActivity"] as? String),
                    url: card["shortUrl"] as? String ?? ""
                )
            }
        }
    }

    private static func openIssues(_ key: String) -> String {
        "project = \"\(key)\" AND statusCategory != Done ORDER BY updated DESC"
    }

    private static func issue(_ row: [String: Any], source: WorkSource, me: String) -> WorkItem? {
        guard let key = row["key"] as? String, let fields = row["fields"] as? [String: Any] else { return nil }
        let assignee = (fields["assignee"] as? [String: Any])?["displayName"] as? String ?? ""
        return WorkItem(
            id: "\(source.id)::\(key)",
            sourceId: source.id,
            key: key,
            title: fields["summary"] as? String ?? key,
            status: (fields["status"] as? [String: Any])?["name"] as? String ?? "",
            assignee: assignee,
            isMine: assignee == me,
            updated: date(fields["updated"] as? String),
            url: "\(source.site.trimmingCharacters(in: CharacterSet(charactersIn: "/")))/browse/\(key)"
        )
    }

    private static func project(_ row: [String: Any], kind: WorkSource.Kind, accountId: String, site: String) -> WorkSource? {
        guard let key = row["key"] as? String else { return nil }
        return WorkSource(kind: kind, accountId: accountId, site: site, key: key, name: row["name"] as? String ?? key)
    }

    /// The address that accepts the token: the site itself, or Atlassian's gateway for
    /// scoped tokens. Asked first, because a search the site does not authenticate
    /// answers with an empty list rather than an error.
    private static func jiraCloudBase(_ site: JiraCloudSite, headers: [String: String]) async throws -> String {
        do {
            _ = try await get(site.url, path: "/rest/api/3/myself", query: [:], headers: headers)
            return site.url
        } catch ChannelHTTPError.http(let code, _) where (code == 401 || code == 403 || code == 404) && !site.cloudId.isEmpty {
            let gateway = "https://api.atlassian.com/ex/jira/\(site.cloudId)"
            _ = try await get(gateway, path: "/rest/api/3/myself", query: [:], headers: headers)
            return gateway
        }
    }

    private static func get(_ base: String, path: String, query: [String: String], headers: [String: String]) async throws -> Any {
        let trimmed = base.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard var components = URLComponents(string: trimmed + path) else { throw ChannelHTTPError.badURL }
        if !query.isEmpty {
            components.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        guard let url = components.url else { throw ChannelHTTPError.badURL }
        return try await WorkServiceHTTP.getJSON(url: url, headers: headers)
    }

    /// Jira writes "+0000" and Trello "Z", both with milliseconds.
    private static func date(_ raw: String?) -> Date {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSSXX"
        return raw.flatMap(formatter.date) ?? .distantPast
    }
}
