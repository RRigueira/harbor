import Foundation
import SQLite3

enum HarborStoreError: LocalizedError {
    case copyFailed(String)

    var errorDescription: String? {
        switch self {
        case .copyFailed(let message):
            return "Harbor could not copy the store. \(message)"
        }
    }
}

enum HarborStoreLocation {
    static let defaultsKey = "harbor.store.directory"
    static let didRelocate = Notification.Name("harbor.store.didRelocate")

    static var defaultDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Harbor", isDirectory: true)
    }

    static var directory: URL {
        if let stored = UserDefaults.standard.string(forKey: defaultsKey)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !stored.isEmpty {
            return URL(fileURLWithPath: (stored as NSString).expandingTildeInPath, isDirectory: true)
        }
        return defaultDirectory
    }

    static var isDefault: Bool {
        directory.standardizedFileURL.path == defaultDirectory.standardizedFileURL.path
    }

    static func displayPath(_ url: URL = directory) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let path = url.standardizedFileURL.path
        if path == home { return "~" }
        if path.hasPrefix(home + "/") {
            return "~" + path.dropFirst(home.count)
        }
        return path
    }
}

final class HarborStore: @unchecked Sendable {
    private var db: OpaquePointer?
    private let queue = DispatchQueue(label: "harbor.store")
    private static let registry = StoreRegistry()

    private let fixedDirectory: URL?

    /// `directory` opens that folder instead of the chosen one. A missing folder is not created.
    init(directory: URL? = nil) {
        fixedDirectory = directory
        if directory == nil {
            HarborStore.registry.add(self)
        }
        openCurrent()
    }

    private final class StoreRegistry: @unchecked Sendable {
        private let lock = NSLock()
        private let stores = NSHashTable<HarborStore>.weakObjects()

        func add(_ store: HarborStore) {
            lock.lock()
            stores.add(store)
            lock.unlock()
        }

        func live() -> [HarborStore] {
            lock.lock()
            defer { lock.unlock() }
            return stores.allObjects
        }
    }

    var isOpen: Bool {
        queue.sync { db != nil }
    }

    static func reopenAll() {
        for store in liveStores() {
            store.openCurrent()
        }
    }

    static func relocate(to folder: URL) throws -> String {
        let destination = folder.standardizedFileURL
        let current = HarborStoreLocation.directory.standardizedFileURL
        if destination.path == current.path {
            return "Harbor is already using this folder."
        }
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let stores = liveStores()
        for store in stores {
            store.checkpointAndClose()
        }
        let destinationDatabase = destination.appendingPathComponent("harbor.sqlite")
        let openingExisting = FileManager.default.fileExists(atPath: destinationDatabase.path)
        var created: [URL] = []
        do {
            if !openingExisting {
                try copyDatabase(from: current, to: destination, created: &created)
                try copyFolder(ProjectSecretStore.secretsRoot(in: current), to: ProjectSecretStore.secretsRoot(in: destination), created: &created)
                try copyFolder(NoteImageStore.notesRoot(in: current), to: NoteImageStore.notesRoot(in: destination), created: &created)
            }
            UserDefaults.standard.set(destination.path, forKey: HarborStoreLocation.defaultsKey)
            for store in stores {
                store.openCurrent()
            }
            NotificationCenter.default.post(name: HarborStoreLocation.didRelocate, object: nil)
            if openingExisting {
                return "Harbor opened the store already in that folder. The previous store stays where it was."
            }
            return "Copied the current store into that folder and opened it. The previous copy stays where it was."
        } catch {
            for url in created {
                try? FileManager.default.removeItem(at: url)
            }
            for store in stores {
                store.openCurrent()
            }
            throw HarborStoreError.copyFailed(error.localizedDescription)
        }
    }

    private static func liveStores() -> [HarborStore] {
        registry.live()
    }

