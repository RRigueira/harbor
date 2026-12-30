import AppKit
import Foundation
import Testing
@testable import Harbor

// MARK: - Isolated fixture

/// Every HarborTools value is built here with a temp store, a sibling files
/// folder, a trash closure that stays in the temp area, and a recording didWrite.
private final class ToolFixture: @unchecked Sendable {
    let root: URL
    let storeDirectory: URL
    let filesRoot: URL
    private let lock = NSLock()
    private var writeCount = 0
    private var trashedURLs: [URL] = []

    init(createStore: Bool = true) {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("harbor-tools-\(UUID().uuidString)", isDirectory: true)
        storeDirectory = root.appendingPathComponent("store", isDirectory: true)
        filesRoot = root.appendingPathComponent("files", isDirectory: true)
        try! FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try! FileManager.default.createDirectory(at: filesRoot, withIntermediateDirectories: true)
        if createStore {
            try! FileManager.default.createDirectory(at: storeDirectory, withIntermediateDirectories: true)
        }
    }

    var writes: Int {
        lock.lock()
        defer { lock.unlock() }
        return writeCount
    }

    var trashed: [URL] {
        lock.lock()
        defer { lock.unlock() }
        return trashedURLs
    }

    var tools: HarborTools {
        HarborTools(
            storeDirectory: storeDirectory,
            filesRoot: filesRoot,
            trash: { [self] url in
                lock.lock()
                trashedURLs.append(url)
                lock.unlock()
                let allowed = url.standardizedFileURL.path.hasPrefix(root.standardizedFileURL.path + "/")
                    || url.standardizedFileURL.path == root.standardizedFileURL.path
                if allowed {
                    try? FileManager.default.removeItem(at: url)
                }
            },
            didWrite: { [self] in
                lock.lock()
                writeCount += 1
                lock.unlock()
            }
        )
    }

    /// Seed helper. Always opens the test store, never the real one.
    var store: HarborStore { HarborStore(directory: storeDirectory) }

    func call(_ name: String, _ arguments: [String: JSONValue] = [:]) throws -> JSONValue {
        try tools.call(name, arguments)
    }

    func createProject(_ name: String = "Demo") throws -> String {
        let result = try call("create_project", ["name": .string(name)])
        return result.objectValue?["id"]?.stringValue ?? ""
    }
}

private func encoded(_ value: JSONValue) -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    return String(decoding: (try? encoder.encode(value)) ?? Data(), as: UTF8.self)
}

private func object(_ value: JSONValue) -> [String: JSONValue] {
    value.objectValue ?? [:]
}

private func runGit(_ arguments: [String], in directory: URL) {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
    process.arguments = arguments
    process.currentDirectoryURL = directory
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try! process.run()
    process.waitUntilExit()
    #expect(process.terminationStatus == 0)
}

private func makeGitRepo(in root: URL) -> URL {
    let repo = root.appendingPathComponent("demo-repo", isDirectory: true)
    try! FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
    runGit(["init"], in: repo)
    runGit(["remote", "add", "origin", "git@github.com:someone/demo.git"], in: repo)
    return repo
}

private func boldRTFD(_ text: String) -> Data {
    let attributed = NSAttributedString(string: text, attributes: [
        .font: NSFont.boldSystemFont(ofSize: 13),
        .foregroundColor: NSColor.labelColor,
    ])
    let range = NSRange(location: 0, length: attributed.length)
    return attributed.rtfd(from: range, documentAttributes: [.documentType: NSAttributedString.DocumentType.rtfd]) ?? Data()
}

private func seedFormattedNote(in fixture: ToolFixture, projectId: String, body: String = "Bold start") -> ProjectNote {
    let now = Date()
    let note = ProjectNote(
        id: UUID().uuidString,
        projectId: projectId,
        title: "Rich",
        body: body,
        bodyRTF: boldRTFD(body),
        createdAt: now,
        updatedAt: now
    )
    #expect(fixture.store.upsert(note))
    return note
}

private func seedMessage(
    in fixture: ToolFixture,
    id: String,
    title: String = "Hello",
    body: String = "Message body",
    projectIds: [String] = []
) {
    let item = ChannelItem(
        id: id,
        source: .mail,
        accountId: "acct",
        conversationId: "conv",
        receivedAt: Date(),
        author: "Ada",
        title: title,
        bodyText: body,
        permalink: "https://example.com/mail/1",
        projectIds: projectIds
    )
    #expect(fixture.store.upsert(item))
}

