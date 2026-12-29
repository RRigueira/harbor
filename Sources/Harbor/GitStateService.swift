import Foundation

enum GitStateService {
    static func refresh(_ project: TrackedProject) -> TrackedProject {
        var next = project
        guard let path = project.primaryPath else {
            next.stale = true
            next.statusNote = "No local checkout"
            return next
        }
        let dir = URL(fileURLWithPath: path)
        next.worktrees = worktrees(in: dir)
        next.localBranches = localBranches(in: dir)
        next.originBranches = originBranches(in: dir, project: project)
        next.defaultBranch = defaultBranch(in: dir) ?? project.defaultBranch
        next.checkouts = project.checkouts.map { checkout in
            var copy = checkout
            let checkoutDir = URL(fileURLWithPath: checkout.path)
            copy.dirty = isDirty(checkoutDir)
            copy.branch = currentBranch(checkoutDir) ?? checkout.branch
            return copy
        }
        let prs = pullRequests(project: project)
        next.statusNote = prs.note
        guard let items = prs.items else {
            // Keep the last list that loaded, marked as old.
            next.stale = true
            return next
        }
        next.pullRequests = items
        next.lastRefresh = Date()
        next.stale = false
        return next
    }

    static func worktrees(in dir: URL) -> [WorktreeInfo] {
        let git = ProcessRunner.findExecutable("git") ?? URL(fileURLWithPath: "/usr/bin/git")
        let result = ProcessRunner.run(git, arguments: ["worktree", "list", "--porcelain"], timeout: 8, currentDirectory: dir)
        guard result.ok else { return [] }
        var items: [WorktreeInfo] = []
        var path = ""
        var head = ""
        var branch: String?
        var locked = false
        var prunable = false
        func flush() {
            guard !path.isEmpty else { return }
            items.append(WorktreeInfo(path: path, head: head, branch: branch, locked: locked, prunable: prunable))
            path = ""
            head = ""
            branch = nil
            locked = false
            prunable = false
        }
        for raw in result.stdout.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(raw)
            if line.isEmpty {
                flush()
            } else if line.hasPrefix("worktree ") {
                path = String(line.dropFirst(9))
            } else if line.hasPrefix("HEAD ") {
                head = String(line.dropFirst(5))
            } else if line.hasPrefix("branch ") {
                let ref = String(line.dropFirst(7))
                branch = ref.replacingOccurrences(of: "refs/heads/", with: "")
            } else if line.hasPrefix("locked") {
                locked = true
            } else if line.hasPrefix("prunable") {
                prunable = true
            }
        }
        flush()
        return items
    }

    static func localBranches(in dir: URL) -> [BranchInfo] {
        branches(in: dir, ref: "refs/heads", kind: "local")
    }

    static func originBranches(in dir: URL, project: TrackedProject) -> [BranchInfo] {
        let tracked = branches(in: dir, ref: "refs/remotes/origin", kind: "origin")
            // origin/HEAD shortens to just "origin".
            .filter { $0.name != "HEAD" && $0.name != "origin" }
        if !tracked.isEmpty { return Array(tracked.prefix(20)) }
        return lsRemote(project: project)
    }

    private static func branches(in dir: URL, ref: String, kind: String) -> [BranchInfo] {
        let git = ProcessRunner.findExecutable("git") ?? URL(fileURLWithPath: "/usr/bin/git")
        let result = ProcessRunner.run(
            git,
            arguments: ["for-each-ref", "--sort=-committerdate", "--format=%(refname:short)%09%(committerdate:unix)%09%(upstream:short)", ref],
            timeout: 8,
            currentDirectory: dir
        )
        guard result.ok else { return [] }
        return result.stdout.split(whereSeparator: \.isNewline).prefix(20).compactMap { line in
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard let name = parts.first, !name.isEmpty else { return nil }
            let short = name.replacingOccurrences(of: "origin/", with: "")
            let date = parts.count > 1 ? TimeInterval(parts[1]).map({ Date(timeIntervalSince1970: $0) }) : nil
            let upstream = parts.count > 2 && !parts[2].isEmpty ? parts[2] : nil
            return BranchInfo(name: short, kind: kind, date: date, upstream: upstream)
        }
    }

    private static func lsRemote(project: TrackedProject) -> [BranchInfo] {
        let git = ProcessRunner.findExecutable("git") ?? URL(fileURLWithPath: "/usr/bin/git")
        let remote = project.sshAlias.map { "git@\($0):\(project.owner)/\(project.repo).git" } ?? project.originURL
        let result = ProcessRunner.run(git, arguments: ["ls-remote", "--heads", remote], timeout: 15)
        guard result.ok else { return [] }
        return result.stdout.split(whereSeparator: \.isNewline).prefix(20).compactMap { line in
            let parts = line.split(whereSeparator: \.isWhitespace)
            guard parts.count >= 2 else { return nil }
            let ref = String(parts[1]).replacingOccurrences(of: "refs/heads/", with: "")
            return BranchInfo(name: ref, kind: "origin", date: nil, upstream: nil)
        }
    }

    static func pullRequests(project: TrackedProject) -> (items: [PullRequestInfo]?, note: String?) {
        guard let gh = ProcessRunner.findExecutable("gh") else {
            return (nil, "Install GitHub CLI to load pull requests.")
        }
        var env: [String: String] = [:]
        if project.hostname != "github.com" {
            env["GH_HOST"] = project.hostname
        }
        let result = ProcessRunner.run(
            gh,
            arguments: [
                "pr", "list",
                "--repo", "\(project.hostname)/\(project.owner)/\(project.repo)",
                "--state", "open",
                "--limit", "30",
                "--json", "number,title,author,headRefName,baseRefName,updatedAt,url,isDraft",
            ],
            timeout: 15,
            extraEnvironment: env
        )
        guard result.ok, let data = result.stdout.data(using: .utf8) else {
            let err = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return (nil, err.isEmpty ? "Could not load pull requests." : err)
        }
        struct Row: Decodable {
            var number: Int
            var title: String
            var author: Author?
            var headRefName: String
            var baseRefName: String
            var updatedAt: String
            var url: String
            var isDraft: Bool
            struct Author: Decodable { var login: String? }
        }
        guard let rows = try? JSONDecoder().decode([Row].self, from: data) else {
            return (nil, "Could not read the pull request list from gh.")
        }
        return (rows.map {
            PullRequestInfo(
                number: $0.number,
                title: $0.title,
                author: $0.author?.login ?? "",
                headRefName: $0.headRefName,
                baseRefName: $0.baseRefName,
                updatedAt: $0.updatedAt,
                url: $0.url,
                isDraft: $0.isDraft
            )
        }, nil)
    }

    private static func defaultBranch(in dir: URL) -> String? {
        let git = ProcessRunner.findExecutable("git") ?? URL(fileURLWithPath: "/usr/bin/git")
        let result = ProcessRunner.run(git, arguments: ["symbolic-ref", "refs/remotes/origin/HEAD"], timeout: 4, currentDirectory: dir)
        let text = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.split(separator: "/").last.map(String.init)
    }

    private static func isDirty(_ dir: URL) -> Bool {
        let git = ProcessRunner.findExecutable("git") ?? URL(fileURLWithPath: "/usr/bin/git")
        let result = ProcessRunner.run(git, arguments: ["status", "--porcelain"], timeout: 6, currentDirectory: dir)
        return result.ok && !result.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private static func currentBranch(_ dir: URL) -> String? {
        let git = ProcessRunner.findExecutable("git") ?? URL(fileURLWithPath: "/usr/bin/git")
        let result = ProcessRunner.run(git, arguments: ["rev-parse", "--abbrev-ref", "HEAD"], timeout: 4, currentDirectory: dir)
        let text = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }
}
