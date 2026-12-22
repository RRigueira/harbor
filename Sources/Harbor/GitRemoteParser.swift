import Foundation

enum GitRemoteParser {
    static func parse(name: String, url: String) -> GitRemote {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("git@") {
            let rest = String(trimmed.dropFirst(4))
            let parts = rest.split(separator: ":", maxSplits: 1).map(String.init)
            if parts.count == 2 {
                let host = parts[0]
                let path = stripGit(parts[1])
                let bits = path.split(separator: "/").map(String.init)
                return GitRemote(
                    name: name,
                    url: trimmed,
                    host: host,
                    owner: bits.dropLast().last,
                    repo: bits.last,
                    usesSSH: true
                )
            }
        }
        if let parsed = URL(string: trimmed), let host = parsed.host {
            let path = stripGit(parsed.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")))
            let bits = path.split(separator: "/").map(String.init)
            let ssh = parsed.scheme == "ssh"
            return GitRemote(
                name: name,
                url: trimmed,
                host: host,
                owner: bits.dropLast().last,
                repo: bits.last,
                usesSSH: ssh
            )
        }
        return GitRemote(name: name, url: trimmed, host: nil, owner: nil, repo: nil, usesSSH: trimmed.contains("git@") || trimmed.hasPrefix("ssh://"))
    }

    private static func stripGit(_ path: String) -> String {
        path.hasSuffix(".git") ? String(path.dropLast(4)) : path
    }
}

enum SSHConfigService {
    static func loadHosts() -> [SSHHost] {
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh/config")
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return parse(text)
    }

    static func parse(_ text: String) -> [SSHHost] {
        var hosts: [SSHHost] = []
        var aliases: [String] = []
        var hostName: String?
        var user: String?
        var identity: String?

        func flush() {
            let real = aliases.filter { !$0.contains("*") && !$0.contains("?") }
            guard !real.isEmpty else {
                aliases = []
                hostName = nil
                user = nil
                identity = nil
                return
            }
            hosts.append(SSHHost(aliases: real, hostName: hostName, user: user, identityFile: identity))
            aliases = []
            hostName = nil
            user = nil
            identity = nil
        }

        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            let parts = line.split(maxSplits: 1, whereSeparator: \.isWhitespace).map(String.init)
            guard parts.count == 2 else { continue }
            let key = parts[0].lowercased()
            let value = parts[1].trimmingCharacters(in: .whitespaces)
            if key == "host" {
                flush()
                aliases = value.split(whereSeparator: \.isWhitespace).map(String.init)
            } else if key == "hostname" {
                hostName = value
            } else if key == "user" {
                user = value
            } else if key == "identityfile" {
                identity = value
            } else if key == "include" {
                let pattern = (value as NSString).expandingTildeInPath
                let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh")
                let resolved = pattern.hasPrefix("/") ? URL(fileURLWithPath: pattern) : dir.appendingPathComponent(pattern)
                if let included = try? String(contentsOf: resolved, encoding: .utf8) {
                    hosts.append(contentsOf: parse(included))
                }
            }
        }
        flush()
        return hosts
    }
}

enum GitHubProbe {
    static func probe(alias: String, hostname: String) -> SSHProbe {
        let result = ProcessRunner.run(
            "/usr/bin/ssh",
            arguments: ["-o", "BatchMode=yes", "-o", "ConnectTimeout=8", "-o", "StrictHostKeyChecking=accept-new", "-T", "git@\(alias)"],
            timeout: 10
        )
        let text = (result.stdout + "\n" + result.stderr)
        let username = parseHiUser(text)
        let reachable = username != nil || text.lowercased().contains("successfully authenticated")
        return SSHProbe(
            alias: alias,
            hostname: hostname,
            reachable: reachable,
            username: username,
            detail: text.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    static func ghAccounts() -> [GitHubAccount] {
        guard let gh = ProcessRunner.findExecutable("gh") else { return [] }
        let result = ProcessRunner.run(gh, arguments: ["auth", "status"], timeout: 8)
        let text = result.stdout + "\n" + result.stderr
        var accounts: [GitHubAccount] = []
        var hostname = "github.com"
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasSuffix(".com") || line.contains(".") && !line.contains(" ") && !line.hasPrefix("-") && !line.hasPrefix("✓") {
                hostname = line
            }
            if line.contains("Logged in to") {
                if let user = line.split(separator: " ").last.map(String.init) {
                    let cleaned = user.replacingOccurrences(of: "(keyring)", with: "")
                    accounts.append(GitHubAccount(hostname: hostnameFrom(line) ?? hostname, user: cleaned, active: false))
                }
            }
            if line.contains("account") && line.contains("Logged in to") == false {
                // keep hostname from previous github.com line
            }
            if line.lowercased().contains("active account: true"), var last = accounts.last {
                last.active = true
                accounts[accounts.count - 1] = last
            }
        }
        if accounts.isEmpty {
            let token = ProcessRunner.run(gh, arguments: ["api", "user", "--jq", ".login"], timeout: 8)
            let user = token.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            if token.ok, !user.isEmpty {
                accounts.append(GitHubAccount(hostname: "github.com", user: user, active: true))
            }
        }
        return accounts
    }

    private static func hostnameFrom(_ line: String) -> String? {
        guard let range = line.range(of: "Logged in to ") else { return nil }
        let rest = line[range.upperBound...]
        return rest.split(separator: " ").first.map(String.init)
    }

    private static func parseHiUser(_ text: String) -> String? {
        guard let range = text.range(of: "Hi ") else { return nil }
        let rest = text[range.upperBound...]
        guard let end = rest.firstIndex(of: "!") else { return nil }
        let user = String(rest[..<end]).trimmingCharacters(in: .whitespaces)
        return user.isEmpty ? nil : user
    }
}
