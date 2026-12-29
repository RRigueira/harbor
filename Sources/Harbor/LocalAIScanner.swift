import Foundation
import SQLite3

enum LocalAIScanner {
    struct Result: Sendable {
        var sessions: [AISession]
        var skills: [AISkill]
    }

    static func scan(for project: TrackedProject) -> Result {
        let roots = folderRoots(for: project)
        var sessions = collectSessions().filter { matches($0.folder, project: project, roots: roots) }
        sessions.sort { ($0.updatedAt ?? .distantPast) > ($1.updatedAt ?? .distantPast) }
        var seen = Set<String>()
        sessions = sessions.filter { seen.insert($0.id).inserted }
        // Only the newest rows are listed, so only those are worth reading.
        for index in sessions.indices.prefix(16) where SessionTitles.needsTitle(sessions[index].title) {
            sessions[index].title = SessionTitles.title(for: sessions[index])
        }
        return Result(sessions: sessions, skills: collectSkills(for: project, roots: roots))
    }

    private static func folderRoots(for project: TrackedProject) -> [String] {
        let paths = project.checkouts.map(\.path) + project.worktrees.map(\.path)
        return Array(Set(paths.map(standardize))).filter { !$0.isEmpty }
    }

    private static func matches(_ folder: String, project: TrackedProject, roots: [String]) -> Bool {
        let path = standardize(folder)
        guard !path.isEmpty else { return false }
        if roots.contains(where: { related($0, path) }) {
            return true
        }
        guard let origin = originIdentity(startingAt: path) else { return false }
        return origin.owner.compare(project.owner, options: .caseInsensitive) == .orderedSame
            && origin.repo.compare(project.repo, options: .caseInsensitive) == .orderedSame
    }

    private static func related(_ root: String, _ path: String) -> Bool {
        root == path || path.hasPrefix(root + "/")
    }

    private static func originIdentity(startingAt path: String) -> (owner: String, repo: String)? {
        var url = URL(fileURLWithPath: path)
        let fm = FileManager.default
        while url.path != "/" {
            let git = url.appendingPathComponent(".git")
            if fm.fileExists(atPath: git.path),
               let checkout = RepoScanner.inspect(repoURL: url, gitURL: git),
               let owner = checkout.origin?.owner,
               let repo = checkout.origin?.repo {
                return (owner, repo)
            }
            url.deleteLastPathComponent()
        }
        return nil
    }

    private static func collectSessions() -> [AISession] {
        var sessions: [AISession] = []
        sessions.append(contentsOf: cursorIDESessions())
        sessions.append(contentsOf: cursorCLISessions())
        sessions.append(contentsOf: cursorTranscriptSessions())
        sessions.append(contentsOf: grokCLISessions())
        sessions.append(contentsOf: grokDaemonSessions())
        sessions.append(contentsOf: grokAgentHostSessions())
        sessions.append(contentsOf: claudeCodeSessions())
        sessions.append(contentsOf: claudeDesktopSessions())
        sessions.append(contentsOf: claudeLiveSessions())
        sessions.append(contentsOf: copilotSessions())
        sessions.append(contentsOf: factorySessions())
        return sessions
    }

