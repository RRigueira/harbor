import Foundation
import SQLite3

final class HarborStore: @unchecked Sendable {
    private var db: OpaquePointer?
    private let queue = DispatchQueue(label: "harbor.store")

    init() {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Harbor", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("harbor.sqlite")
        if sqlite3_open(url.path, &db) != SQLITE_OK {
            db = nil
        }
        exec("""
        CREATE TABLE IF NOT EXISTS tasks (
            id TEXT PRIMARY KEY,
            project_id TEXT NOT NULL,
            title TEXT NOT NULL,
            notes TEXT NOT NULL,
            status TEXT NOT NULL,
            created_at REAL NOT NULL,
            done_at REAL,
            source_item_id TEXT
        );
        CREATE TABLE IF NOT EXISTS items (
            id TEXT PRIMARY KEY,
            source TEXT NOT NULL,
            account_id TEXT NOT NULL,
            conversation_id TEXT NOT NULL,
            received_at REAL NOT NULL,
            author TEXT NOT NULL,
            title TEXT NOT NULL,
            body TEXT NOT NULL,
            permalink TEXT,
            project_ids TEXT NOT NULL
        );
        CREATE TABLE IF NOT EXISTS maps (
            key TEXT PRIMARY KEY,
            project_id TEXT NOT NULL
        );
        """)
    }

    func tasks(for projectId: String) -> [ProjectTask] {
        queue.sync {
            query("SELECT id, project_id, title, notes, status, created_at, done_at, source_item_id FROM tasks WHERE project_id = ? ORDER BY created_at DESC", bind: [projectId]) { stmt in
                ProjectTask(
                    id: string(stmt, 0),
                    projectId: string(stmt, 1),
                    title: string(stmt, 2),
                    notes: string(stmt, 3),
                    status: TaskStatus(rawValue: string(stmt, 4)) ?? .open,
                    createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 5)),
                    doneAt: sqlite3_column_type(stmt, 6) == SQLITE_NULL ? nil : Date(timeIntervalSince1970: sqlite3_column_double(stmt, 6)),
                    sourceItemId: optionalString(stmt, 7)
                )
            }
        }
    }

    func openTaskCount(for projectId: String) -> Int {
        tasks(for: projectId).filter { $0.status == .open }.count
    }

    func upsert(_ task: ProjectTask) {
        queue.sync {
            exec(
                "INSERT OR REPLACE INTO tasks (id, project_id, title, notes, status, created_at, done_at, source_item_id) VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
                bind: [
                    task.id,
                    task.projectId,
                    task.title,
                    task.notes,
                    task.status.rawValue,
                    task.createdAt.timeIntervalSince1970,
                    task.doneAt?.timeIntervalSince1970 ?? NSNull(),
                    task.sourceItemId ?? NSNull(),
                ]
            )
        }
    }

    func items() -> [ChannelItem] {
        queue.sync {
            query("SELECT id, source, account_id, conversation_id, received_at, author, title, body, permalink, project_ids FROM items ORDER BY received_at DESC", bind: []) { stmt in
                let ids = string(stmt, 9).split(separator: ",").map(String.init).filter { !$0.isEmpty }
                return ChannelItem(
                    id: string(stmt, 0),
                    source: ChannelSource(rawValue: string(stmt, 1)) ?? .mail,
                    accountId: string(stmt, 2),
                    conversationId: string(stmt, 3),
                    receivedAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 4)),
                    author: string(stmt, 5),
                    title: string(stmt, 6),
                    bodyText: string(stmt, 7),
                    permalink: optionalString(stmt, 8),
                    projectIds: ids
                )
            }
        }
    }

    func upsert(_ item: ChannelItem) {
        queue.sync {
            exec(
                "INSERT OR REPLACE INTO items (id, source, account_id, conversation_id, received_at, author, title, body, permalink, project_ids) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                bind: [
                    item.id,
                    item.source.rawValue,
                    item.accountId,
                    item.conversationId,
                    item.receivedAt.timeIntervalSince1970,
                    item.author,
                    item.title,
                    item.bodyText,
                    item.permalink as Any,
                    item.projectIds.joined(separator: ","),
                ]
            )
        }
    }

    func map(key: String, projectId: String) {
        queue.sync {
            exec("INSERT OR REPLACE INTO maps (key, project_id) VALUES (?, ?)", bind: [key, projectId])
        }
    }

    func mappedProject(for key: String) -> String? {
        queue.sync {
            query("SELECT project_id FROM maps WHERE key = ?", bind: [key]) { stmt in
                string(stmt, 0)
            }.first
        }
    }

    private func exec(_ sql: String, bind: [Any] = []) {
        guard let db else { return }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(stmt) }
        bindValues(stmt, bind)
        sqlite3_step(stmt)
    }

    private func query<T>(_ sql: String, bind: [Any], map: (OpaquePointer) -> T) -> [T] {
        guard let db else { return [] }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return [] }
        defer { sqlite3_finalize(stmt) }
        bindValues(stmt, bind)
        var rows: [T] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            rows.append(map(stmt))
        }
        return rows
    }

    private func bindValues(_ stmt: OpaquePointer?, _ bind: [Any]) {
        for (index, value) in bind.enumerated() {
            let i = Int32(index + 1)
            switch value {
            case let text as String:
                sqlite3_bind_text(stmt, i, text, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            case let number as Double:
                sqlite3_bind_double(stmt, i, number)
            case is NSNull:
                sqlite3_bind_null(stmt, i)
            default:
                sqlite3_bind_null(stmt, i)
            }
        }
    }

    private func string(_ stmt: OpaquePointer, _ index: Int32) -> String {
        guard let c = sqlite3_column_text(stmt, index) else { return "" }
        return String(cString: c)
    }

    private func optionalString(_ stmt: OpaquePointer, _ index: Int32) -> String? {
        guard sqlite3_column_type(stmt, index) != SQLITE_NULL else { return nil }
        return string(stmt, index)
    }
}
