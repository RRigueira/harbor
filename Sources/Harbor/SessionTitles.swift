import Foundation
import SQLite3

/// Most tools store no title for a session. This reads one from what the
/// session was first asked.
enum SessionTitles {
    static func needsTitle(_ title: String) -> Bool {
        title.range(of: "[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-", options: .regularExpression) != nil
    }

    static func title(for session: AISession) -> String {
        if let source = session.source {
            let found = source.pathExtension == "sqlite" ? fromDatabase(source) : fromTranscript(source)
            if let found { return found }
        }
        return "Untitled session"
    }

    private static func fromDatabase(_ url: URL) -> String? {
        var db: OpaquePointer?
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            sqlite3_close(db)
            return nil
        }
        defer { sqlite3_close(db) }
        let sql = """
        SELECT CAST(value AS TEXT) FROM cursorDiskKV
        WHERE CAST(value AS TEXT) LIKE '{"role":"user"%<user_query>%' ORDER BY rowid LIMIT 1
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW,
              let raw = sqlite3_column_text(stmt, 0),
              let json = object(String(cString: raw))
        else { return nil }
        let text = plainText(json["content"])
        guard let prompt = prompt(in: text) else { return nil }
        return text.contains("running as a subagent") ? "Subagent · \(prompt)" : prompt
    }

    private static func fromTranscript(_ url: URL) -> String? {
        var file = url
        if url.hasDirectoryPath || (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            file = url.appendingPathComponent("\(url.lastPathComponent).jsonl")
        }
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 512_000) else { return nil }
        var firstPrompt: String?
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            guard let json = object(String(line)) else { continue }
            if let named = (json["customTitle"] ?? json["aiTitle"]) as? String, !named.isEmpty {
                return named
            }
            let isUser = json["type"] as? String == "user" || json["role"] as? String == "user"
            guard firstPrompt == nil, isUser, json["isMeta"] as? Bool != true,
                  let message = json["message"] as? [String: Any]
            else { continue }
            firstPrompt = prompt(in: plainText(message["content"]))
        }
        return firstPrompt
    }

    private static func object(_ text: String) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any]
    }

    private static func plainText(_ content: Any?) -> String {
        if let text = content as? String { return text }
        let parts = content as? [[String: Any]] ?? []
        return parts.compactMap { $0["text"] as? String }.joined(separator: "\n")
    }

    /// The first line a person or parent agent wrote, without injected context.
    private static func prompt(in text: String) -> String? {
        var body = text[...]
        if let open = text.range(of: "<user_query>") {
            let end = text.range(of: "</user_query>", range: open.upperBound..<text.endIndex)?.lowerBound ?? text.endIndex
            body = text[open.upperBound..<end]
        } else if text.hasPrefix("<") {
            return nil
        }
        guard let line = body.split(whereSeparator: \.isNewline)
            .map({ $0.trimmingCharacters(in: .whitespaces) })
            .first(where: { !$0.isEmpty })
        else { return nil }
        return line.count > 80 ? String(line.prefix(80)) + "…" : line
    }
}
