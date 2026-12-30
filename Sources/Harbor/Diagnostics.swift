import AppKit
import Foundation

enum Diagnostics {
    private static let maxLogBytes = 256_000

    static var directory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/Harbor", isDirectory: true)
    }

    static var logURL: URL { directory.appendingPathComponent("harbor.log") }
    static var aliveURL: URL { directory.appendingPathComponent("session-alive") }
    static var crashURL: URL { directory.appendingPathComponent("last-crash.txt") }

    static func install() {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        rotateIfNeeded()
        if FileManager.default.fileExists(atPath: aliveURL.path) {
            let note = "Last session ended unexpectedly at \(ISO8601DateFormatter().string(from: Date()))"
            try? note.write(to: crashURL, atomically: true, encoding: .utf8)
        }
        FileManager.default.createFile(atPath: aliveURL.path, contents: Data())
        NSSetUncaughtExceptionHandler { exception in
            Diagnostics.logError(exception.reason ?? exception.name.rawValue)
        }
    }

    static func markCleanExit() {
        try? FileManager.default.removeItem(at: aliveURL)
    }

    static func logError(_ message: String) {
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(message)\n"
        if let data = line.data(using: .utf8) {
            if FileManager.default.fileExists(atPath: logURL.path) {
                if let handle = try? FileHandle(forWritingTo: logURL) {
                    defer { try? handle.close() }
                    try? handle.seekToEnd()
                    try? handle.write(contentsOf: data)
                }
            } else {
                try? data.write(to: logURL)
            }
        }
        SentryReporting.capture(message: message)
    }

    static func recentLog(maxCharacters: Int = 4000) -> String {
        let text = (try? String(contentsOf: logURL, encoding: .utf8)) ?? ""
        if text.count <= maxCharacters { return text }
        return String(text.suffix(maxCharacters))
    }

    static var appVersion: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "0"
        let build = info?["CFBundleVersion"] as? String ?? "0"
        return "\(short) (\(build))"
    }

    static func openFolder() {
        NSWorkspace.shared.open(directory)
    }

    static var pendingCrashNote: String? {
        try? String(contentsOf: crashURL, encoding: .utf8)
    }

    static func clearCrashNote() {
        try? FileManager.default.removeItem(at: crashURL)
    }

    private static func rotateIfNeeded() {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: logURL.path),
              let size = attrs[.size] as? NSNumber,
              size.intValue > maxLogBytes
        else { return }
        let rotated = directory.appendingPathComponent("harbor.log.1")
        try? FileManager.default.removeItem(at: rotated)
        try? FileManager.default.moveItem(at: logURL, to: rotated)
    }
}

@MainActor
@Observable
final class AppShell {
    var feedbackKind: FeedbackKind?
    var feedbackDraft = ""
    var showAbout = false
    var showCrashPrompt = false
    var pendingCrashNote: String?
    var showConnections = false
    var showServiceOnboarding = false
}
