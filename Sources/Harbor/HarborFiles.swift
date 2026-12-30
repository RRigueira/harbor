import SwiftUI

/// Copies of the files dropped on a project.
enum HarborFiles {
    static let defaultsKey = "harbor.files.directory"

    static var defaultDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".harbor", isDirectory: true)
    }

    static var directory: URL {
        guard let stored = UserDefaults.standard.string(forKey: defaultsKey), !stored.isEmpty else { return defaultDirectory }
        return URL(fileURLWithPath: stored, isDirectory: true)
    }

    static func holds(_ url: URL, in root: URL = directory) -> Bool {
        url.standardizedFileURL.path.hasPrefix(root.standardizedFileURL.path + "/")
    }

    /// Marks what `store` made, so that only that is ever trashed.
    private static let copyMark = "com.ruirigueira.harbor.copy"

    /// Whether this is a copy Harbor made. Everything in the default folder is
    /// Harbor's; a chosen folder may also hold the user's own files.
    static func isCopy(_ url: URL, in root: URL = directory, default own: URL = defaultDirectory) -> Bool {
        if holds(url, in: own) { return true }
        return holds(url, in: root) && getxattr(url.path, copyMark, nil, 0, 0, 0) >= 0
    }

    /// Copies a file or folder into the project's own folder and returns the copy.
    /// A name that is taken gets a number, so nothing is overwritten.
    static func store(_ source: URL, project: String, in root: URL = directory) throws -> URL {
        let name = project.replacingOccurrences(of: "/", with: "-").trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        let folder = root.appendingPathComponent(name.isEmpty ? "Project" : name, isDirectory: true)
        if holds(source, in: folder) { return source }
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let stem = source.deletingPathExtension().lastPathComponent
        let type = source.pathExtension
        var destination = folder.appendingPathComponent(source.lastPathComponent)
        var number = 2
        while files.fileExists(atPath: destination.path) {
            destination = folder.appendingPathComponent(type.isEmpty ? "\(stem) \(number)" : "\(stem) \(number).\(type)")
            number += 1
        }
        try files.copyItem(at: source, to: destination)
        setxattr(destination.path, copyMark, "1", 1, 0, 0)
        return destination
    }
}

/// Harbor's Settings window.
struct HarborSettingsView: View {
    @AppStorage("appearance") private var appearance = AppearanceChoice.system
    @AppStorage(HarborFiles.defaultsKey) private var stored = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Files")
                .font(.relayDisplay(15, weight: .bold))
                .foregroundStyle(Palette.ink)
            Text("Files you drop on a project are copied into this folder, in a folder per project. Changing it affects new files only; earlier ones stay where they are.")
                .font(.relayUI(12))
                .foregroundStyle(Palette.mute)
                .fixedSize(horizontal: false, vertical: true)
            Text(HarborStoreLocation.displayPath(HarborFiles.directory))
                .font(.relayMono(12))
                .foregroundStyle(Palette.ink)
                .textSelection(.enabled)
            HStack(spacing: 8) {
                Button("Choose folder") { choose() }
                    .buttonStyle(StampButton(kind: .accent))
                Button("Show in Finder") { reveal() }
                    .buttonStyle(StampButton(kind: .ghost))
                if !stored.isEmpty {
                    Button("Use default folder") { stored = "" }
                        .buttonStyle(StampButton(kind: .ghost))
                }
            }
        }
        .padding(20)
        .frame(width: 480, alignment: .leading)
        .background(Palette.desk)
        .preferredColorScheme(appearance.colorScheme)
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.showsHiddenFiles = true
        panel.prompt = "Use folder"
        panel.message = "Harbor will copy dropped files into this folder."
        panel.directoryURL = HarborFiles.directory
        guard panel.runModal() == .OK, let url = panel.url else { return }
        stored = url.path
    }

    private func reveal() {
        let folder = HarborFiles.directory
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folder)
    }
}