    private static func collectSkills(for project: TrackedProject, roots: [String]) -> [AISkill] {
        var skills: [AISkill] = []
        let home = FileManager.default.homeDirectoryForCurrentUser
        skills.append(contentsOf: listSkills(in: home.appendingPathComponent(".cursor/skills"), tool: .cursor, scope: "global"))
        skills.append(contentsOf: listSkills(in: home.appendingPathComponent(".cursor/skills-cursor"), tool: .cursor, scope: "global"))
        skills.append(contentsOf: nestedSkills(in: home.appendingPathComponent(".cursor/plugins"), tool: .cursor, scope: "global"))
        skills.append(contentsOf: listSkills(in: home.appendingPathComponent(".grok/skills"), tool: .grok, scope: "global"))
        skills.append(contentsOf: listSkills(in: home.appendingPathComponent(".grok/managed-skills"), tool: .grok, scope: "global"))
        skills.append(contentsOf: listSkills(in: home.appendingPathComponent(".agents/skills"), tool: .grok, scope: "global"))
        skills.append(contentsOf: listSkills(in: home.appendingPathComponent(".claude/skills"), tool: .claude, scope: "global"))
        skills.append(contentsOf: nestedSkills(in: home.appendingPathComponent(".claude/plugins"), tool: .claude, scope: "global"))
        skills.append(contentsOf: listSkills(in: home.appendingPathComponent(".factory/skills"), tool: .factory, scope: "global"))

        let repoRoots = roots.isEmpty ? [project.primaryPath].compactMap { $0 } : roots
        for root in repoRoots {
            let base = URL(fileURLWithPath: root)
            skills.append(contentsOf: listSkills(in: base.appendingPathComponent(".cursor/skills"), tool: .cursor, scope: "repo"))
            skills.append(contentsOf: listSkills(in: base.appendingPathComponent(".claude/skills"), tool: .claude, scope: "repo"))
            skills.append(contentsOf: listSkills(in: base.appendingPathComponent(".agents/skills"), tool: .grok, scope: "repo"))
            skills.append(contentsOf: listSkills(in: base.appendingPathComponent(".grok/skills"), tool: .grok, scope: "repo"))
        }

        var seen = Set<String>()
        return skills.filter { seen.insert("\($0.tool.rawValue)/\($0.scope)/\($0.name)").inserted }
            .sorted { lhs, rhs in
                if lhs.scope != rhs.scope { return lhs.scope == "repo" }
                if lhs.tool != rhs.tool { return lhs.tool.label < rhs.tool.label }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
    }

    private static func cursorIDESessions() -> [AISession] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let workspaceRoot = home.appendingPathComponent("Library/Application Support/Cursor/User/workspaceStorage")
        var folders: [String: String] = [:]
        if let dirs = try? FileManager.default.contentsOfDirectory(at: workspaceRoot, includingPropertiesForKeys: nil) {
            for dir in dirs {
                let file = dir.appendingPathComponent("workspace.json")
                guard let data = try? Data(contentsOf: file),
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let folderURI = json["folder"] as? String,
                      let path = fileURIPath(folderURI)
                else { continue }
                folders[dir.lastPathComponent] = path
            }
        }

        let db = home.appendingPathComponent("Library/Application Support/Cursor/User/globalStorage/state.vscdb")
        return query(db: db, sql: "SELECT composerId, workspaceId, lastUpdatedAt, isSubagent, value FROM composerHeaders") { stmt in
            let composerId = column(stmt, 0)
            let workspaceId = column(stmt, 1)
            let updated = dateFromMillis(sqlite3_column_int64(stmt, 2))
            let isSubagent = sqlite3_column_int(stmt, 3) != 0
            if isSubagent { return nil }
            guard let folder = folders[workspaceId] ?? decodeCursorWorkspaceFallback(workspaceId) else { return nil }
            let title = composerName(column(stmt, 4)) ?? composerId
            return AISession(id: "cursor-ide-\(composerId)", tool: .cursor, title: title, folder: folder, updatedAt: updated)
        }
    }

