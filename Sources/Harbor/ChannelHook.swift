import Foundation

/// Shell hook for matched mail and chat. Channels owns ingest; this file only forwards.
enum ChannelHook {
    static var folderPresent: Bool {
        FileManager.default.fileExists(
            atPath: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent()
                .appendingPathComponent("Channels", isDirectory: true)
                .path
        )
    }

    static var emptyState: String {
        if folderPresent {
            return "No matched messages yet."
        }
        return "Matched messages appear here after the Channels folder is added."
    }

    static func loadItems(projects: [TrackedProject]) async -> [ChannelItem] {
        await ChannelBridge.loadMatchedItems(projects: projects)
    }
}
