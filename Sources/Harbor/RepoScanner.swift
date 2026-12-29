import Foundation

enum RepoScanner {
    static let skipNames: Set<String> = [
        "node_modules", "Pods", "vendor", "Carthage", "DerivedData",
        ".build", "build", "dist", ".next", ".turbo", ".cache",
        ".git", ".svn", ".hg", "xcuserdata", ".swiftpm", "Coverage",
        "Library", ".Trash",
    ]

    static func defaultRoots() -> [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let candidates = [
            home.appendingPathComponent("Projects"),
            URL(fileURLWithPath: "/Volumes/Lexar/Projects"),
        ]
        return candidates.filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    static func scan(roots: [URL], maxDepth: Int = 3) -> [DiscoveredCheckout] {
        var seen = Set<String>()
        var found: [DiscoveredCheckout] = []
        for root in roots {
            walk(root, depth: 0, maxDepth: maxDepth, seen: &seen, found: &found)
        }
        return found
    }

    private static func walk(_ url: URL, depth: Int, maxDepth: Int, seen: inout Set<String>, found: inout [DiscoveredCheckout]) {
        guard depth <= maxDepth else { return }
        let git = url.appendingPathComponent(".git")
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: git.path, isDirectory: &isDir) {
            let path = url.standardizedFileURL.path
            if seen.insert(path).inserted, let checkout = inspect(repoURL: url, gitURL: git) {
                found.append(checkout)
            }
            return
        }
        guard let children = try? FileManager.default.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return }
        for child in children {
            let name = child.lastPathComponent
            guard !skipNames.contains(name) else { continue }
            let isDirectory = (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if isDirectory {
                walk(child, depth: depth + 1, maxDepth: maxDepth, seen: &seen, found: &found)
            }
        }
    }

    static func isGitCheckout(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        let git = url.appendingPathComponent(".git")
        return FileManager.default.fileExists(atPath: git.path, isDirectory: &isDirectory)
    }

    static func inspectCheckout(at url: URL) -> DiscoveredCheckout? {
        let standardized = url.standardizedFileURL
        guard isGitCheckout(standardized) else { return nil }
        return inspect(repoURL: standardized, gitURL: standardized.appendingPathComponent(".git"))
    }

    static func inspect(repoURL: URL, gitURL: URL) -> DiscoveredCheckout? {
        let gitDir = resolveGitDir(gitURL)
        let configText = (try? String(contentsOf: commonGitDir(gitDir).appendingPathComponent("config"), encoding: .utf8)) ?? ""
        let remotes = parseRemotes(configText)
        let origin = remotes.first(where: { $0.name == "origin" }) ?? remotes.first
        let branch = currentBranch(gitDir: gitDir)
        return DiscoveredCheckout(
            path: repoURL.path,
            name: repoURL.lastPathComponent,
            branch: branch,
            origin: origin,
            remotes: remotes
        )
    }

    private static func parseRemotes(_ text: String) -> [GitRemote] {
        var remotes: [GitRemote] = []
        var current: String?
        var url: String?
        func flush() {
            if let current, let url {
                remotes.append(GitRemoteParser.parse(name: current, url: url))
            }
            current = nil
            url = nil
        }
        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[remote ") {
                flush()
                current = line.dropFirst(8).trimmingCharacters(in: CharacterSet(charactersIn: "]\""))
            } else if line.hasPrefix("url"), current != nil {
                url = line.split(separator: "=", maxSplits: 1).last?.trimmingCharacters(in: .whitespaces)
            }
        }
        flush()
        return remotes
    }

    private static func commonGitDir(_ gitDir: URL) -> URL {
        guard let text = try? String(contentsOf: gitDir.appendingPathComponent("commondir"), encoding: .utf8) else { return gitDir }
        let path = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if path.hasPrefix("/") { return URL(fileURLWithPath: path) }
        return gitDir.appendingPathComponent(path).standardizedFileURL
    }

    private static func resolveGitDir(_ gitURL: URL) -> URL {
        var isDirectory: ObjCBool = false
        FileManager.default.fileExists(atPath: gitURL.path, isDirectory: &isDirectory)
        if isDirectory.boolValue { return gitURL }
        guard let text = try? String(contentsOf: gitURL, encoding: .utf8) else { return gitURL }
        for line in text.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.lowercased().hasPrefix("gitdir:") {
                let raw = trimmed.dropFirst(7).trimmingCharacters(in: .whitespaces)
                let expanded = (raw as NSString).expandingTildeInPath
                if expanded.hasPrefix("/") {
                    return URL(fileURLWithPath: expanded)
                }
                return gitURL.deletingLastPathComponent().appendingPathComponent(expanded)
            }
        }
        return gitURL
    }

    private static func currentBranch(gitDir: URL) -> String? {
        guard let head = try? String(contentsOf: gitDir.appendingPathComponent("HEAD"), encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        else { return nil }
        let prefix = "ref: refs/heads/"
        if head.hasPrefix(prefix) {
            return String(head.dropFirst(prefix.count))
        }
        return String(head.prefix(7))
    }
}

struct DiscoveredCheckout: Sendable {
    var path: String
    var name: String
    var branch: String?
    var origin: GitRemote?
    var remotes: [GitRemote]
}
