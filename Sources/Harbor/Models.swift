import Foundation

enum ChannelSource: String, Codable, CaseIterable, Sendable {
    case mail
    case slack
    case teams
}

enum TaskStatus: String, Codable, Sendable {
    case open
    case done
}

struct SSHHost: Identifiable, Hashable, Sendable {
    var id: String { primaryAlias }
    var aliases: [String]
    var hostName: String?
    var user: String?
    var identityFile: String?

    var primaryAlias: String { aliases.first ?? hostName ?? "host" }

    func matches(_ hostname: String) -> Bool {
        aliases.contains { $0.caseInsensitiveCompare(hostname) == .orderedSame }
            || (hostName?.caseInsensitiveCompare(hostname) == .orderedSame)
    }

    var looksLikeGitHub: Bool {
        let haystack = (aliases + [hostName ?? ""]).joined(separator: " ").lowercased()
        return haystack.contains("github")
    }
}

struct SSHProbe: Identifiable, Hashable, Sendable {
    var id: String { alias }
    var alias: String
    var hostname: String
    var reachable: Bool
    var username: String?
    var detail: String
}

struct GitHubAccount: Identifiable, Hashable, Sendable {
    var id: String { "\(hostname)::\(user)" }
    var hostname: String
    var user: String
    var active: Bool
}

struct GitRemote: Hashable, Sendable {
    var name: String
    var url: String
    var host: String?
    var owner: String?
    var repo: String?
    var usesSSH: Bool
}

struct WorktreeInfo: Identifiable, Hashable, Sendable {
    var id: String { path }
    var path: String
    var head: String
    var branch: String?
    var locked: Bool
    var prunable: Bool
}

struct BranchInfo: Identifiable, Hashable, Sendable {
    var id: String { "\(kind)::\(name)" }
    var name: String
    var kind: String
    var date: Date?
    var upstream: String?
}

struct PullRequestInfo: Identifiable, Hashable, Sendable {
    var id: Int { number }
    var number: Int
    var title: String
    var author: String
    var headRefName: String
    var baseRefName: String
    var updatedAt: String
    var url: String
    var isDraft: Bool
}

struct CheckoutInfo: Identifiable, Hashable, Sendable {
    var id: String { path }
    var path: String
    var branch: String?
    var dirty: Bool
}

struct TrackedProject: Identifiable, Hashable, Sendable {
    var id: String
    var hostname: String
    var owner: String
    var repo: String
    var originURL: String
    var usesSSH: Bool
    var sshAlias: String?
    var account: String?
    var defaultBranch: String?
    var checkouts: [CheckoutInfo]
    var worktrees: [WorktreeInfo]
    var localBranches: [BranchInfo]
    var originBranches: [BranchInfo]
    var pullRequests: [PullRequestInfo]
    var lastRefresh: Date?
    var stale: Bool
    var statusNote: String?

    var title: String { "\(owner)/\(repo)" }

    var primaryPath: String? { checkouts.first?.path }

    var currentBranch: String? { checkouts.first?.branch }
}

struct ChannelItem: Identifiable, Hashable, Sendable {
    var id: String
    var source: ChannelSource
    var accountId: String
    var conversationId: String
    var receivedAt: Date
    var author: String
    var title: String
    var bodyText: String
    var permalink: String?
    var projectIds: [String]
}

struct ProjectTask: Identifiable, Hashable, Sendable {
    var id: String
    var projectId: String
    var title: String
    var notes: String
    var status: TaskStatus
    var createdAt: Date
    var doneAt: Date?
    var sourceItemId: String?
}

struct ConnectionStatus: Sendable {
    var grokConfigured: Bool = false
    var mailReadable: Bool = false
    var mailDetail: String = "Full Disk Access is needed to read Mail."
    var slackConfigured: Bool = false
    var teamsConfigured: Bool = false
    var ghAvailable: Bool = false
}

enum HarborLinks {
    static let issuesNew = URL(string: "https://github.com/ruirigueira/harbor/issues/new")!
    static let repo = URL(string: "https://github.com/ruirigueira/harbor")!
    static let coffee = URL(string: "https://buymeacoffee.com/ruirigueira")!
}

enum FeedbackKind: String, CaseIterable, Identifiable {
    case source = "Missing source"
    case suggestion = "Suggestion"
    case problem = "Problem"

    var id: String { rawValue }

    var githubLabel: String {
        switch self {
        case .source: "source"
        case .suggestion: "suggestion"
        case .problem: "bug"
        }
    }
}
