import SwiftUI

/// Text given to every AI session in a repo. It is kept in the files the tools
/// load by themselves, so sessions started outside Harbor get it too.
enum RepoContext {
    private static let begin = "<!-- harbor-context:begin -->"
    private static let end = "<!-- harbor-context:end -->"

    /// Claude Code and Grok load this one. It may hold the user's own text too.
    private static let shared = "CLAUDE.local.md"
    /// Harbor's own files, with the header each tool needs to always apply them.
    private static let owned = [
        ".cursor/rules/harbor-context.mdc": "---\nalwaysApply: true\n---\n",
        ".github/instructions/harbor-context.instructions.md": "---\napplyTo: \"**\"\n---\n",
    ]

    /// A file Harbor cannot safely rewrite is left as it is.
    struct Unreadable: LocalizedError {
        let errorDescription: String?
    }

    static func read(repo path: String) throws -> String {
        split(try checkedShared(in: path)).block
    }

    static func write(_ context: String, repo path: String) throws {
        let text = context.trimmingCharacters(in: .whitespacesAndNewlines)
        let root = URL(fileURLWithPath: path)
        var parts = split(try checkedShared(in: path)).rest
        if !text.isEmpty {
            parts = [parts, "\(begin)\n\(text)\n\(end)"].filter { !$0.isEmpty }.joined(separator: "\n\n")
        }
        try save(parts.isEmpty ? nil : parts + "\n", to: root.appendingPathComponent(shared))
        for (file, header) in owned {
            try save(text.isEmpty ? nil : header + text + "\n", to: root.appendingPathComponent(file))
        }
        if !text.isEmpty {
            exclude([shared] + owned.keys.sorted(), repo: path)
        }
    }

    /// The shared file's text, "" when there is none.
    private static func checkedShared(in path: String) throws -> String {
        let url = URL(fileURLWithPath: path).appendingPathComponent(shared)
        guard FileManager.default.fileExists(atPath: url.path) else { return "" }
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            throw Unreadable(errorDescription: "\(shared) is not readable as UTF-8 text, so Harbor leaves it alone.")
        }
        // With a marker missing or repeated, the user's text could be taken for Harbor's.
        let begins = text.components(separatedBy: begin).count - 1
        let ends = text.components(separatedBy: end).count - 1
        let paired = begins == 1 && ends == 1 && text.range(of: begin)!.upperBound <= text.range(of: end)!.lowerBound
        guard paired || (begins == 0 && ends == 0) else {
            throw Unreadable(errorDescription: "\(shared) has broken Harbor markers. Fix or remove them, then save again.")
        }
        return text
    }

    /// Harbor's block, and everything else in the file.
    private static func split(_ file: String) -> (block: String, rest: String) {
        guard let start = file.range(of: begin),
              let stop = file.range(of: end, range: start.upperBound..<file.endIndex)
        else { return ("", file.trimmingCharacters(in: .whitespacesAndNewlines)) }
        let rest = String(file[..<start.lowerBound]) + String(file[stop.upperBound...])
        return (
            String(file[start.upperBound..<stop.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines),
            rest.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    private static func save(_ text: String?, to url: URL) throws {
        let files = FileManager.default
        guard let text else {
            if files.fileExists(atPath: url.path) { try files.removeItem(at: url) }
            return
        }
        try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    /// Ignores the files in this checkout only, without touching .gitignore.
    private static func exclude(_ files: [String], repo path: String) {
        let found = ProcessRunner.run("/usr/bin/git", arguments: ["-C", path, "rev-parse", "--git-path", "info/exclude"])
        let line = found.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard found.ok, !line.isEmpty else { return }
        let url = URL(fileURLWithPath: line, relativeTo: URL(fileURLWithPath: path, isDirectory: true))
        var text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        let listed = Set(text.split(whereSeparator: \.isNewline).map(String.init))
        let missing = files.map { "/" + $0 }.filter { !listed.contains($0) }
        guard !missing.isEmpty else { return }
        if !text.isEmpty, !text.hasSuffix("\n") { text += "\n" }
        text += missing.joined(separator: "\n") + "\n"
        try? save(text, to: url)
    }
}

/// The field on the AI tab.
struct RepoContextCard: View {
    let name: String
    let path: String
    @State private var draft = ""
    @State private var saved = ""
    @State private var failure: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("Context")
                    .font(.relayDisplay(15, weight: .bold))
                    .foregroundStyle(Palette.ink)
                Text(name)
                    .font(.relayUI(12))
                    .foregroundStyle(Palette.mute)
                Spacer()
                Button(draft == saved ? "Saved" : "Save") { save() }
                    .buttonStyle(ListAction(accent: draft != saved))
                    .fixedSize()
                    .disabled(draft == saved)
                    .accessibilityLabel(draft == saved ? "Context saved" : "Save context")
            }
            Text("Read by every new Claude Code, Grok, Cursor and Copilot session in this repo. Kept in local files that git ignores.")
                .font(.relayUI(12))
                .foregroundStyle(Palette.mute)
            TextEditor(text: $draft)
                .font(.relayUI(13))
                .foregroundStyle(Palette.ink)
                .scrollContentBackground(.hidden)
                .padding(8)
                .frame(height: 140)
                .background(Palette.inset, in: RoundedRectangle(cornerRadius: Palette.fieldRadius, style: .continuous))
                .accessibilityLabel("Context for AI sessions")
            if let failure {
                Text(failure)
                    .font(.relayUI(12))
                    .foregroundStyle(Palette.danger)
            }
        }
        .padding(.horizontal, 8)
        .onAppear(perform: load)
        // An agent may have changed the text. Unsaved typing is kept.
        .onReceive(DistributedNotificationCenter.default().publisher(for: HarborRules.externalChange).receive(on: DispatchQueue.main)) { _ in
            if draft == saved { load() }
        }
        // Typed text is kept when the tab, the app or the repo is left.
        .onDisappear { save() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willResignActiveNotification)) { _ in save() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in save() }
    }

    private func load() {
        do {
            saved = try RepoContext.read(repo: path)
            failure = nil
        } catch {
            saved = ""
            failure = error.localizedDescription
        }
        draft = saved
    }

    private func save() {
        guard draft != saved else { return }
        do {
            try RepoContext.write(draft, repo: path)
            saved = draft
            failure = nil
        } catch {
            failure = "Could not save: \(error.localizedDescription)"
        }
    }
}