private func noteHasBold(_ data: Data?, containing snippet: String) -> Bool {
    guard let data, let rich = NoteText.rich(data) else { return false }
    var found = false
    rich.enumerateAttributes(in: NSRange(location: 0, length: rich.length)) { attributes, range, stop in
        let piece = (rich.string as NSString).substring(with: range)
        let font = attributes[.font] as? NSFont
        if piece.contains(snippet), font?.fontDescriptor.symbolicTraits.contains(.bold) == true {
            found = true
            stop.pointee = true
        }
    }
    return found
}

private func sampleNote(
    id: String = "note-1",
    title: String = "Title",
    body: String = "Body",
    rtf: Data? = nil
) -> ProjectNote {
    let stamp = Date(timeIntervalSince1970: 1_700_000_000)
    return ProjectNote(id: id, projectId: "proj", title: title, body: body, bodyRTF: rtf, createdAt: stamp, updatedAt: stamp)
}

// MARK: - Success paths

@Test func everyToolSucceedsOnItsHappyPath() throws {
    let fixture = ToolFixture()
    let tools = fixture.tools

    let created = try tools.call("create_project", ["name": "  Alpha  "])
    let projectId = object(created)["id"]?.stringValue ?? ""
    #expect(object(created)["name"]?.stringValue == "Alpha")
    #expect(!projectId.isEmpty)

    let listed = object(try tools.call("list_projects", [:]))
    #expect(listed["projects"]?.arrayValue?.contains(where: { $0.objectValue?["id"]?.stringValue == projectId }) == true)

    let renamed = try tools.call("rename_project", ["project_id": .string(projectId), "name": "Beta"])
    #expect(object(renamed)["name"]?.stringValue == "Beta")

    let repo = makeGitRepo(in: fixture.root)
    let addedRepo = try tools.call("add_repo", ["project_id": .string(projectId), "path": .string(repo.path)])
    let repoId = object(addedRepo)["repo_id"]?.stringValue ?? ""
    #expect(!repoId.isEmpty)
    #expect(object(addedRepo)["path"]?.stringValue == repo.standardizedFileURL.path)

    let emptyContext = try tools.call("get_repo_context", ["repo_id": .string(repoId)])
    #expect(object(emptyContext)["text"]?.stringValue == "")

    let savedContext = try tools.call("set_repo_context", ["repo_id": .string(repoId), "text": "Use the Makefile."])
    #expect(object(savedContext)["saved"]?.boolValue == true)
    let readContext = try tools.call("get_repo_context", ["repo_id": .string(repoId)])
    #expect(object(readContext)["text"]?.stringValue == "Use the Makefile.")

    let projectTask = try tools.call("create_task", ["project_id": .string(projectId), "title": "Ship it", "notes": "soon"])
    let taskId = object(projectTask)["id"]?.stringValue ?? ""
    #expect(object(projectTask)["status"]?.stringValue == "open")
    #expect(object(projectTask)["owner_id"]?.stringValue == projectId)

    let repoTask = try tools.call("create_task", ["repo_id": .string(repoId), "title": "Repo chore"])
    #expect(object(repoTask)["owner_id"]?.stringValue == repoId)

    let listedTasks = object(try tools.call("list_tasks", ["project_id": .string(projectId)]))
    #expect(listedTasks["tasks"]?.arrayValue?.count == 1)

    let listedRepoTasks = object(try tools.call("list_tasks", ["repo_id": .string(repoId)]))
    #expect(listedRepoTasks["tasks"]?.arrayValue?.count == 1)

    let gotTask = try tools.call("get_task", ["task_id": .string(taskId)])
    #expect(object(gotTask)["notes"]?.stringValue == "soon")

    let updatedTask = try tools.call("update_task", ["task_id": .string(taskId), "status": "done", "notes": "shipped"])
    #expect(object(updatedTask)["status"]?.stringValue == "done")
    #expect(object(updatedTask)["done_at"] != .null)
    #expect(object(updatedTask)["notes"]?.stringValue == "shipped")

    let note = try tools.call("create_note", ["project_id": .string(projectId), "title": "Plan", "body": "First"])
    let noteId = object(note)["id"]?.stringValue ?? ""
    #expect(object(note)["body"]?.stringValue == "First")
    #expect(object(note)["has_formatting"]?.boolValue == false)

    let listedNotes = object(try tools.call("list_notes", ["project_id": .string(projectId)]))
    #expect(listedNotes["notes"]?.arrayValue?.count == 1)

    let gotNote = try tools.call("get_note", ["note_id": .string(noteId)])
    let stamp = object(gotNote)["updated_at"]?.stringValue ?? ""
    #expect(!stamp.isEmpty)

    let appended = try tools.call("append_to_note", ["note_id": .string(noteId), "text": "Second"])
    #expect(object(appended)["body"]?.stringValue?.contains("Second") == true)

    let afterAppend = try tools.call("get_note", ["note_id": .string(noteId)])
    let laterStamp = object(afterAppend)["updated_at"]?.stringValue ?? ""
    let updatedNote = try tools.call("update_note", [
        "note_id": .string(noteId),
        "expected_updated_at": .string(laterStamp),
        "title": "Plan v2",
    ])
    #expect(object(updatedNote)["title"]?.stringValue == "Plan v2")

    let link = try tools.call("add_link", [
        "project_id": .string(projectId),
        "title": "Docs",
        "url": "https://example.com/docs",
    ])
    #expect(object(link)["target"]?.stringValue == "https://example.com/docs")

    let source = fixture.root.appendingPathComponent("readme.txt")
    try "hello file".write(to: source, atomically: true, encoding: .utf8)
    let addedFile = try tools.call("add_file", [
        "project_id": .string(projectId),
        "path": .string(source.path),
        "title": "Readme",
    ])
    let fileId = object(addedFile)["id"]?.stringValue ?? ""
    let copyPath = object(addedFile)["target"]?.stringValue ?? ""
    #expect(copyPath.hasPrefix(fixture.filesRoot.path))
    #expect(FileManager.default.fileExists(atPath: copyPath))

    let listedFiles = object(try tools.call("list_files", ["project_id": .string(projectId)]))
    #expect((listedFiles["files"]?.arrayValue?.count ?? 0) >= 2)

    let rule = try tools.call("add_mail_rule", ["project_id": .string(projectId), "value": "example.com"])
    #expect(object(rule)["value"]?.stringValue == "example.com")

    let described = object(try tools.call("get_project", ["project_id": .string(projectId)]))
    #expect(described["name"]?.stringValue == "Beta")
    #expect(described["mail_rules"]?.arrayValue?.contains(.string("example.com")) == true)
    #expect(described["repos"]?.arrayValue?.first?.objectValue?["repo_id"]?.stringValue == repoId)

    seedMessage(in: fixture, id: "mail::1", title: "Invoice", body: "Please pay")
    let listedMessages = object(try tools.call("list_messages", [:]))
    #expect(listedMessages["notice"]?.stringValue?.isEmpty == false)
    #expect(listedMessages["messages"]?.arrayValue?.contains(where: { $0.objectValue?["id"]?.stringValue == "mail::1" }) == true)

    let gotMessage = object(try tools.call("get_message", ["message_id": "mail::1"]))
    #expect(gotMessage["body"]?.stringValue == "Please pay")
    #expect(gotMessage["notice"]?.stringValue?.isEmpty == false)

    let filed = try tools.call("file_message", ["message_id": "mail::1", "project_id": .string(projectId)])
    #expect(object(filed)["project_id"]?.stringValue == projectId)

    let fromMessage = try tools.call("create_task", [
        "project_id": .string(projectId),
        "title": "Follow up",
        "message_id": "mail::1",
    ])
    #expect(object(fromMessage)["source_message_id"]?.stringValue == "mail::1")
    #expect(object(fromMessage)["untrusted"]?.boolValue == true)

    seedMessage(in: fixture, id: "mail::2", title: "Noise")
    let dismissed = try tools.call("dismiss_message", ["message_id": "mail::2"])
    #expect(object(dismissed)["dismissed"]?.stringValue == "mail::2")

    let removedRule = try tools.call("remove_mail_rule", ["project_id": .string(projectId), "value": "example.com"])
    #expect(object(removedRule)["removed"]?.stringValue == "example.com")

    let removedFile = try tools.call("remove_file", ["file_id": .string(fileId)])
    #expect(object(removedFile)["removed"]?.stringValue == fileId)
    #expect(fixture.trashed.contains(where: { $0.path == copyPath }))

    let removedRepo = try tools.call("remove_repo", ["project_id": .string(projectId), "repo_id": .string(repoId)])
    #expect(object(removedRepo)["removed"]?.stringValue == repoId)
    #expect(FileManager.default.fileExists(atPath: repo.path))

    let deletedTask = try tools.call("delete_task", ["task_id": .string(taskId)])
    #expect(object(deletedTask)["deleted"]?.stringValue == taskId)

    let deletedNote = try tools.call("delete_note", ["note_id": .string(noteId)])
    #expect(object(deletedNote)["deleted"]?.stringValue == noteId)

    let covered = Set(HarborTools.definitions.map(\.name))
    #expect(covered == [
        "list_projects", "get_project", "create_project", "rename_project",
        "add_repo", "remove_repo", "get_repo_context", "set_repo_context",
        "list_tasks", "get_task", "create_task", "update_task", "delete_task",
        "list_notes", "get_note", "create_note", "append_to_note", "update_note", "delete_note",
        "list_files", "add_link", "add_file", "remove_file",
        "add_mail_rule", "remove_mail_rule",
        "list_messages", "get_message", "file_message", "dismiss_message",
    ])
}

