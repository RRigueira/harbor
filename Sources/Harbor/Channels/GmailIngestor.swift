import Foundation

enum GmailIngestor {
    static func ingest() async -> (items: [ChannelItem], note: String?) {
        guard ChannelSecrets.token(ChannelSecrets.gmailRefresh) != nil
                || ChannelSecrets.token(ChannelSecrets.gmailAccess) != nil
        else {
            return ([], nil)
        }
        do {
            let token = try await ChannelOAuth.refreshGmailAccess()
            do {
                return (try await fetch(token: token), nil)
            } catch ChannelHTTPError.http(401, _) {
                let fresh = try await ChannelOAuth.refreshGmailAccess(force: true)
                return (try await fetch(token: fresh), nil)
            }
        } catch {
            return ([], error.localizedDescription)
        }
    }

    private static func fetch(token: String) async throws -> [ChannelItem] {
        let after = Int(ChannelText.backfillStart.timeIntervalSince1970)
        var pageToken: String?
        var ids: [String] = []
        for _ in 0..<8 {
            var components = URLComponents(string: "https://gmail.googleapis.com/gmail/v1/users/me/messages")!
            var query = [
                URLQueryItem(name: "maxResults", value: "50"),
                URLQueryItem(name: "q", value: "after:\(after)"),
            ]
            if let pageToken {
                query.append(URLQueryItem(name: "pageToken", value: pageToken))
            }
            components.queryItems = query
            let json = try await ChannelHTTP.getJSON(url: components.url!, token: token)
            let dict = ChannelHTTP.dictionary(json) ?? [:]
            for row in ChannelHTTP.array(dict["messages"]) {
                if let id = row["id"] as? String { ids.append(id) }
            }
            pageToken = dict["nextPageToken"] as? String
            if pageToken == nil { break }
        }

        var items: [ChannelItem] = []
        for id in ids.prefix(200) {
            let url = URL(string: "https://gmail.googleapis.com/gmail/v1/users/me/messages/\(id)?format=full")!
            let json = try await ChannelHTTP.getJSON(url: url, token: token)
            guard let dict = ChannelHTTP.dictionary(json) else { continue }
            items.append(parse(dict, fallbackId: id))
        }
        return items
    }

    private static func parse(_ dict: [String: Any], fallbackId: String) -> ChannelItem {
        let payload = dict["payload"] as? [String: Any] ?? [:]
        let headers = ChannelHTTP.array(payload["headers"])
        func header(_ name: String) -> String {
            headers.first(where: { ($0["name"] as? String)?.caseInsensitiveCompare(name) == .orderedSame })?["value"] as? String ?? ""
        }
        let messageId = header("Message-ID").trimmingCharacters(in: CharacterSet(charactersIn: "<> "))
        let thread = (dict["threadId"] as? String) ?? fallbackId
        let internalDate = Double(dict["internalDate"] as? String ?? "") ?? Date().timeIntervalSince1970 * 1000
        let body = plainBody(payload)
        return ChannelItem(
            id: "mail::\(messageId.isEmpty ? fallbackId : messageId)",
            source: .mail,
            accountId: "gmail",
            conversationId: thread,
            receivedAt: Date(timeIntervalSince1970: internalDate / 1000),
            author: header("From").isEmpty ? "Gmail" : header("From"),
            title: header("Subject").isEmpty ? "(no subject)" : header("Subject"),
            bodyText: body,
            permalink: "https://mail.google.com/mail/u/0/#inbox/\(thread)",
            projectIds: []
        )
    }

    private static func plainBody(_ payload: [String: Any]) -> String {
        if let text = decodedPart(payload, mime: "text/plain") { return String(text.prefix(8000)) }
        if let html = decodedPart(payload, mime: "text/html") { return String(ChannelText.stripHTML(html).prefix(8000)) }
        return ""
    }

    private static func decodedPart(_ payload: [String: Any], mime: String) -> String? {
        if (payload["mimeType"] as? String) == mime,
           let data = (payload["body"] as? [String: Any])?["data"] as? String,
           let decoded = decodeBase64URL(data) {
            return decoded
        }
        for part in ChannelHTTP.array(payload["parts"]) {
            if let found = decodedPart(part, mime: mime) { return found }
        }
        return nil
    }

    private static func decodeBase64URL(_ value: String) -> String? {
        var base64 = value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        let pad = (4 - base64.count % 4) % 4
        base64.append(String(repeating: "=", count: pad))
        guard let data = Data(base64Encoded: base64) else { return nil }
        return MIMEMessage.string(data, charset: nil)
    }
}
