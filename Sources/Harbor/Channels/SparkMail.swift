import Foundation
import SQLite3
import zlib

/// A domain, an address or a phrase that marks mail as belonging to a project.
struct ProjectMailRule: Identifiable, Hashable, Sendable {
    var projectId: String
    var value: String

    var id: String { "\(projectId)::\(value)" }

    enum Kind {
        case domain(String)
        case address(String)
        case phrase(String)
    }

    var kind: Kind {
        let text = value.lowercased()
        if text.hasPrefix("@") { return .domain(String(text.dropFirst())) }
        if text.contains("@") { return .address(text) }
        if text.wholeMatch(of: /[a-z0-9-]+(\.[a-z0-9-]+)+/) != nil { return .domain(text) }
        return .phrase(text)
    }

    var label: String {
        switch kind {
        case .domain: "Sender domain"
        case .address: "Sender address"
        case .phrase: "Words in the mail"
        }
    }
}

/// Reads mail that Spark has already downloaded. Only messages matching a
/// project's rules leave Spark's database.
enum SparkMail {
    static let itemPrefix = "spark::"

    private static var directory: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Spark Desktop/core-data")
    }

    static var isInstalled: Bool {
        FileManager.default.fileExists(atPath: directory.appendingPathComponent("messages.sqlite").path)
    }

    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    /// The last 90 days of mail matching the rules, with the projects each belongs to.
    /// Nil when Spark could not be read, so what was imported before is kept.
    static func messages(rules: [ProjectMailRule]) -> [ChannelItem]? {
        guard isInstalled else { return nil }
        guard !rules.isEmpty else { return [] }
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_URI
        guard sqlite3_open_v2(uri("messages.sqlite"), &handle, flags, nil) == SQLITE_OK, let db = handle else {
            sqlite3_close(handle)
            return nil
        }
        defer { sqlite3_close(db) }
        // Spark writes to these while we read.
        sqlite3_busy_timeout(db, 2000)
        guard rows(db, "ATTACH DATABASE ? AS search", [uri("search_fts5.sqlite")], { _ in }) else { return nil }

        let since = String(Int(ChannelText.backfillStart.timeIntervalSince1970))
        let recent = "SELECT pk FROM messages WHERE receivedDate > CAST(? AS INTEGER) AND inDrafts = 0"
        var projects: [Int64: Set<String>] = [:]
        for rule in rules {
            let sql: String
            let values: [String]
            switch rule.kind {
            case .domain(let domain):
                sql = "\(recent) AND (lower(messageFromDomain) = ? OR lower(messageFromDomain) LIKE ?)"
                values = [since, domain, "%.\(domain)"]
            case .address(let address):
                sql = "\(recent) AND lower(messageFromMailbox || '@' || messageFromDomain) = ?"
                values = [since, address]
            case .phrase(let phrase):
                sql = "\(recent) AND pk IN (SELECT messagePk FROM search.messagesfts WHERE messagesfts MATCH ?)"
                values = [since, "\"\(phrase.replacingOccurrences(of: "\"", with: "\"\""))\""]
            }
            let done = rows(db, sql, values) { stmt in
                projects[sqlite3_column_int64(stmt, 0), default: []].insert(rule.projectId)
            }
            guard done else { return nil }
        }
        guard !projects.isEmpty else { return [] }

        // The keys are integers read from the database, so they are safe to inline.
        let keys = projects.keys.map(String.init).joined(separator: ",")
        // The search index holds lowercased text without accents, so the words shown
        // come from the message cache. Without it, Spark's own preview is used.
        var bodies: [Int64: String] = [:]
        if rows(db, "ATTACH DATABASE ? AS cache", [uri("cache.sqlite")], { _ in }) {
            _ = rows(db, "SELECT messagePk, data FROM cache.messageBodyParsedData WHERE messagePk IN (\(keys))", []) { stmt in
                if let body = parsedText(text(stmt, 1)) { bodies[sqlite3_column_int64(stmt, 0)] = body }
            }
            let missing = projects.keys.filter { bodies[$0] == nil }.map(String.init).joined(separator: ",")
            _ = rows(db, "SELECT messagePk, data FROM cache.messageBodyHtml WHERE messagePk IN (\(missing))", []) { stmt in
                let body = ChannelText.stripHTML(text(stmt, 1))
                if !body.isEmpty { bodies[sqlite3_column_int64(stmt, 0)] = String(body.prefix(4000)) }
            }
        }

        var items: [String: ChannelItem] = [:]
        let sql = "SELECT pk, messageId, conversationPk, receivedDate, messageFrom, subject, shortBody FROM messages WHERE pk IN (\(keys))"
        guard rows(db, sql, [], { stmt in
            let pk = sqlite3_column_int64(stmt, 0)
            let messageId = text(stmt, 1)
            let id = itemPrefix + (messageId.isEmpty ? String(pk) : messageId)
            // The same mail can be in two accounts.
            let ids = (projects[pk] ?? []).union(items[id]?.projectIds ?? [])
            items[id] = ChannelItem(
                id: id,
                source: .mail,
                accountId: "spark",
                conversationId: itemPrefix + text(stmt, 2),
                receivedAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 3)),
                author: name(text(stmt, 4)),
                title: text(stmt, 5),
                bodyText: tidy(bodies[pk] ?? text(stmt, 6)),
                permalink: nil,
                projectIds: ids.sorted()
            )
        }) else { return nil }
        return Array(items.values)
    }

    /// A link that opens one imported mail in Spark. The token is the account,
    /// the message ids and a CRC32 of those, as Spark writes it.
    static func link(forItem id: String) -> URL? {
        guard id.hasPrefix(itemPrefix) else { return nil }
        var handle: OpaquePointer?
        guard sqlite3_open_v2(uri("messages.sqlite"), &handle, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK,
              let db = handle
        else {
            sqlite3_close(handle)
            return nil
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 2000)
        let key = String(id.dropFirst(itemPrefix.count))
        var fields: [String] = []
        _ = rows(db, """
            SELECT json_extract(a.additionalInfo, '$.accountAddress'), m.messageId, m.gmailMessageId
            FROM messages m JOIN accounts a ON a.pk = m.accountPk
            WHERE m.messageId = ? ORDER BY m.receivedDate DESC LIMIT 1
            """, [key]) { stmt in
            let account = text(stmt, 0)
            guard !account.isEmpty else { return }
            fields = ["A:\(account)", "ID:\(text(stmt, 1).trimmingCharacters(in: CharacterSet(charactersIn: "<>")))"]
            let gmailId = text(stmt, 2)
            if !gmailId.isEmpty, gmailId != "0" { fields.append("gID:\(gmailId)") }
        }
        guard !fields.isEmpty else { return nil }
        let joined = fields.joined(separator: ";")
        let checksum = joined.utf8CString.dropLast().withUnsafeBytes {
            crc32(0, $0.bindMemory(to: Bytef.self).baseAddress, uInt($0.count))
        }
        let token = Data("\(joined);\(checksum)".utf8).base64EncodedString(options: .lineLength64Characters)
        guard let encoded = token.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { return nil }
        return URL(string: "readdle-spark://bl=\(encoded)")
    }

    /// The new text of a parsed message: its text parts up to the quoted history.
    private static func parsedText(_ json: String) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
              let parts = (object["parts"] as? [String: Any])?["value"] as? [[String: Any]]
        else { return nil }
        var found: [String] = []
        for part in parts {
            if (part["typeName"] as? String)?.contains("Quote") == true { break }
            guard let value = part["value"] as? [String: Any],
                  let string = (value["attributedText"] as? [String: Any])?["stringData"] as? String,
                  let data = Data(base64Encoded: string),
                  let decoded = String(data: data, encoding: .utf8)
            else { continue }
            let trimmed = decoded.trimmingCharacters(in: .whitespacesAndNewlines)
            // The header Outlook puts above the mail being answered.
            if !found.isEmpty, trimmed.hasPrefix("De:") || trimmed.hasPrefix("From:") { break }
            if !trimmed.isEmpty { found.append(trimmed) }
        }
        return found.isEmpty ? nil : String(found.joined(separator: "\n").prefix(4000))
    }

    /// Drops the quoted thread, leftover HTML codes and runs of blank lines.
    private static func tidy(_ body: String) -> String {
        var text = body
        for (code, character) in [("&#160;", " "), ("&nbsp;", " "), ("&amp;", "&"), ("\u{a0}", " ")] {
            text = text.replacingOccurrences(of: code, with: character)
        }
        var lines: [String] = []
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = line.trimmingCharacters(in: .whitespaces)
            // Where the mail being answered starts.
            let quoted = line.hasPrefix(">") || (line.hasPrefix("On ") && line.hasSuffix("wrote:"))
                || line.hasPrefix("De: ") || line.hasPrefix("From: ")
            if quoted && !lines.isEmpty { break }
            if !line.isEmpty { lines.append(line) }
        }
        return lines.joined(separator: "\n")
    }

    /// "Name <address>" as just the name.
    private static func name(_ from: String) -> String {
        guard let start = from.firstIndex(of: "<") else { return from }
        let name = from[..<start].trimmingCharacters(in: CharacterSet(charactersIn: " \""))
        return name.isEmpty ? String(from[from.index(after: start)...].prefix { $0 != ">" }) : name
    }

    private static func uri(_ name: String) -> String {
        directory.appendingPathComponent(name).absoluteString + "?mode=ro"
    }

    private static func text(_ stmt: OpaquePointer, _ column: Int32) -> String {
        sqlite3_column_text(stmt, column).map { String(cString: $0) } ?? ""
    }

    /// Runs a query, and reports whether it was read to the end.
    private static func rows(_ db: OpaquePointer, _ sql: String, _ values: [String], _ each: (OpaquePointer) -> Void) -> Bool {
        var handle: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &handle, nil) == SQLITE_OK, let stmt = handle else { return false }
        defer { sqlite3_finalize(stmt) }
        for (index, value) in values.enumerated() {
            sqlite3_bind_text(stmt, Int32(index + 1), value, -1, transient)
        }
        var step = sqlite3_step(stmt)
        while step == SQLITE_ROW {
            each(stmt)
            step = sqlite3_step(stmt)
        }
        return step == SQLITE_DONE
    }
}