@Test func updateNoteCanReplaceAFormattedBodyWhenDiscarding() throws {
    let fixture = ToolFixture()
    let projectId = try fixture.createProject()
    let note = seedFormattedNote(in: fixture, projectId: projectId)
    let got = try fixture.call("get_note", ["note_id": .string(note.id)])
    #expect(object(got)["has_formatting"]?.boolValue == true)
    let stamp = object(got)["updated_at"]?.stringValue ?? ""
    let updated = try fixture.call("update_note", [
        "note_id": .string(note.id),
        "expected_updated_at": .string(stamp),
        "body": "plain now",
        "discard_formatting": true,
    ])
    #expect(object(updated)["body"]?.stringValue == "plain now")
    #expect(object(updated)["has_formatting"]?.boolValue == false)
}

// MARK: - Refusals

@Test func unknownIdsAreRefused() throws {
    let fixture = ToolFixture()
    let projectId = try fixture.createProject()
    #expect(throws: MCPToolError.self) { try fixture.call("get_project", ["project_id": "missing"]) }
    #expect(throws: MCPToolError.self) { try fixture.call("rename_project", ["project_id": "missing", "name": "X"]) }
    #expect(throws: MCPToolError.self) { try fixture.call("get_task", ["task_id": "missing"]) }
    #expect(throws: MCPToolError.self) { try fixture.call("update_task", ["task_id": "missing", "title": "X"]) }
    #expect(throws: MCPToolError.self) { try fixture.call("delete_task", ["task_id": "missing"]) }
    #expect(throws: MCPToolError.self) { try fixture.call("get_note", ["note_id": "missing"]) }
    #expect(throws: MCPToolError.self) {
        try fixture.call("update_note", ["note_id": "missing", "expected_updated_at": "x", "title": "X"])
    }
    #expect(throws: MCPToolError.self) { try fixture.call("delete_note", ["note_id": "missing"]) }
    #expect(throws: MCPToolError.self) { try fixture.call("append_to_note", ["note_id": "missing", "text": "x"]) }
    #expect(throws: MCPToolError.self) { try fixture.call("remove_file", ["file_id": "missing"]) }
    #expect(throws: MCPToolError.self) { try fixture.call("get_message", ["message_id": "missing"]) }
    #expect(throws: MCPToolError.self) { try fixture.call("file_message", ["message_id": "missing", "project_id": .string(projectId)]) }
    #expect(throws: MCPToolError.self) { try fixture.call("dismiss_message", ["message_id": "missing"]) }
    #expect(throws: MCPToolError.self) { try fixture.call("get_repo_context", ["repo_id": "missing"]) }
    #expect(throws: MCPToolError.self) { try fixture.call("set_repo_context", ["repo_id": "missing", "text": "x"]) }
    #expect(throws: MCPToolError.self) {
        try fixture.call("remove_repo", ["project_id": .string(projectId), "repo_id": "missing"])
    }
    #expect(throws: MCPToolError.self) { try fixture.call("list_notes", ["project_id": "missing"]) }
    #expect(throws: MCPToolError.self) { try fixture.call("list_files", ["project_id": "missing"]) }
}

