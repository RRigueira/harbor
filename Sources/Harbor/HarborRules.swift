import Foundation

/// Edit rules shared by the app and the MCP server.
enum HarborRules {
    /// Posted by the MCP server after it writes, so an open Harbor reloads.
    static let externalChange = Notification.Name("com.ruirigueira.harbor.storeChanged")

    /// A trimmed name or title, nil when nothing is left.
    static func cleaned(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func mailRule(_ text: String) -> String? {
        cleaned(text).flatMap { $0.count > 2 ? $0 : nil }
    }

    static func newTask(projectId: String, title: String, notes: String = "", sourceItemId: String? = nil) -> ProjectTask {
        ProjectTask(id: UUID().uuidString, projectId: projectId, title: title, notes: notes, status: .open, createdAt: Date(), doneAt: nil, sourceItemId: sourceItemId)
    }

    static func setting(_ status: TaskStatus, on task: ProjectTask) -> ProjectTask {
        guard task.status != status else { return task }
        var next = task
        next.status = status
        next.doneAt = status == .done ? Date() : nil
        return next
    }

    /// Harbor's own copy goes to the Trash once no row points at it.
    /// A linked original is left alone.
    static func trashCopy(
        of asset: ProjectAsset,
        store: HarborStore,
        root: URL = HarborFiles.directory,
        trash: (URL) -> Void = { try? FileManager.default.trashItem(at: $0, resultingItemURL: nil) }
    ) {
        guard asset.target.hasPrefix("/"), !store.hasAsset(target: asset.target) else { return }
        let file = URL(fileURLWithPath: asset.target)
        guard HarborFiles.isCopy(file, in: root) else { return }
        trash(file)
    }

    static func canonicalHost(_ host: String, hosts: [SSHHost]) -> String {
        if let match = hosts.first(where: { $0.matches(host) }) {
            return match.hostName ?? host
        }
        if host.contains("github") { return host.contains(".") ? host : "github.com" }
        return host
    }

    static func trackedProject(from checkout: DiscoveredCheckout, hosts: [SSHHost], accounts: [GitHubAccount]) -> TrackedProject {
        let path = URL(fileURLWithPath: checkout.path).standardizedFileURL.path
        let origin = checkout.origin
        let hostname: String
        let owner: String
        let repo: String
        let id: String
        if let origin, let originOwner = origin.owner, let originRepo = origin.repo {
            hostname = canonicalHost(origin.host ?? "github.com", hosts: hosts)
            owner = originOwner
            repo = originRepo
            id = "\(hostname)/\(owner)/\(repo)"
        } else {
            hostname = "local"
            owner = "local"
            repo = checkout.name
            id = "local:\(path)"
        }
        return TrackedProject(
            id: id,
            hostname: hostname,
            owner: owner,
            repo: repo,
            originURL: origin?.url ?? "",
            usesSSH: origin?.usesSSH ?? false,
            sshAlias: hosts.first(where: { $0.matches(origin?.host ?? hostname) })?.primaryAlias,
            account: accounts.first?.user,
            defaultBranch: nil,
            checkouts: [CheckoutInfo(path: path, branch: checkout.branch, dirty: false)],
            worktrees: [],
            localBranches: [],
            originBranches: [],
            pullRequests: [],
            lastRefresh: nil,
            stale: false,
            statusNote: nil
        )
    }
}

/// What saving the open note should do, given that someone else may have changed it.
enum NoteSave: Equatable {
    case nothing
    case save(ProjectNote)
    /// Changed elsewhere and not typed in here: show the stored text.
    case adopt(ProjectNote)
    /// Changed or deleted elsewhere while being typed in: keep the typing as a second note.
    case keepBoth(ProjectNote)
    /// Deleted elsewhere and not typed in here.
    case gone

    /// `base` is the note as last read, `stored` as it is now, nil when deleted.
    static func decide(base: ProjectNote, stored: ProjectNote?, title: String, body: String, rtf: Data?) -> NoteSave {
        let typed = base.title != title || base.body != body || base.bodyRTF != rtf
        var draft = base
        draft.title = title
        draft.body = body
        draft.bodyRTF = rtf
        draft.updatedAt = Date()
        // Text only: a date read back from the store can differ in its last bits.
        if let stored, stored.title == base.title, stored.body == base.body, stored.bodyRTF == base.bodyRTF {
            return typed ? .save(draft) : .nothing
        }
        if typed {
            if let stored, stored.title == title, stored.body == body, stored.bodyRTF == rtf { return .adopt(stored) }
            draft.id = UUID().uuidString
            draft.createdAt = draft.updatedAt
            draft.title = "\(base.displayTitle) (conflict)"
            return .keepBoth(draft)
        }
        return stored.map { .adopt($0) } ?? .gone
    }
}
