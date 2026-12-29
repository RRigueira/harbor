import Foundation
import SQLite3

enum AppleMailIngestor {
    struct Access: Sendable {
        var readable: Bool
        var detail: String
    }

    static func access() -> Access {
        let mail = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Mail")
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: mail.path, isDirectory: &isDir), isDir.boolValue else {
            return Access(readable: false, detail: "Mail data was not found on this Mac.")
        }
        do {
            _ = try FileManager.default.contentsOfDirectory(atPath: mail.path)
            return Access(readable: true, detail: "Apple Mail store is readable.")
        } catch {
            return Access(readable: false, detail: "Grant Full Disk Access to Harbor to read Mail.")
        }
    }

    struct Batch {
        var items: [ChannelItem] = []
        /// Highest index row read, to pass back as `afterRow`.
        var row: Int64?
        /// When the files were walked, to pass back as `modifiedSince`.
        var scan: Date?
    }

    static func ingest(afterRow: Int64?, modifiedSince: Date?) -> Batch {
        guard access().readable else { return Batch() }
        if let indexed = ingestEnvelopeIndex(afterRow: afterRow) {
            return indexed
        }
        return ingestEmlxWalk(modifiedSince: modifiedSince)
    }

    private static func mailRoot() -> URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Mail")
    }

    private static func envelopeIndexURL() -> URL? {
        let root = mailRoot()
        guard let versions = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else {
            return nil
        }
        let ranked = versions
            .filter { $0.lastPathComponent.hasPrefix("V") }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
        for version in ranked {
            let candidate = version.appendingPathComponent("MailData/Envelope Index")
            if FileManager.default.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        return nil
    }

    private static func ingestEnvelopeIndex(afterRow: Int64?) -> Batch? {
        guard let url = envelopeIndexURL() else { return nil }
        var db: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(url.path, &db, flags, nil) == SQLITE_OK, let db else {
            sqlite3_close(db)
            return nil
        }
        defer { sqlite3_close(db) }
        // Mail writes to this database while we read it.
        sqlite3_busy_timeout(db, 2000)

        // An index with no messages is not in use; read the files instead.
        guard let top = maxRow(db) else { return nil }
        // Mail numbers rows upwards. A lower top means the index was rebuilt.
        let after = afterRow.map { $0 <= top ? $0 : 0 } ?? 0

        let sql = """
        SELECT m.ROWID, m.date_received, m.subject, a.address, a.comment, mb.url
        FROM messages m
        LEFT JOIN addresses a ON m.sender = a.ROWID
        LEFT JOIN mailboxes mb ON m.mailbox = mb.ROWID
        WHERE m.date_received >= ? AND m.ROWID > ?
        ORDER BY m.ROWID ASC
        LIMIT 800
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return nil }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_double(stmt, 1, ChannelText.backfillStart.timeIntervalSince1970)
        sqlite3_bind_int64(stmt, 2, after)

        var wanted = Set<Int64>()
        var step = sqlite3_step(stmt)
        while step == SQLITE_ROW {
            wanted.insert(sqlite3_column_int64(stmt, 0))
            step = sqlite3_step(stmt)
        }
        // A busy or failed read is not the end of the mail; try again next time.
        guard step == SQLITE_DONE else { return Batch() }
        sqlite3_reset(stmt)
        guard !wanted.isEmpty else { return Batch(row: top) }

        let bodies = emlxIndex(for: wanted)
        var items: [ChannelItem] = []
        // A full batch leaves more for the next refresh.
        var readTo = wanted.count < 800 ? top : (wanted.max() ?? top)
        step = sqlite3_step(stmt)
        while step == SQLITE_ROW {
            defer { step = sqlite3_step(stmt) }
            let rowid = sqlite3_column_int64(stmt, 0)
            let received = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 1))
            let subject = column(stmt, 2)
            let address = column(stmt, 3)
            let comment = column(stmt, 4)
            let mailbox = column(stmt, 5)
            let author = comment.isEmpty ? address : "\(comment) <\(address)>"
            let parsed = bodies[rowid].flatMap(parseEmlx)
            // Mail can index a message before saving its file. Give a recent
            // one another chance rather than storing it without a body.
            if parsed == nil, received > Date().addingTimeInterval(-24 * 60 * 60) {
                readTo = min(readTo, rowid - 1)
                continue
            }
            let body = parsed?.body ?? ""
            let resolvedId = parsed?.messageId ?? "envelope-\(rowid)"
            let reply = parsed?.inReplyTo ?? ""
            let conversation = !reply.isEmpty ? reply : (address.isEmpty ? resolvedId : address.lowercased())
            let parsedSubject = parsed?.subject ?? ""
            let title: String
            if !subject.isEmpty {
                title = subject
            } else if !parsedSubject.isEmpty {
                title = parsedSubject
            } else {
                title = "(no subject)"
            }
            items.append(
                ChannelItem(
                    id: "mail::\(resolvedId)",
                    source: .mail,
                    accountId: mailbox.isEmpty ? "mail.app" : mailbox,
                    conversationId: conversation,
                    receivedAt: parsed?.date ?? received,
                    author: author.isEmpty ? (parsed?.from ?? "Mail") : author,
                    title: title,
                    bodyText: body,
                    permalink: nil,
                    projectIds: []
                )
            )
        }
        return Batch(items: items, row: step == SQLITE_DONE ? readTo : nil)
    }

    private static func maxRow(_ db: OpaquePointer) -> Int64? {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT MAX(ROWID) FROM messages", -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW, sqlite3_column_type(stmt, 0) != SQLITE_NULL else { return nil }
        return sqlite3_column_int64(stmt, 0)
    }

    private static func column(_ stmt: OpaquePointer, _ index: Int32) -> String {
        guard let c = sqlite3_column_text(stmt, index) else { return "" }
        return String(cString: c)
    }

    private static func emlxIndex(for wanted: Set<Int64>) -> [Int64: URL] {
        let root = mailRoot()
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
            return [:]
        }
        var map: [Int64: URL] = [:]
        for case let url as URL in enumerator {
            let name = url.lastPathComponent
            guard name.hasSuffix(".emlx") else { continue }
            let stem = name.replacingOccurrences(of: ".partial.emlx", with: "").replacingOccurrences(of: ".emlx", with: "")
            if let rowid = Int64(stem), wanted.contains(rowid) {
                map[rowid] = url
                if map.count == wanted.count { break }
            }
        }
        return map
    }

    private static func ingestEmlxWalk(modifiedSince: Date?) -> Batch {
        let started = Date()
        let root = mailRoot()
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return Batch() }

        var files: [(url: URL, date: Date)] = []
        for case let url as URL in enumerator {
            guard url.pathExtension == "emlx" else { continue }
            let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            guard date >= max(ChannelText.backfillStart, modifiedSince ?? .distantPast) else { continue }
            files.append((url, date))
        }
        // Oldest first, so that stopping at the limit leaves only newer files.
        files.sort { $0.date < $1.date }

        var items: [ChannelItem] = []
        var seen = Set<String>()
        var readTo = started
        for (url, date) in files {
            guard let parsed = parseEmlx(url) else { continue }
            if seen.contains(parsed.messageId) { continue }
            seen.insert(parsed.messageId)
            items.append(
                ChannelItem(
                    id: "mail::\(parsed.messageId)",
                    source: .mail,
                    accountId: "mail.app",
                    conversationId: parsed.inReplyTo.isEmpty ? parsed.messageId : parsed.inReplyTo,
                    receivedAt: parsed.date ?? date,
                    author: parsed.from.isEmpty ? "Mail" : parsed.from,
                    title: parsed.subject.isEmpty ? "(no subject)" : parsed.subject,
                    bodyText: parsed.body,
                    permalink: nil,
                    projectIds: []
                )
            )
            if items.count >= 800 {
                readTo = date
                break
            }
        }
        return Batch(items: items.sorted { $0.receivedAt > $1.receivedAt }, scan: readTo)
    }

    private struct ParsedMail {
        var messageId: String
        var inReplyTo: String
        var from: String
        var subject: String
        var date: Date?
        var body: String
    }

    private static func parseEmlx(_ url: URL) -> ParsedMail? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        guard let newline = data.firstIndex(of: 0x0A) else { return nil }
        let payload = data.suffix(from: data.index(after: newline))
        guard let raw = String(data: payload, encoding: .utf8) ?? String(data: payload, encoding: .isoLatin1) else {
            return nil
        }
        return parseRFC822(raw, fallbackId: url.path)
    }

    private static func parseRFC822(_ raw: String, fallbackId: String) -> ParsedMail {
        let unfolded = unfold(raw)
        let parts = unfolded.components(separatedBy: "\n\n")
        let headerBlock = parts.first ?? unfolded
        let bodyRaw = parts.dropFirst().joined(separator: "\n\n")
        func header(_ name: String) -> String {
            let prefix = name.lowercased() + ":"
            for line in headerBlock.split(separator: "\n", omittingEmptySubsequences: false) {
                if line.lowercased().hasPrefix(prefix) {
                    return String(line.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
                }
            }
            return ""
        }
        let messageId = header("Message-ID").trimmingCharacters(in: CharacterSet(charactersIn: "<> "))
        let body = ChannelText.stripHTML(String(bodyRaw.prefix(8000)))
        return ParsedMail(
            messageId: messageId.isEmpty ? fallbackId : messageId,
            inReplyTo: header("In-Reply-To"),
            from: header("From"),
            subject: decodeHeader(header("Subject")),
            date: parseDate(header("Date")),
            body: body
        )
    }

    private static func unfold(_ raw: String) -> String {
        raw.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\n[ \t]+", with: " ", options: .regularExpression)
    }

    private static func decodeHeader(_ value: String) -> String {
        value
    }

    private static func parseDate(_ value: String) -> Date? {
        let formats = [
            "EEE, dd MMM yyyy HH:mm:ss Z",
            "dd MMM yyyy HH:mm:ss Z",
            "EEE, dd MMM yyyy HH:mm:ss zzz",
        ]
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        for format in formats {
            formatter.dateFormat = format
            if let date = formatter.date(from: value) { return date }
        }
        return nil
    }
}