@Test func emptyNamesAreRefused() throws {
    let fixture = ToolFixture()
    let projectId = try fixture.createProject()
    #expect(throws: MCPToolError.self) { try fixture.call("create_project", ["name": "   "]) }
    #expect(throws: MCPToolError.self) { try fixture.call("rename_project", ["project_id": .string(projectId), "name": "\n"]) }
    #expect(throws: MCPToolError.self) { try fixture.call("create_task", ["project_id": .string(projectId), "title": "  "]) }
    #expect(throws: MCPToolError.self) { try fixture.call("create_note", ["project_id": .string(projectId), "title": ""]) }
    #expect(throws: MCPToolError.self) {
        try fixture.call("add_link", ["project_id": .string(projectId), "title": " ", "url": "https://example.com"])
    }
}

@Test func duplicateProjectNameIsRefused() throws {
    let fixture = ToolFixture()
    _ = try fixture.createProject("Harbor")
    #expect(throws: MCPToolError.self) { try fixture.call("create_project", ["name": "harbor"]) }
}

@Test func nonHttpLinkIsRefused() throws {
    let fixture = ToolFixture()
    let projectId = try fixture.createProject()
    #expect(throws: MCPToolError.self) {
        try fixture.call("add_link", ["project_id": .string(projectId), "title": "Ftp", "url": "ftp://example.com/file"])
    }
    #expect(throws: MCPToolError.self) {
        try fixture.call("add_link", ["project_id": .string(projectId), "title": "File", "url": "file:///tmp/x"])
    }
}

