import SwiftUI

/// Shell entry for channel ingest, matching, and the Connections sheet.
///
/// Load matched items:
/// `session.items = await ChannelBridge.loadMatchedItems(projects: session.projects)`
///
/// Open Connections from the header or Help:
/// `.sheet(isPresented: $session.shell.showConnections) { ChannelBridge.connectionsSheet() }`
enum ChannelBridge {
    /// Ingest Mail, Slack, Teams, and Grok, match to the tracked projects, persist, and return newest first.
    static func loadMatchedItems(projects: [TrackedProject]) async -> [ChannelItem] {
        await ChannelPipeline.shared.loadMatchedItems(projects: projects)
    }

    /// Last stored items without talking to Mail, Slack, Teams, or Grok.
    static func cachedItems() async -> [ChannelItem] {
        await ChannelPipeline.shared.cachedItems()
    }

    /// Assign an unmatched item. Pass `alwaysMap` to write an explicit conversation or sender map.
    static func assign(_ item: ChannelItem, to projectIds: [String], alwaysMap: Bool) async {
        await ChannelPipeline.shared.assign(item, to: projectIds, alwaysMap: alwaysMap)
    }

    /// Hide an item from Unmatched.
    static func dismiss(_ item: ChannelItem) async {
        await ChannelPipeline.shared.dismiss(item)
    }

    static func restoreDismissed() async {
        await ChannelPipeline.shared.restoreDismissed()
    }

    @MainActor
    static func connectionsSheet() -> ChannelConnectionsSheet {
        ChannelConnectionsSheet()
    }
}