    private static func copyDatabase(from sourceDir: URL, to destinationDir: URL, created: inout [URL]) throws {
        for name in ["harbor.sqlite", "harbor.sqlite-wal", "harbor.sqlite-shm"] {
            let source = sourceDir.appendingPathComponent(name)
            guard FileManager.default.fileExists(atPath: source.path) else { continue }
            let destination = destinationDir.appendingPathComponent(name)
            try FileManager.default.copyItem(at: source, to: destination)
            created.append(destination)
        }
    }

    /// Copies into a folder that may already exist, without replacing anything in it.
    private static func copyFolder(_ source: URL, to destination: URL, created: inout [URL]) throws {
        let files = FileManager.default
        var isFolder: ObjCBool = false
        guard files.fileExists(atPath: source.path, isDirectory: &isFolder) else { return }
        if !files.fileExists(atPath: destination.path) {
            created.append(destination)
            try files.copyItem(at: source, to: destination)
        } else if isFolder.boolValue {
            for name in try files.contentsOfDirectory(atPath: source.path) {
                try copyFolder(source.appendingPathComponent(name), to: destination.appendingPathComponent(name), created: &created)
            }
        }
    }

    private func checkpointAndClose() {
        queue.sync {
            guard let db else { return }
            sqlite3_wal_checkpoint_v2(db, nil, SQLITE_CHECKPOINT_TRUNCATE, nil, nil)
            sqlite3_close(db)
            self.db = nil
        }
    }