@Test func addFileRefusesTheStoreFolderAndPathsInsideIt() throws {
    let fixture = ToolFixture()
    let projectId = try fixture.createProject()
    let inside = fixture.storeDirectory.appendingPathComponent("inside.txt")
    try "nope".write(to: inside, atomically: true, encoding: .utf8)
    #expect(throws: MCPToolError.self) {
        try fixture.call("add_file", ["project_id": .string(projectId), "path": .string(fixture.storeDirectory.path)])
    }
    #expect(throws: MCPToolError.self) {
        try fixture.call("add_file", ["project_id": .string(projectId), "path": .string(inside.path)])
    }
}

@Test func shortMailRuleAndMissingRuleAreRefused() throws {
    let fixture = ToolFixture()
    let projectId = try fixture.createProject()
    #expect(throws: MCPToolError.self) {
        try fixture.call("add_mail_rule", ["project_id": .string(projectId), "value": "ab"])
    }
    #expect(throws: MCPToolError.self) {
        try fixture.call("remove_mail_rule", ["project_id": .string(projectId), "value": "example.com"])
    }
}

@Test func staleExpectedUpdatedAtIsRefused() throws {
    let fixture = ToolFixture()
    let projectId = try fixture.createProject()
    let note = try fixture.call("create_note", ["project_id": .string(projectId), "title": "N", "body": "one"])
    let noteId = object(note)["id"]?.stringValue ?? ""
    #expect(throws: MCPToolError.self) {
        try fixture.call("update_note", [
            "note_id": .string(noteId),
            "expected_updated_at": "2000-01-01T00:00:00.000Z",
            "title": "changed",
        ])
    }
}

@Test func replacingAFormattedBodyWithoutDiscardIsRefused() throws {
    let fixture = ToolFixture()
    let projectId = try fixture.createProject()
    let note = seedFormattedNote(in: fixture, projectId: projectId)
    let got = try fixture.call("get_note", ["note_id": .string(note.id)])
    let stamp = object(got)["updated_at"]?.stringValue ?? ""
    #expect(object(got)["has_formatting"]?.boolValue == true)
    #expect(throws: MCPToolError.self) {
        try fixture.call("update_note", [
            "note_id": .string(note.id),
            "expected_updated_at": .string(stamp),
            "body": "plain replacement",
        ])
    }
    let still = fixture.store.note(id: note.id)
    #expect(still?.body == "Bold start")
    #expect(still?.bodyRTF != nil)
}

@Test func filingSparkMailIsRefused() throws {
    let fixture = ToolFixture()
    let projectId = try fixture.createProject()
    seedMessage(in: fixture, id: SparkMail.itemPrefix + "abc", title: "Spark mail")
    #expect(throws: MCPToolError.self) {
        try fixture.call("file_message", [
            "message_id": .string(SparkMail.itemPrefix + "abc"),
            "project_id": .string(projectId),
        ])
    }
}

@Test func taskOwnerMustBeExactlyOneOfProjectOrRepo() throws {
    let fixture = ToolFixture()
    let projectId = try fixture.createProject()
    let repo = makeGitRepo(in: fixture.root)
    let added = try fixture.call("add_repo", ["project_id": .string(projectId), "path": .string(repo.path)])
    let repoId = object(added)["repo_id"]?.stringValue ?? ""
    #expect(throws: MCPToolError.self) { try fixture.call("list_tasks", [:]) }
    #expect(throws: MCPToolError.self) {
        try fixture.call("list_tasks", ["project_id": .string(projectId), "repo_id": .string(repoId)])
    }
    #expect(throws: MCPToolError.self) { try fixture.call("create_task", ["title": "Orphan"]) }
    #expect(throws: MCPToolError.self) {
        try fixture.call("create_task", [
            "project_id": .string(projectId),
            "repo_id": .string(repoId),
            "title": "Both",
        ])
    }
}