    private static func decodeCursorWorkspaceFallback(_ workspaceId: String) -> String? {
        let projects = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".cursor/projects/\(workspaceId)")
        guard FileManager.default.fileExists(atPath: projects.path) else { return nil }
        return decodeDashEncodedFolder(workspaceId)
    }

    private static func cursorCLISessions() -> [AISession] {
        let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".cursor/chats")
        var sessions: [AISession] = []
        guard let buckets = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return [] }
        for bucket in buckets {
            guard let chats = try? FileManager.default.contentsOfDirectory(at: bucket, includingPropertiesForKeys: nil) else { continue }
            for chat in chats {
                let meta = chat.appendingPathComponent("meta.json")
                guard let json = readJSON(meta), let cwd = json["cwd"] as? String else { continue }
                let updated = dateFromMillis(int64(json["updatedAtMs"]))
                sessions.append(AISession(id: "cursor-cli-\(chat.lastPathComponent)", tool: .cursor, title: chat.lastPathComponent, folder: cwd, updatedAt: updated))
            }
        }
        return sessions
    }

    private static func cursorTranscriptSessions() -> [AISession] {
        encodedProjectSessions(
            root: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".cursor/projects"),
            child: "agent-transcripts",
            tool: .cursor,
            prefix: "cursor-transcript"
        )
    }

    private static func grokCLISessions() -> [AISession] {
        let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".grok/sessions")
        guard let dirs = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return [] }
        return dirs.compactMap { dir in
            let decoded = dir.lastPathComponent.removingPercentEncoding ?? dir.lastPathComponent
            guard decoded.hasPrefix("/") else { return nil }
            let history = dir.appendingPathComponent("prompt_history.jsonl")
            let updated = (try? FileManager.default.attributesOfItem(atPath: history.path)[.modificationDate] as? Date) ?? nil
            return AISession(id: "grok-cli-\(dir.lastPathComponent)", tool: .grok, title: URL(fileURLWithPath: decoded).lastPathComponent, folder: decoded, updatedAt: updated)
        }
    }

    private static func grokDaemonSessions() -> [AISession] {
        let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".grok/agent-host-daemon/sessions")
        guard let dirs = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return [] }
        return dirs.compactMap { dir in
            guard let json = readJSON(dir.appendingPathComponent("meta.json")) else { return nil }
            let paths = json["workspacePaths"] as? [String] ?? []
            guard let folder = paths.first else { return nil }
            let sessionId = (json["sessionId"] as? String) ?? dir.lastPathComponent
            let title = (json["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? sessionId
            let updated = dateFromMillis(int64(json["updatedAtMs"]))
            return AISession(id: "grok-daemon-\(sessionId)", tool: .grok, title: title, folder: folder, updatedAt: updated, source: dir.appendingPathComponent("session.sqlite"))
        }
    }

    private static func grokAgentHostSessions() -> [AISession] {
        encodedProjectSessions(
            root: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".grok/agent-host/projects"),
            child: "agent-transcripts",
            tool: .grok,
            prefix: "grok-host"
        )
    }

    private static func claudeCodeSessions() -> [AISession] {
        let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects")
        guard let dirs = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey]) else { return [] }
        var sessions: [AISession] = []
        for dir in dirs {
            guard (try? dir.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
                  let folder = decodeDashEncodedFolder(dir.lastPathComponent),
                  let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])
            else { continue }
            for file in files where file.pathExtension == "jsonl" {
                let updated = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
                sessions.append(AISession(
                    id: "claude-code-\(file.deletingPathExtension().lastPathComponent)",
                    tool: .claude,
                    title: file.deletingPathExtension().lastPathComponent,
                    folder: folder,
                    updatedAt: updated,
                    source: file
                ))
            }
        }
        return sessions
    }

    private static func claudeDesktopSessions() -> [AISession] {
        let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Claude/claude-code-sessions")
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else { return [] }
        var sessions: [AISession] = []
        for case let file as URL in enumerator where file.lastPathComponent.hasPrefix("local_") && file.pathExtension == "json" {
            guard let json = readJSON(file) else { continue }
            let folder = (json["cwd"] as? String)
                ?? (json["worktreePath"] as? String)
                ?? (json["originCwd"] as? String)
                ?? gitRoot(from: json["gitAnchors"])
            guard let folder else { continue }
            let sessionId = (json["sessionId"] as? String) ?? file.deletingPathExtension().lastPathComponent
            let title = (json["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? sessionId
            let updated = dateFromMillis(int64(json["lastActivityAt"]) ?? int64(json["createdAt"]))
            sessions.append(AISession(id: "claude-desktop-\(sessionId)", tool: .claude, title: title, folder: folder, updatedAt: updated))
        }
        return sessions
    }

    private static func claudeLiveSessions() -> [AISession] {
        let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/sessions")
        guard let files = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return [] }
        return files.compactMap { file in
            guard file.pathExtension == "json", let json = readJSON(file), let cwd = json["cwd"] as? String else { return nil }
            return AISession(
                id: "claude-live-\(file.deletingPathExtension().lastPathComponent)",
                tool: .claude,
                title: file.deletingPathExtension().lastPathComponent,
                folder: cwd,
                updatedAt: nil
            )
        }
    }

    private static func copilotSessions() -> [AISession] {
        let db = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".copilot/session-store.db")
        return query(db: db, sql: "SELECT id, cwd, updated_at FROM sessions") { stmt in
            let id = column(stmt, 0)
            let cwd = column(stmt, 1)
            guard !cwd.isEmpty else { return nil }
            return AISession(id: "copilot-\(id)", tool: .copilot, title: id, folder: cwd, updatedAt: parseISO(column(stmt, 2)))
        }
    }

    private static func factorySessions() -> [AISession] {
        let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".factory/sessions")
        guard let dirs = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey]) else { return [] }
        var sessions: [AISession] = []
        for dir in dirs {
            guard (try? dir.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
                  let folder = decodeDashEncodedFolder(dir.lastPathComponent),
                  let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])
            else { continue }
            for file in files where file.pathExtension == "jsonl" {
                let updated = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
                sessions.append(AISession(
                    id: "factory-\(file.deletingPathExtension().lastPathComponent)",
                    tool: .factory,
                    title: file.deletingPathExtension().lastPathComponent,
                    folder: folder,
                    updatedAt: updated,
                    source: file
                ))
            }
        }
        return sessions
    }

    private static func encodedProjectSessions(root: URL, child: String, tool: AITool, prefix: String) -> [AISession] {
        guard let dirs = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey]) else { return [] }
        var sessions: [AISession] = []
        for dir in dirs {
            guard (try? dir.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
                  let folder = decodeDashEncodedFolder(dir.lastPathComponent)
            else { continue }
            let transcripts = dir.appendingPathComponent(child)
            guard let items = try? FileManager.default.contentsOfDirectory(at: transcripts, includingPropertiesForKeys: [.contentModificationDateKey]) else { continue }
            for item in items {
                let updated = try? item.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
                sessions.append(AISession(id: "\(prefix)-\(item.lastPathComponent)", tool: tool, title: item.lastPathComponent, folder: folder, updatedAt: updated, source: item))
            }
        }
        return sessions
    }

    private static func listSkills(in directory: URL, tool: AITool, scope: String) -> [AISkill] {
        guard let items = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return [] }
        return items.compactMap { item in
            let skillFile = item.appendingPathComponent("SKILL.md")
            guard FileManager.default.fileExists(atPath: skillFile.path) else { return nil }
            return AISkill(id: "\(tool.rawValue)-\(scope)-\(item.path)", tool: tool, name: item.lastPathComponent, scope: scope)
        }
    }

    private static func nestedSkills(in directory: URL, tool: AITool, scope: String) -> [AISkill] {
        guard let enumerator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil) else { return [] }
        var skills: [AISkill] = []
        for case let file as URL in enumerator where file.lastPathComponent == "SKILL.md" {
            let name = file.deletingLastPathComponent().lastPathComponent
            skills.append(AISkill(id: "\(tool.rawValue)-\(scope)-\(file.path)", tool: tool, name: name, scope: scope))
        }
        return skills
    }

    /// The tools write a folder path with every other character than letters and
    /// digits as "-", so match by writing each directory name the same way.
    static func decodeDashEncodedFolder(_ encoded: String) -> String? {
        var remaining = encoded
        if remaining.hasPrefix("-") { remaining.removeFirst() }
        guard !remaining.isEmpty else { return nil }
        return folder(matching: remaining, under: "/")
    }

    private static func folder(matching remaining: String, under path: String) -> String? {
        guard let children = try? FileManager.default.contentsOfDirectory(atPath: path) else { return nil }
        let matches = children
            .map { (name: $0, encoded: String($0.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" })) }
            .filter { remaining == $0.encoded || remaining.hasPrefix($0.encoded + "-") }
            // Longest first; another is tried if the rest of the path is not under it.
            .sorted { ($0.encoded.count, $1.name) > ($1.encoded.count, $0.name) }
        for match in matches {
            let next = URL(fileURLWithPath: path).appendingPathComponent(match.name).path
            if remaining == match.encoded { return next }
            if let found = folder(matching: String(remaining.dropFirst(match.encoded.count + 1)), under: next) {
                return found
            }
        }
        return nil
    }

    private static func gitRoot(from value: Any?) -> String? {
        guard let anchors = value as? [[String: Any]] else { return nil }
        return anchors.compactMap { $0["gitRoot"] as? String }.first
    }

    private static func composerName(_ raw: String) -> String? {
        guard let data = raw.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let name = json["name"] as? String
        else { return nil }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func readJSON(_ url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private static func fileURIPath(_ uri: String) -> String? {
        if uri.hasPrefix("file:"), let url = URL(string: uri) {
            return url.path
        }
        return uri.hasPrefix("/") ? uri : nil
    }

    private static func standardize(_ path: String) -> String {
        URL(fileURLWithPath: path).standardizedFileURL.path
    }

    private static func query(db url: URL, sql: String, row: (OpaquePointer) -> AISession?) -> [AISession] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        var db: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(url.path, &db, flags, nil) == SQLITE_OK, let db else {
            sqlite3_close(db)
            return []
        }
        defer { sqlite3_close(db) }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return [] }
        defer { sqlite3_finalize(stmt) }
        var sessions: [AISession] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let session = row(stmt) {
                sessions.append(session)
            }
        }
        return sessions
    }

    private static func column(_ stmt: OpaquePointer, _ index: Int32) -> String {
        guard let c = sqlite3_column_text(stmt, index) else { return "" }
        return String(cString: c)
    }

    private static func dateFromMillis(_ value: Int64?) -> Date? {
        guard let value, value > 0 else { return nil }
        let seconds = value > 10_000_000_000 ? Double(value) / 1000 : Double(value)
        return Date(timeIntervalSince1970: seconds)
    }

    private static func int64(_ value: Any?) -> Int64? {
        if let number = value as? Int64 { return number }
        if let number = value as? Int { return Int64(number) }
        if let number = value as? Double { return Int64(number) }
        if let number = value as? NSNumber { return number.int64Value }
        return nil
    }

    private static func parseISO(_ value: String) -> Date? {
        if let date = ISO8601DateFormatter().date(from: value) { return date }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.date(from: value)
    }
}
