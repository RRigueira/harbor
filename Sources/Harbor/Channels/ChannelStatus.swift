import Foundation

struct ChannelConnectState: Equatable, Sendable {
    var connected: Bool
    var title: String
    var detail: String
}

struct ChannelStatusSnapshot: Equatable, Sendable {
    var mail: ChannelConnectState
    var slack: ChannelConnectState
    var teams: ChannelConnectState
    var grok: ChannelConnectState
    var gmail: ChannelConnectState
    var appleMailReadable: Bool
}

enum ChannelStatus {
    static func snapshot() -> ChannelStatusSnapshot {
        let mailAccess = AppleMailIngestor.access()
        let gmailToken = ChannelSecrets.token(ChannelSecrets.gmailRefresh) ?? ChannelSecrets.token(ChannelSecrets.gmailAccess)
        let slackToken = ChannelSecrets.token(ChannelSecrets.slack)
        let teamsToken = ChannelSecrets.token(ChannelSecrets.teamsRefresh) ?? ChannelSecrets.token(ChannelSecrets.teamsAccess)
        let grokKey = ChannelSecrets.token(ChannelSecrets.grok)

        let mailConnected = mailAccess.readable || gmailToken != nil
        let mailDetail: String
        if mailAccess.readable && gmailToken != nil {
            mailDetail = "Apple Mail is readable and Gmail is signed in."
        } else if mailAccess.readable {
            mailDetail = "Apple Mail store is readable. Gmail stays optional."
        } else if gmailToken != nil {
            mailDetail = "Gmail is signed in. \(mailAccess.detail)"
        } else {
            mailDetail = mailAccess.detail
        }

        return ChannelStatusSnapshot(
            mail: ChannelConnectState(
                connected: mailConnected,
                title: mailConnected ? "Connected" : "Not signed in",
                detail: mailDetail
            ),
            slack: ChannelConnectState(
                connected: slackToken != nil,
                title: slackToken != nil ? "Connected" : "Not signed in",
                detail: slackToken != nil
                    ? "User token is in Keychain. Harbor reads conversations and does not post."
                    : "Paste a Slack user token (xoxp-) so Harbor can read every conversation you can see."
            ),
            teams: ChannelConnectState(
                connected: teamsToken != nil,
                title: teamsToken != nil ? "Connected" : "Not signed in",
                detail: teamsDetail(connected: teamsToken != nil)
            ),
            grok: ChannelConnectState(
                connected: grokKey != nil,
                title: grokKey != nil ? "Connected" : "Not signed in",
                detail: grokKey != nil
                    ? "API key is in Keychain. Matching uses grok-4.7 on unmatched or ambiguous items."
                    : "Paste a Grok Console API key. Harbor stores it in Keychain only."
            ),
            gmail: ChannelConnectState(
                connected: gmailToken != nil,
                title: gmailToken != nil ? "Connected" : "Not signed in",
                detail: gmailToken != nil
                    ? "Gmail refresh token is in Keychain."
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