@Test func repoContextContainingMarkersIsRefused() throws {
    let fixture = ToolFixture()
    let projectId = try fixture.createProject()
    let repo = makeGitRepo(in: fixture.root)
    let added = try fixture.call("add_repo", ["project_id": .string(projectId), "path": .string(repo.path)])
    let repoId = object(added)["repo_id"]?.stringValue ?? ""
    #expect(throws: MCPToolError.self) {
        try fixture.call("set_repo_context", [
            "repo_id": .string(repoId),
            "text": "keep <!-- harbor-context:begin --> out",
        ])
    }
}

// MARK: - Secrets

@Test func readToolsNeverReturnASecretValueOrSecretFilePath() throws {
    let fixture = ToolFixture()
    let projectId = try fixture.createProject("Secrets")
    let repo = makeGitRepo(in: fixture.root)
    let added = try fixture.call("add_repo", ["project_id": .string(projectId), "path": .string(repo.path)])
    let repoId = object(added)["repo_id"]?.stringValue ?? ""
    _ = try fixture.call("create_task", ["project_id": .string(projectId), "title": "Visible task"])
    let note = try fixture.call("create_note", ["project_id": .string(projectId), "title": "Visible note", "body": "hello"])
    let noteId = object(note)["id"]?.stringValue ?? ""
    seedMessage(in: fixture, id: "mail::secret-check", projectIds: [projectId])

    let secretValue = "SUPER_SECRET_VALUE_9f3a"
    let secretId = "secret-\(UUID().uuidString)"
    let secret = ProjectSecret(
        id: secretId,
        projectId: projectId,
        name: "deploy-key",
        kind: .file,
        fileName: "id_ed25519",
        createdAt: Date()
    )
    #expect(fixture.store.upsert(secret))
    let secretFile = ProjectSecretStore.fileURL(projectId: projectId, secretId: secretId, in: fixture.storeDirectory)
    try FileManager.default.createDirectory(at: secretFile.deletingLastPathComponent(), withIntermediateDirectories: true)
    try secretValue.write(to: secretFile, atomically: true, encoding: .utf8)

    let reads: [JSONValue] = [
        try fixture.call("list_projects", [:]),
        try fixture.call("get_project", ["project_id": .string(projectId)]),
        try fixture.call("list_tasks", ["project_id": .string(projectId)]),
        try fixture.call("get_task", ["task_id": .string(fixture.store.tasks(for: projectId)[0].id)]),
        try fixture.call("list_notes", ["project_id": .string(projectId)]),
        try fixture.call("get_note", ["note_id": .string(noteId)]),
        try fixture.call("list_files", ["project_id": .string(projectId)]),
        try fixture.call("list_messages", ["project_id": .string(projectId)]),
        try fixture.call("get_message", ["message_id": "mail::secret-check"]),
        try fixture.call("get_repo_context", ["repo_id": .string(repoId)]),
    ]

    let project = object(reads[1])
    #expect(project["secrets"]?.arrayValue?.contains(where: {
        $0.objectValue?["name"]?.stringValue == "deploy-key" && $0.objectValue?["kind"]?.stringValue == "file"
    }) == true)

    for result in reads {
        let json = encoded(result)
        #expect(!json.contains(secretValue))
        #expect(!json.contains(secretFile.path))
        #expect(!json.contains(secretFile.standardizedFileURL.path))
        #expect(!json.contains("/secrets/\(projectId)/\(secretId)"))
    }
}

// MARK: - Missing store

@Test func missingStoreFolderMakesEveryToolThrowAndCreatesNothing() throws {
    let fixture = ToolFixture(createStore: false)
    #expect(!FileManager.default.fileExists(atPath: fixture.storeDirectory.path))
    let tools = fixture.tools
    for tool in HarborTools.definitions {
        #expect(throws: MCPToolError.self) {
            try tools.call(tool.name, [:])
        }
    }
    #expect(!FileManager.default.fileExists(atPath: fixture.storeDirectory.path))
    #expect(fixture.writes == 0)
}

