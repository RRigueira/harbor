import Foundation

struct CommandResult: Sendable {
    var exitCode: Int32
    var stdout: String
    var stderr: String

    var ok: Bool { exitCode == 0 }
}

enum ProcessRunner {
    static func findExecutable(_ name: String) -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = [
            "/opt/homebrew/bin/\(name)",
            "/usr/local/bin/\(name)",
            "/usr/bin/\(name)",
            "\(home)/.local/bin/\(name)",
        ]
        if let hit = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) {
            return URL(fileURLWithPath: hit)
        }
        let login = run("/bin/zsh", arguments: ["-lc", "command -v \(name)"], timeout: 4)
        let path = login.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        if login.ok, !path.isEmpty, FileManager.default.isExecutableFile(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        return nil
    }

    /// Runs blocking subprocess work on a GCD thread, so neither the main actor
    /// nor the Swift concurrency pool waits on it.
    static func offMain<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: work())
            }
        }
    }

    static func run(_ executable: String, arguments: [String], timeout: TimeInterval = 12, currentDirectory: URL? = nil, extraEnvironment: [String: String] = [:]) -> CommandResult {
        run(URL(fileURLWithPath: executable), arguments: arguments, timeout: timeout, currentDirectory: currentDirectory, extraEnvironment: extraEnvironment)
    }

    static func run(_ executable: URL, arguments: [String], timeout: TimeInterval = 12, currentDirectory: URL? = nil, extraEnvironment: [String: String] = [:]) -> CommandResult {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = currentDirectory
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = searchPath
        environment["TERM"] = "dumb"
        for (key, value) in extraEnvironment {
            environment[key] = value
        }
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        let out = Pipe()
        let err = Pipe()
        process.standardOutput = out
        process.standardError = err

        do {
            try process.run()
        } catch {
            return CommandResult(exitCode: -1, stdout: "", stderr: error.localizedDescription)
        }

        let group = DispatchGroup()
        let stdout = OutputBox()
        let stderr = OutputBox()
        for (pipe, box) in [(out, stdout), (err, stderr)] {
            group.enter()
            DispatchQueue.global(qos: .utility).async {
                box.drain(pipe.fileHandleForReading)
                group.leave()
            }
        }

        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning, Date() < deadline {
            usleep(50_000)
        }
        let timedOut = process.isRunning
        if timedOut {
            process.terminate()
            let killAt = Date().addingTimeInterval(1)
            while process.isRunning, Date() < killAt {
                usleep(50_000)
            }
            if process.isRunning {
                kill(process.processIdentifier, SIGKILL)
            }
        }
        process.waitUntilExit()
        // A background child of the command can hold the pipe open for good.
        _ = group.wait(timeout: .now() + (timedOut ? 1 : 3))
        return CommandResult(
            exitCode: timedOut ? 124 : process.terminationStatus,
            stdout: stdout.text,
            stderr: timedOut ? "Timed out after \(Int(timeout))s" : stderr.text
        )
    }

    /// What one pipe has produced so far, safe to read while it is still being filled.
    private final class OutputBox: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()

        func drain(_ handle: FileHandle) {
            while true {
                let chunk = handle.availableData
                if chunk.isEmpty { return }
                lock.withLock { data.append(chunk) }
            }
        }

        var text: String {
            lock.withLock { String(data: data, encoding: .utf8) ?? "" }
        }
    }

    static var searchPath: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let extra = [
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin",
            "/bin",
            "\(home)/.local/bin",
        ]
        let inherited = ProcessInfo.processInfo.environment["PATH"] ?? ""
        var seen = Set<String>()
        var parts: [String] = []
        for item in extra + inherited.split(separator: ":").map(String.init) {
            guard seen.insert(item).inserted else { continue }
            parts.append(item)
        }
        return parts.joined(separator: ":")
    }
}
