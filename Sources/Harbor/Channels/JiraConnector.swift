import Foundation

enum JiraConnector {
    struct CloudIdentity: Sendable {
        var displayName: String
        var site: JiraCloudSite
    }

    struct DataCenterIdentity: Sendable {
        var displayName: String
        var host: String
    }

    static func connectCloud(email: String, token: String, site rawSite: String) async -> (account: JiraCloudAccount?, failure: String?) {
        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedEmail.isEmpty else {
            return (nil, "Paste the Atlassian account email. Harbor does not invent credentials.")
        }
        guard !trimmedToken.isEmpty else {
            return (nil, "Paste an Atlassian API token. Harbor does not invent tokens.")
        }
        guard let siteURL = WorkServiceHTTP.normalizeHTTPS(rawSite) else {
            return (nil, "Paste a Jira Cloud site URL such as https://your-domain.atlassian.net.")
        }
        do {
            let identity = try await cloudIdentity(email: trimmedEmail, token: trimmedToken, site: siteURL)
            let account = JiraCloudAccount(
                id: WorkServiceSecrets.accountId(for: trimmedEmail),
                email: trimmedEmail,
                displayName: identity.displayName,
                sites: [identity.site]
            )
            return (account, nil)
        } catch {
            return (nil, WorkServiceHTTP.explain(error, service: "Jira Cloud"))
        }
    }

    static func addCloudSite(account: JiraCloudAccount, site rawSite: String) async -> (account: JiraCloudAccount?, failure: String?) {
        guard let token = WorkServiceSecrets.jiraCloudToken(id: account.id) else {
            return (nil, "That Jira Cloud account is missing its Keychain token.")
        }
        guard let siteURL = WorkServiceHTTP.normalizeHTTPS(rawSite) else {
            return (nil, "Paste a Jira Cloud site URL such as https://your-domain.atlassian.net.")
        }
        if account.sites.contains(where: { $0.url == siteURL.absoluteString }) {
            return (account, nil)
        }
        do {
            let identity = try await cloudIdentity(email: account.email, token: token, site: siteURL)
            var next = account
            next.displayName = identity.displayName
            next.sites.append(identity.site)
            return (next, nil)
        } catch {
            return (nil, WorkServiceHTTP.explain(error, service: "Jira Cloud"))
        }
    }

    static func connectDataCenter(host rawHost: String, token: String) async -> (instance: JiraDataCenterInstance?, failure: String?) {
        let trimmedToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedToken.isEmpty else {
            return (nil, "Paste a Jira Data Center personal access token. Harbor does not invent tokens.")
        }
        guard let hostURL = WorkServiceHTTP.normalizeHTTPS(rawHost) else {
            return (nil, "Paste the Jira Data Center host, including https://.")
        }
        do {
            let identity = try await dataCenterIdentity(host: hostURL, token: trimmedToken)
            let instance = JiraDataCenterInstance(
                id: WorkServiceSecrets.instanceId(for: identity.host),
                host: identity.host,
                displayName: identity.displayName
            )
            return (instance, nil)
        } catch {
            return (nil, WorkServiceHTTP.explain(error, service: "Jira Data Center"))
        }
    }

    private static func cloudIdentity(email: String, token: String, site: URL) async throws -> CloudIdentity {
        let headers = WorkServiceHTTP.basicHeaders(email: email, token: token)
        let cloudId = await cloudId(for: site)
        do {
            let myself = try await myself(base: site, headers: headers)
            return CloudIdentity(
                displayName: displayName(from: myself, fallback: email),
                site: JiraCloudSite(
                    url: site.absoluteString,
                    cloudId: cloudId,
                    name: site.host ?? site.absoluteString
                )
            )
        } catch {
            guard !cloudId.isEmpty,
                  let scoped = URL(string: "https://api.atlassian.com/ex/jira/\(cloudId)")
            else { throw error }
            let myself = try await myself(base: scoped, headers: headers)
            return CloudIdentity(
                displayName: displayName(from: myself, fallback: email),
                site: JiraCloudSite(
                    url: site.absoluteString,
                    cloudId: cloudId,
                    name: site.host ?? site.absoluteString
                )
            )
        }
    }

    private static func dataCenterIdentity(host: URL, token: String) async throws -> DataCenterIdentity {
        let headers = WorkServiceHTTP.bearerHeaders(token)
        let myself = try await myself(base: host, headers: headers, api: "2")
        return DataCenterIdentity(
            displayName: displayName(from: myself, fallback: host.host ?? host.absoluteString),
            host: host.absoluteString
        )
    }

    private static func myself(base: URL, headers: [String: String], api: String = "3") async throws -> [String: Any] {
        guard let url = URL(string: "\(trimmedBase(base))/rest/api/\(api)/myself") else {
            throw ChannelHTTPError.badURL
        }
        let json = try await WorkServiceHTTP.getJSON(url: url, headers: headers)
        return ChannelHTTP.dictionary(json) ?? [:]
    }

    private static func cloudId(for site: URL) async -> String {
        guard let url = URL(string: "\(trimmedBase(site))/_edge/tenant_info") else { return "" }
        do {
            let json = try await ChannelHTTP.getJSON(url: url)
            return (ChannelHTTP.dictionary(json)?["cloudId"] as? String) ?? ""
        } catch {
            return ""
        }
    }

    private static func trimmedBase(_ url: URL) -> String {
        url.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    private static func displayName(from myself: [String: Any], fallback: String) -> String {
        if let name = myself["displayName"] as? String, !name.isEmpty { return name }
        if let name = myself["emailAddress"] as? String, !name.isEmpty { return name }
        if let name = myself["name"] as? String, !name.isEmpty { return name }
        return fallback
    }
}