// MARK: - Pagination

@Test func paginationHonoursLimitAndNextCursor() throws {
    let fixture = ToolFixture()
    _ = try fixture.createProject("One")
    _ = try fixture.createProject("Two")
    _ = try fixture.createProject("Three")

    let first = object(try fixture.call("list_projects", ["limit": 2]))
    #expect(first["projects"]?.arrayValue?.count == 2)
    #expect(first["total"]?.intValue == 3)
    #expect(first["next_cursor"]?.stringValue == "2")

    let second = object(try fixture.call("list_projects", ["limit": 2, "cursor": "2"]))
    #expect(second["projects"]?.arrayValue?.count == 1)
    #expect(second["total"]?.intValue == 3)
    #expect(second["next_cursor"] == nil)

    let projectId = try fixture.createProject("Pager")
    for index in 1...3 {
        _ = try fixture.call("create_task", ["project_id": .string(projectId), "title": .string("T\(index)")])
        _ = try fixture.call("create_note", ["project_id": .string(projectId), "title": .string("N\(index)")])
        _ = try fixture.call("add_link", [
            "project_id": .string(projectId),
            "title": .string("L\(index)"),
            "url": .string("https://example.com/\(index)"),
        ])
        seedMessage(in: fixture, id: "mail::page-\(index)", title: "M\(index)", projectIds: [projectId])
    }

    let tasks = object(try fixture.call("list_tasks", ["project_id": .string(projectId), "limit": 2]))
    #expect(tasks["tasks"]?.arrayValue?.count == 2)
    #expect(tasks["next_cursor"]?.stringValue == "2")
    let moreTasks = object(try fixture.call("list_tasks", ["project_id": .string(projectId), "limit": 2, "cursor": "2"]))
    #expect(moreTasks["tasks"]?.arrayValue?.count == 1)

    let notes = object(try fixture.call("list_notes", ["project_id": .string(projectId), "limit": 2]))
    #expect(notes["notes"]?.arrayValue?.count == 2)
    #expect(notes["next_cursor"]?.stringValue == "2")

    let files = object(try fixture.call("list_files", ["project_id": .string(projectId), "limit": 2]))
    #expect(files["files"]?.arrayValue?.count == 2)
    #expect(files["next_cursor"]?.stringValue == "2")

    let messages = object(try fixture.call("list_messages", ["project_id": .string(projectId), "limit": 2]))
    #expect(messages["messages"]?.arrayValue?.count == 2)
    #expect(messages["next_cursor"]?.stringValue == "2")
}

// MARK: - Notes

@Test func appendToNoteKeepsBoldFormattingAndUpdatesThePlainBody() throws {
    let fixture = ToolFixture()
    let projectId = try fixture.createProject()
    let note = seedFormattedNote(in: fixture, projectId: projectId, body: "Bold start")
    let appended = try fixture.call("append_to_note", ["note_id": .string(note.id), "text": "plain tail"])
    #expect(object(appended)["has_formatting"]?.boolValue == true)
    #expect(object(appended)["body"]?.stringValue?.contains("Bold start") == true)
    #expect(object(appended)["body"]?.stringValue?.contains("plain tail") == true)

    let stored = fixture.store.note(id: note.id)
    #expect(stored?.body.contains("Bold start") == true)
    #expect(stored?.body.contains("plain tail") == true)
    #expect(noteHasBold(stored?.bodyRTF, containing: "Bold"))
}

// MARK: - didWrite

@Test func didWriteRunsAfterWritesAndNotAfterReadsOrFailedCalls() throws {
    let fixture = ToolFixture()
    let projectId = try fixture.createProject()
    #expect(fixture.writes == 1)

    _ = try fixture.call("list_projects", [:])
    _ = try fixture.call("get_project", ["project_id": .string(projectId)])
    _ = try fixture.call("list_tasks", ["project_id": .string(projectId)])
    _ = try fixture.call("list_notes", ["project_id": .string(projectId)])
    _ = try fixture.call("list_files", ["project_id": .string(projectId)])
    _ = try fixture.call("list_messages", [:])
    #expect(fixture.writes == 1)

    #expect(throws: MCPToolError.self) { try fixture.call("create_project", ["name": "  "]) }
    #expect(throws: MCPToolError.self) { try fixture.call("get_project", ["project_id": "missing"]) }
    #expect(throws: MCPToolError.self) { try fixture.call("delete_task", ["task_id": "missing"]) }
    #expect(fixture.writes == 1)

    _ = try fixture.call("rename_project", ["project_id": .string(projectId), "name": "Renamed"])
    #expect(fixture.writes == 2)
}

