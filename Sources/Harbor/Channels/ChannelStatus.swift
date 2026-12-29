import Foundation

struct ChannelConnectState: Equatable, Sendable {
    var connected: Bool
    var title: String
    var detail: String
}

struct ChannelStatusSnapshot: Equatable, Sendable {
    var mail: ChannelConnectState
    var slack: ChannelConnectState
    var slackWorkspaces: [SlackWorkspace]
    var teams: ChannelConnectState
    var grok: ChannelConnectState
    var gmail: ChannelConnectState
    var appleMailReadable: Bool
}

enum ChannelStatus {
    static func snapshot() -> ChannelStatusSnapshot {
        let mailAccess = AppleMailIngestor.access()
        let gmailToken = ChannelSecrets.token(ChannelSecrets.gmailRefresh) ?? ChannelSecrets.token(ChannelSecrets.gmailAccess)
        let slackWorkspaces = ChannelSecrets.slackWorkspaces()
        let slackLegacy = ChannelSecrets.token(ChannelSecrets.slack)
        let slackConnected = !slackWorkspaces.isEmpty || slackLegacy != nil
        let teamsToken = ChannelSecrets.token(ChannelSecrets.teamsRefresh) ?? ChannelSecrets.token(ChannelSecrets.teamsAccess)
        let grokKey = ChannelSecrets.token(ChannelSecrets.grok)

        return ChannelStatusSnapshot(
            mail: ChannelConnectState(
                connected: mailAccess.readable,
                title: mailAccess.readable ? "Connected" : "Missing",
                detail: mailAccess.readable
                    ? "Apple Mail store is readable. Harbor reads downloaded messages and never sends."
                    : mailAccess.detail
            ),
            slack: ChannelConnectState(
                connected: slackConnected,
                title: slackConnected ? "Connected" : "Missing",
                detail: slackConnected
                    ? "User tokens are in Keychain. Harbor reads conversations and does not post."
                    : "Open https://api.slack.com/apps. OAuth & Permissions is not in the Slack desktop app."
            ),
            slackWorkspaces: slackWorkspaces,
            teams: ChannelConnectState(
                connected: teamsToken != nil,
                title: teamsToken != nil ? "Connected" : "Missing",
                detail: teamsDetail(connected: teamsToken != nil)
            ),
            grok: ChannelConnectState(
                connected: grokKey != nil,
                title: grokKey != nil ? "Connected" : "Missing",
                detail: grokKey != nil
                    ? "API key is in Keychain. Matching uses grok-4.7 on unmatched or ambiguous items."
                    : "Paste a Grok Console API key. Harbor stores it in Keychain only."
            ),
            gmail: ChannelConnectState(
                connected: gmailToken != nil,
                title: gmailToken != nil ? "Connected" : "Missing",
                detail: gmailToken != nil
                    ? "Gmail refresh token is in Keychain. Harbor reads mail and never sends."
                    : "Add a Google installed-app client id, then sign in. Harbor never invents a client id."
            ),
            appleMailReadable: mailAccess.readable
        )
    }

    private static func teamsDetail(connected: Bool) -> String {
        if connected {
            return "Microsoft token is in Keychain. Chats ingest with Chat.Read. Channel history needs ChannelMessage.Read.All."
        }
        if ChannelSecrets.microsoftClientId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "Add an Entra public client id, then sign in. Personal Microsoft accounts cannot read Teams chats."
        }
        return "Sign in with Microsoft to read Outlook mail, Teams chats, and channels you can access."
    }
}