    private func openCurrent() {
        queue.sync {
            if let db {
                sqlite3_close(db)
                self.db = nil
            }
            let dir = fixedDirectory ?? HarborStoreLocation.directory
            let url = dir.appendingPathComponent("harbor.sqlite")
            if let fixedDirectory {
                guard FileManager.default.fileExists(atPath: fixedDirectory.path) else { return }
            } else if HarborStoreLocation.isDefault {
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            } else if !FileManager.default.fileExists(atPath: url.path) {
                // An unmounted drive or a moved folder.
                return
            }
            if sqlite3_open(url.path, &db) != SQLITE_OK {
                db = nil
                return
            }
            // The session and the channel pipeline each hold a connection.
            // Wait for the other one instead of dropping the write.
            sqlite3_busy_timeout(db, 5000)
            exec("CREATE TABLE IF NOT EXISTS tasks (id TEXT PRIMARY KEY, project_id TEXT NOT NULL, title TEXT NOT NULL, notes TEXT NOT NULL, status TEXT NOT NULL, created_at REAL NOT NULL, done_at REAL, source_item_id TEXT)")
            exec("CREATE TABLE IF NOT EXISTS items (id TEXT PRIMARY KEY, source TEXT NOT NULL, account_id TEXT NOT NULL, conversation_id TEXT NOT NULL, received_at REAL NOT NULL, author TEXT NOT NULL, title TEXT NOT NULL, body TEXT NOT NULL, permalink TEXT, project_ids TEXT NOT NULL)")
            exec("CREATE TABLE IF NOT EXISTS cursors (key TEXT PRIMARY KEY, value REAL NOT NULL)")
            exec("CREATE TABLE IF NOT EXISTS maps (key TEXT PRIMARY KEY, project_id TEXT NOT NULL)")
            exec("CREATE TABLE IF NOT EXISTS user_projects (id TEXT PRIMARY KEY, name TEXT NOT NULL, created_at REAL NOT NULL)")
            exec("CREATE TABLE IF NOT EXISTS user_project_repos (project_id TEXT NOT NULL, repo_id TEXT NOT NULL, checkout_path TEXT NOT NULL, PRIMARY KEY (project_id, repo_id))")
            exec("CREATE TABLE IF NOT EXISTS user_project_assets (id TEXT PRIMARY KEY, project_id TEXT NOT NULL, title TEXT NOT NULL, target TEXT NOT NULL, created_at REAL NOT NULL, channel_name TEXT)")
            exec("CREATE TABLE IF NOT EXISTS user_project_slack_channels (project_id TEXT NOT NULL, team_id TEXT NOT NULL, channel_id TEXT NOT NULL, channel_name TEXT NOT NULL, workspace_name TEXT NOT NULL, PRIMARY KEY (project_id, team_id, channel_id))")
            exec("CREATE TABLE IF NOT EXISTS user_project_notes (id TEXT PRIMARY KEY, project_id TEXT NOT NULL, title TEXT NOT NULL, body TEXT NOT NULL, created_at REAL NOT NULL, updated_at REAL NOT NULL, body_rtf BLOB)")
            exec("CREATE TABLE IF NOT EXISTS user_project_secrets (id TEXT PRIMARY KEY, project_id TEXT NOT NULL, name TEXT NOT NULL, kind TEXT NOT NULL, file_name TEXT, created_at REAL NOT NULL)")
            exec("CREATE TABLE IF NOT EXISTS user_project_work (project_id TEXT NOT NULL, id TEXT NOT NULL, kind TEXT NOT NULL, account_id TEXT NOT NULL, site TEXT NOT NULL, key TEXT NOT NULL, name TEXT NOT NULL, PRIMARY KEY (project_id, id))")
            exec("CREATE TABLE IF NOT EXISTS user_project_mail_rules (project_id TEXT NOT NULL, value TEXT NOT NULL, PRIMARY KEY (project_id, value))")
            // Kept apart from items, so importing a message again cannot bring it back.
            exec("CREATE TABLE IF NOT EXISTS dismissed (id TEXT PRIMARY KEY)")
            exec("CREATE TABLE IF NOT EXISTS grok_pending (id TEXT PRIMARY KEY)")
            addAssetChannelColumnIfNeeded()
            addNoteRTFColumnIfNeeded()
        }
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

    func task(id: String) -> ProjectTask? {
        let owner = queue.sync {
            query("SELECT project_id FROM tasks WHERE id = ?", bind: [id]) { stmt in string(stmt, 0) }.first
        }
        return owner.flatMap { tasks(for: $0).first { $0.id == id } }
    }

    func note(id: String) -> ProjectNote? {
        let owner = queue.sync {
            query("SELECT project_id FROM user_project_notes WHERE id = ?", bind: [id]) { stmt in string(stmt, 0) }.first
        }
        return owner.flatMap { notes(for: $0).first { $0.id == id } }
    }

    func asset(id: String) -> ProjectAsset? {
        let owner = queue.sync {
            query("SELECT project_id FROM user_project_assets WHERE id = ?", bind: [id]) { stmt in string(stmt, 0) }.first
        }
        return owner.flatMap { assets(for: $0).first { $0.id == id } }
    }

    func openTaskCounts() -> [String: Int] {
        queue.sync {
            let rows = query("SELECT project_id, COUNT(*) FROM tasks WHERE status = ? GROUP BY project_id", bind: [TaskStatus.open.rawValue]) { stmt in
                (string(stmt, 0), Int(sqlite3_column_int(stmt, 1)))
            }
            return Dictionary(uniqueKeysWithValues: rows)
        }
    }

    @discardableResult
    func upsert(_ task: ProjectTask) -> Bool {
        queue.sync {
            return exec(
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
            query("SELECT id, source, account_id, conversation_id, received_at, author, title, body, permalink, project_ids, id IN (SELECT id FROM dismissed) FROM items ORDER BY received_at DESC", bind: []) { stmt in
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
                    projectIds: ids,
                    dismissed: sqlite3_column_int(stmt, 10) != 0
                )
            }
        }
    }

    @discardableResult
    func dismiss(itemId: String) -> Bool {
        queue.sync {
            return exec("INSERT OR IGNORE INTO dismissed (id) VALUES (?)", bind: [itemId])
        }
    }

    func restoreDismissed() {
        queue.sync {
            _ = exec("DELETE FROM dismissed")
        }
    }

    /// An older import stored Slack ids without the workspace, so the same message
    /// can be there twice. Keeps the longer id and any project it was given.
    func removeDuplicateSlackItems() {
        let twin = "SELECT 1 FROM items other WHERE other.source = 'slack' AND other.conversation_id = items.conversation_id AND other.received_at = items.received_at"
        queue.sync {
            _ = exec("UPDATE items SET project_ids = COALESCE((SELECT other.project_ids FROM items other WHERE other.source = 'slack' AND other.conversation_id = items.conversation_id AND other.received_at = items.received_at AND other.project_ids <> '' LIMIT 1), '') WHERE source = 'slack' AND project_ids = ''")
            _ = exec("DELETE FROM items WHERE source = 'slack' AND EXISTS (\(twin) AND length(other.id) > length(items.id))")
        }
    }

    @discardableResult
    func setGrokPending(_ pending: Bool, itemId: String) -> Bool {
        queue.sync {
            return exec(pending ? "INSERT OR IGNORE INTO grok_pending (id) VALUES (?)" : "DELETE FROM grok_pending WHERE id = ?", bind: [itemId])
        }
    }

    func grokPendingIds() -> Set<String> {
        queue.sync {
            Set(query("SELECT id FROM grok_pending", bind: []) { stmt in string(stmt, 0) })
        }
    }

    /// Changes only the shown text, leaving the projects as they are now.
    func updateText(of item: ChannelItem) {
        queue.sync {
            _ = exec("UPDATE items SET author = ?, title = ?, body = ? WHERE id = ?", bind: [item.author, item.title, item.bodyText, item.id])
        }
    }

    @discardableResult
    func upsert(_ item: ChannelItem) -> Bool {
        queue.sync {
            return exec(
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

    /// Where an import stopped last time.
    func cursor(_ key: String) -> Double? {
        queue.sync {
            query("SELECT value FROM cursors WHERE key = ?", bind: [key]) { stmt in
                sqlite3_column_double(stmt, 0)
            }.first
        }
    }

    /// Every cursor that starts with `prefix`, keyed by what follows it.
    func cursors(prefix: String) -> [String: Double] {
        queue.sync {
            let rows = query("SELECT key, value FROM cursors WHERE substr(key, 1, length(?)) = ?", bind: [prefix, prefix]) { stmt in
                (String(string(stmt, 0).dropFirst(prefix.count)), sqlite3_column_double(stmt, 1))
            }
            return Dictionary(uniqueKeysWithValues: rows)
        }
    }

    func setCursor(_ key: String, to value: Double) {
        queue.sync {
            _ = exec("INSERT OR REPLACE INTO cursors (key, value) VALUES (?, ?)", bind: [key, value])
        }
    }

    func map(key: String, projectId: String) {
        queue.sync {
            _ = exec("INSERT OR REPLACE INTO maps (key, project_id) VALUES (?, ?)", bind: [key, projectId])
        }
    }

    func userProjects() -> [UserProject] {
        queue.sync {
            let rows = query("SELECT id, name FROM user_projects ORDER BY created_at ASC", bind: []) { stmt in
                (string(stmt, 0), string(stmt, 1))
            }
            let memberships = query("SELECT project_id, repo_id FROM user_project_repos", bind: []) { stmt in
                (string(stmt, 0), string(stmt, 1))
            }
            return rows.map { id, name in
                UserProject(id: id, name: name, repoIds: memberships.filter { $0.0 == id }.map(\.1))
            }
        }
    }

    func memberships() -> [ProjectMembership] {
        queue.sync {
            query("SELECT project_id, repo_id, checkout_path FROM user_project_repos", bind: []) { stmt in
                ProjectMembership(projectId: string(stmt, 0), repoId: string(stmt, 1), checkoutPath: string(stmt, 2))
            }
        }
    }

    @discardableResult
    func insertProject(id: String, name: String) -> Bool {
        queue.sync {
            return exec(
                "INSERT INTO user_projects (id, name, created_at) VALUES (?, ?, ?)",
                bind: [id, name, Date().timeIntervalSince1970]
            )
        }
    }

    @discardableResult
    func renameProject(id: String, name: String) -> Bool {
        queue.sync {
            return exec("UPDATE user_projects SET name = ? WHERE id = ?", bind: [name, id])
        }
    }

    func deleteProject(id: String) {
        queue.sync {
            exec("DELETE FROM tasks WHERE project_id = ?", bind: [id])
            exec("DELETE FROM user_project_repos WHERE project_id = ?", bind: [id])
            exec("DELETE FROM user_project_assets WHERE project_id = ?", bind: [id])
            exec("DELETE FROM user_project_slack_channels WHERE project_id = ?", bind: [id])
            exec("DELETE FROM user_project_work WHERE project_id = ?", bind: [id])
            exec("DELETE FROM user_project_mail_rules WHERE project_id = ?", bind: [id])
            exec("DELETE FROM user_project_notes WHERE project_id = ?", bind: [id])
            exec("DELETE FROM user_project_secrets WHERE project_id = ?", bind: [id])
            exec("DELETE FROM user_projects WHERE id = ?", bind: [id])
        }
    }

    /// Whether any project still has a row pointing here.
    func hasAsset(target: String) -> Bool {
        queue.sync {
            !query("SELECT 1 FROM user_project_assets WHERE target = ? LIMIT 1", bind: [target]) { _ in true }.isEmpty
        }
    }

    func assets(for projectId: String) -> [ProjectAsset] {
        queue.sync {
            query(
                "SELECT id, project_id, title, target, created_at, channel_name FROM user_project_assets WHERE project_id = ? ORDER BY created_at DESC",
                bind: [projectId]
            ) { stmt in
                ProjectAsset(
                    id: string(stmt, 0),
                    projectId: string(stmt, 1),
                    title: string(stmt, 2),
                    target: string(stmt, 3),
                    createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 4)),
                    channelName: optionalString(stmt, 5)
                )
            }
        }
    }

    @discardableResult
    func upsert(_ asset: ProjectAsset) -> Bool {
        queue.sync {
            return exec(
                "INSERT OR REPLACE INTO user_project_assets (id, project_id, title, target, created_at, channel_name) VALUES (?, ?, ?, ?, ?, ?)",
                bind: [
                    asset.id,
                    asset.projectId,
                    asset.title,
                    asset.target,
                    asset.createdAt.timeIntervalSince1970,
                    asset.channelName ?? NSNull(),
                ]
            )
        }
    }

    @discardableResult
    func deleteAsset(id: String) -> Bool {
        queue.sync {
            return exec("DELETE FROM user_project_assets WHERE id = ?", bind: [id])
        }
    }

    @discardableResult
    func deleteTask(id: String) -> Bool {
        queue.sync {
            return exec("DELETE FROM tasks WHERE id = ?", bind: [id])
        }
    }

    func notes(for projectId: String) -> [ProjectNote] {
        queue.sync {
            query(
                "SELECT id, project_id, title, body, created_at, updated_at, body_rtf FROM user_project_notes WHERE project_id = ? ORDER BY updated_at DESC",
                bind: [projectId]
            ) { stmt in
                ProjectNote(
                    id: string(stmt, 0),
                    projectId: string(stmt, 1),
                    title: string(stmt, 2),
                    body: string(stmt, 3),
                    bodyRTF: blob(stmt, 6),
                    createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 4)),
                    updatedAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 5))
                )
            }
        }
    }

    /// Returns false when the note did not reach the database.
    @discardableResult
    func upsert(_ note: ProjectNote) -> Bool {
        queue.sync {
            exec(
                "INSERT OR REPLACE INTO user_project_notes (id, project_id, title, body, created_at, updated_at, body_rtf) VALUES (?, ?, ?, ?, ?, ?, ?)",
                bind: [
                    note.id,
                    note.projectId,
                    note.title,
                    note.body,
                    note.createdAt.timeIntervalSince1970,
                    note.updatedAt.timeIntervalSince1970,
                    note.bodyRTF ?? NSNull(),
                ]
            )
        }
    }

    @discardableResult
    func deleteNote(id: String) -> Bool {
        queue.sync {
            return exec("DELETE FROM user_project_notes WHERE id = ?", bind: [id])
        }
    }

    func secrets(for projectId: String) -> [ProjectSecret] {
        queue.sync {
            query(
                "SELECT id, project_id, name, kind, file_name, created_at FROM user_project_secrets WHERE project_id = ? ORDER BY name ASC",
                bind: [projectId]
            ) { stmt in
                ProjectSecret(
                    id: string(stmt, 0),
                    projectId: string(stmt, 1),
                    name: string(stmt, 2),
                    kind: ProjectSecretKind(rawValue: string(stmt, 3)) ?? .string,
                    fileName: optionalString(stmt, 4),
                    createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 5))
                )
            }
        }
    }

    @discardableResult
    func upsert(_ secret: ProjectSecret) -> Bool {
        queue.sync {
            exec(
                "INSERT OR REPLACE INTO user_project_secrets (id, project_id, name, kind, file_name, created_at) VALUES (?, ?, ?, ?, ?, ?)",
                bind: [
                    secret.id,
                    secret.projectId,
                    secret.name,
                    secret.kind.rawValue,
                    secret.fileName ?? NSNull(),
                    secret.createdAt.timeIntervalSince1970,
                ]
            )
        }
    }

    func deleteSecret(id: String) {
        queue.sync {
            _ = exec("DELETE FROM user_project_secrets WHERE id = ?", bind: [id])
        }
    }

    func slackChannels(for projectId: String) -> [ProjectSlackChannel] {
        queue.sync {
            query(
                "SELECT project_id, team_id, channel_id, channel_name, workspace_name FROM user_project_slack_channels WHERE project_id = ? ORDER BY workspace_name ASC, channel_name ASC",
                bind: [projectId]
            ) { stmt in
                ProjectSlackChannel(
                    projectId: string(stmt, 0),
                    teamId: string(stmt, 1),
                    channelId: string(stmt, 2),
                    channelName: string(stmt, 3),
                    workspaceName: string(stmt, 4)
                )
            }
        }
    }

    func linkedSlackChannels() -> [ProjectSlackChannel] {
        queue.sync {
            query(
                "SELECT project_id, team_id, channel_id, channel_name, workspace_name FROM user_project_slack_channels",
                bind: []
            ) { stmt in
                ProjectSlackChannel(
                    projectId: string(stmt, 0),
                    teamId: string(stmt, 1),
                    channelId: string(stmt, 2),
                    channelName: string(stmt, 3),
                    workspaceName: string(stmt, 4)
                )
            }
        }
    }

    func linkSlackChannel(_ channel: ProjectSlackChannel) {
        queue.sync {
            _ = exec(
                "INSERT OR REPLACE INTO user_project_slack_channels (project_id, team_id, channel_id, channel_name, workspace_name) VALUES (?, ?, ?, ?, ?)",
                bind: [channel.projectId, channel.teamId, channel.channelId, channel.channelName, channel.workspaceName]
            )
        }
    }

    func unlinkSlackChannel(projectId: String, teamId: String, channelId: String) {
        queue.sync {
            _ = exec(
                "DELETE FROM user_project_slack_channels WHERE project_id = ? AND team_id = ? AND channel_id = ?",
                bind: [projectId, teamId, channelId]
            )
        }
    }

    func mailRules() -> [ProjectMailRule] {
        queue.sync {
            query("SELECT project_id, value FROM user_project_mail_rules ORDER BY value ASC", bind: []) { stmt in
                ProjectMailRule(projectId: string(stmt, 0), value: string(stmt, 1))
            }
        }
    }

    @discardableResult
    func addMailRule(_ rule: ProjectMailRule) -> Bool {
        queue.sync {
            return exec("INSERT OR IGNORE INTO user_project_mail_rules (project_id, value) VALUES (?, ?)", bind: [rule.projectId, rule.value])
        }
    }

    @discardableResult
    func removeMailRule(_ rule: ProjectMailRule) -> Bool {
        queue.sync {
            return exec("DELETE FROM user_project_mail_rules WHERE project_id = ? AND value = ?", bind: [rule.projectId, rule.value])
        }
    }

    func deleteItem(id: String) {
        queue.sync {
            _ = exec("DELETE FROM items WHERE id = ?", bind: [id])
        }
    }

    func workSources(for projectId: String) -> [WorkSource] {
        queue.sync {
            query(
                "SELECT kind, account_id, site, key, name FROM user_project_work WHERE project_id = ? ORDER BY kind ASC, name ASC",
                bind: [projectId]
            ) { stmt in
                WorkSource(
                    kind: WorkSource.Kind(rawValue: string(stmt, 0)) ?? .trello,
                    accountId: string(stmt, 1),
                    site: string(stmt, 2),
                    key: string(stmt, 3),
                    name: string(stmt, 4)
                )
            }
        }
    }

    func linkWork(_ source: WorkSource, projectId: String) {
        queue.sync {
            _ = exec(
                "INSERT OR REPLACE INTO user_project_work (project_id, id, kind, account_id, site, key, name) VALUES (?, ?, ?, ?, ?, ?, ?)",
                bind: [projectId, source.id, source.kind.rawValue, source.accountId, source.site, source.key, source.name]
            )
        }
    }

    func unlinkWork(_ source: WorkSource, projectId: String) {
        queue.sync {
            _ = exec("DELETE FROM user_project_work WHERE project_id = ? AND id = ?", bind: [projectId, source.id])
        }
    }

    @discardableResult
    func addRepo(projectId: String, repoId: String, checkoutPath: String) -> Bool {
        queue.sync {
            return exec(
                "INSERT OR REPLACE INTO user_project_repos (project_id, repo_id, checkout_path) VALUES (?, ?, ?)",
                bind: [projectId, repoId, checkoutPath]
            )
        }
    }

    @discardableResult
    func removeRepo(projectId: String, repoId: String) -> Bool {
        queue.sync {
            return exec("DELETE FROM user_project_repos WHERE project_id = ? AND repo_id = ?", bind: [projectId, repoId])
        }
    }

    func mappedProject(for key: String) -> String? {
        queue.sync {
            query("SELECT project_id FROM maps WHERE key = ?", bind: [key]) { stmt in
                string(stmt, 0)
            }.first
        }
    }

    private func addAssetChannelColumnIfNeeded() {
        let columns = query("PRAGMA table_info(user_project_assets)", bind: []) { stmt in
            string(stmt, 1)
        }
        if !columns.contains("channel_name") {
            exec("ALTER TABLE user_project_assets ADD COLUMN channel_name TEXT")
        }
    }

    private func addNoteRTFColumnIfNeeded() {
        let columns = query("PRAGMA table_info(user_project_notes)", bind: []) { stmt in
            string(stmt, 1)
        }
        if !columns.contains("body_rtf") {
            exec("ALTER TABLE user_project_notes ADD COLUMN body_rtf BLOB")
        }
    }

    @discardableResult
    private func exec(_ sql: String, bind: [Any] = []) -> Bool {
        guard let db else { return false }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return false }
        defer { sqlite3_finalize(stmt) }
        bindValues(stmt, bind)
        return sqlite3_step(stmt) == SQLITE_DONE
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
            case let data as Data:
                _ = data.withUnsafeBytes { raw in
                    sqlite3_bind_blob(stmt, i, raw.baseAddress, Int32(data.count), unsafeBitCast(-1, to: sqlite3_destructor_type.self))
                }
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

    private func blob(_ stmt: OpaquePointer, _ index: Int32) -> Data? {
        guard sqlite3_column_type(stmt, index) != SQLITE_NULL else { return nil }
        guard let bytes = sqlite3_column_blob(stmt, index) else { return Data() }
        return Data(bytes: bytes, count: Int(sqlite3_column_bytes(stmt, index)))
    }
}