// MARK: - NoteSave.decide

@Test func noteSaveDecideNothingWhenUnchanged() {
    let base = sampleNote()
    #expect(NoteSave.decide(base: base, stored: base, title: base.title, body: base.body, rtf: base.bodyRTF) == .nothing)
}

@Test func noteSaveDecideSaveWhenTypedAndStoreMatchesBase() {
    let base = sampleNote()
    let decision = NoteSave.decide(base: base, stored: base, title: "Title", body: "Typed", rtf: nil)
    guard case .save(let draft) = decision else {
        Issue.record("expected save, got \(decision)")
        return
    }
    #expect(draft.id == base.id)
    #expect(draft.body == "Typed")
}

@Test func noteSaveDecideAdoptWhenChangedElsewhereAndNotTyped() {
    let base = sampleNote()
    var stored = base
    stored.body = "From the agent"
    stored.updatedAt = Date()
    let decision = NoteSave.decide(base: base, stored: stored, title: base.title, body: base.body, rtf: base.bodyRTF)
    #expect(decision == .adopt(stored))
}

@Test func noteSaveDecideKeepBothWhenChangedElsewhereWhileTyped() {
    let base = sampleNote(body: "Original")
    var stored = base
    stored.body = "Agent text"
    stored.updatedAt = Date()
    let decision = NoteSave.decide(base: base, stored: stored, title: "Title", body: "User typing", rtf: nil)
    guard case .keepBoth(let kept) = decision else {
        Issue.record("expected keepBoth, got \(decision)")
        return
    }
    #expect(kept.body == "User typing")
    #expect(stored.body == "Agent text")
    #expect(kept.id != stored.id)
    #expect(kept.title.contains("conflict"))
}

@Test func noteSaveDecideKeepBothWhenDeletedWhileTyped() {
    let base = sampleNote(body: "Original")
    let decision = NoteSave.decide(base: base, stored: nil, title: "Title", body: "Still typing", rtf: nil)
    guard case .keepBoth(let kept) = decision else {
        Issue.record("expected keepBoth, got \(decision)")
        return
    }
    #expect(kept.body == "Still typing")
    #expect(kept.id != base.id)
}

@Test func noteSaveDecideGoneWhenDeletedAndNotTyped() {
    let base = sampleNote()
    #expect(NoteSave.decide(base: base, stored: nil, title: base.title, body: base.body, rtf: base.bodyRTF) == .gone)
}

@Test func savingAnOpenNoteTwiceIsNotAConflict() throws {
    let fixture = ToolFixture()
    let now = Date()
    for offset in 0..<200 {
        // The app keeps the date it wrote; the store gives back its own rounding.
        let written = now.addingTimeInterval(Double(offset) * 0.0137)
        let note = ProjectNote(id: "note", projectId: "project", title: "a", body: "b", bodyRTF: nil, createdAt: written, updatedAt: written)
        #expect(fixture.store.upsert(note))
        let decision = NoteSave.decide(base: note, stored: fixture.store.note(id: "note"), title: "a", body: "typed", rtf: nil)
        guard case .save = decision else {
            Issue.record("Expected a save, got \(decision)")
            return
        }
    }
}

@Test func addFileRefusesTheStoreSpelledInAnotherCase() throws {
    let fixture = ToolFixture()
    let created = try fixture.call("create_project", ["name": "Case"])
    let projectId = try #require(created.objectValue?["id"]?.stringValue)
    let inside = fixture.storeDirectory.appendingPathComponent("inside.txt")
    try Data("x".utf8).write(to: inside)
    let shouted = fixture.storeDirectory.deletingLastPathComponent().appendingPathComponent("STORE/inside.txt")
    #expect(throws: MCPToolError.self) {
        try fixture.call("add_file", ["project_id": .string(projectId), "path": .string(shouted.path)])
    }
}

@Test func plainTypedRichTextIsNotFormatting() throws {
    let text = NSAttributedString(string: "just words\nsee https://example.com", attributes: [.font: NSFont.systemFont(ofSize: 13)])
    let data = try #require(text.rtfd(from: NSRange(location: 0, length: text.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtfd]))
    let note = ProjectNote(id: "n", projectId: "p", title: "t", body: text.string, bodyRTF: data, createdAt: Date(), updatedAt: Date())
    #expect(!NoteText.hasFormatting(note))
}
