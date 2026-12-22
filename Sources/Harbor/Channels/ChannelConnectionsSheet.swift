import AppKit
import SwiftUI

struct ChannelConnectionsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var status = ChannelStatus.snapshot()
    @State private var grokKey = ""
    @State private var slackToken = ""
    @State private var gmailClientId = ChannelSecrets.gmailClientId
    @State private var microsoftClientId = ChannelSecrets.microsoftClientId
    @State private var grokSendAll = ChannelSecrets.grokSendAll
    @State private var note = ""
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Connections")
                .font(.relayDisplay(24, weight: .medium))
                .foregroundStyle(Palette.ink)
            Text("Harbor reads Mail, Slack, Teams, and Grok. Secrets stay in Keychain. Nothing is sent.")
                .font(.relayUI(12))
                .foregroundStyle(Palette.mute)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    mailCard
                    slackCard
                    teamsCard
                    grokCard
                }
            }

            if !note.isEmpty {
                Text(note)
                    .font(.relayUI(12))
                    .foregroundStyle(Palette.mute)
            }

            HStack {
                Spacer()
                Button("Close") { dismiss() }
                    .buttonStyle(StampButton(kind: .ghost))
            }
        }
        .padding(24)
        .frame(width: 560, height: 640)
        .background(Palette.desk)
        .onAppear { refreshStatus() }
    }

    private var mailCard: some View {
        channelCard(name: "Mail", state: status.mail) {
            Text(status.mail.connected ? status.mail.detail : "Not signed in. \(status.mail.detail)")
                .font(.relayUI(12))
                .foregroundStyle(Palette.mute)
            HStack {
                Button(status.appleMailReadable ? "Mail readable" : "Grant Full Disk Access") {
                    openFullDiskAccess()
                }
                .buttonStyle(StampButton(kind: status.appleMailReadable ? .ghost : .accent))
                if status.gmail.connected {
                    Button("Disconnect Gmail") {
                        ChannelSecrets.clear(ChannelSecrets.gmailAccess)
                        ChannelSecrets.clear(ChannelSecrets.gmailRefresh)
                        refreshStatus()
                    }
                    .buttonStyle(StampButton(kind: .ghost))
                }
            }
            labeledField("Google client id", text: $gmailClientId)
            HStack {
                Button("Save client id") {
                    ChannelSecrets.gmailClientId = gmailClientId.trimmingCharacters(in: .whitespacesAndNewlines)
                    refreshStatus()
                }
                .buttonStyle(StampButton(kind: .ghost))
                Button(status.gmail.connected ? "Gmail signed in" : "Connect Gmail") {
                    Task { await connectGmail() }
                }
                .buttonStyle(StampButton(kind: .ghost))
                .disabled(busy || status.gmail.connected)
            }
        }
    }

    private var slackCard: some View {
        channelCard(name: "Slack", state: status.slack) {
            Text(status.slack.connected ? status.slack.detail : "Not signed in. \(status.slack.detail)")
                .font(.relayUI(12))
                .foregroundStyle(Palette.mute)
            if !status.slack.connected {
                SecureField("xoxp- user token", text: $slackToken)
                    .textFieldStyle(.plain)
                    .font(.relayMono(12))
                    .padding(8)
                    .background(Palette.inset, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            HStack {
                if status.slack.connected {
                    Button("Disconnect Slack") {
                        ChannelSecrets.clear(ChannelSecrets.slack)
                        slackToken = ""
                        refreshStatus()
                    }
                    .buttonStyle(StampButton(kind: .ghost))
                } else {
                    Button("Connect Slack") { connectSlack() }
                        .buttonStyle(StampButton(kind: .accent))
                }
            }
        }
    }

    private var teamsCard: some View {
        channelCard(name: "Teams", state: status.teams) {
            Text(status.teams.connected ? status.teams.detail : "Not signed in. \(status.teams.detail)")
                .font(.relayUI(12))
                .foregroundStyle(Palette.mute)
            labeledField("Entra client id", text: $microsoftClientId)
            HStack {
                Button("Save client id") {
                    ChannelSecrets.microsoftClientId = microsoftClientId.trimmingCharacters(in: .whitespacesAndNewlines)
                    refreshStatus()
                }
                .buttonStyle(StampButton(kind: .ghost))
                if status.teams.connected {
                    Button("Disconnect Teams") {
                        ChannelSecrets.clear(ChannelSecrets.teamsAccess)
                        ChannelSecrets.clear(ChannelSecrets.teamsRefresh)
                        refreshStatus()
                    }
                    .buttonStyle(StampButton(kind: .ghost))
                } else {
                    Button("Connect Teams") {
                        Task { await connectTeams() }
                    }
                    .buttonStyle(StampButton(kind: .accent))
                    .disabled(busy)
                }
            }
        }
    }

    private var grokCard: some View {
        channelCard(name: "Grok", state: status.grok) {
            Text(status.grok.connected ? status.grok.detail : "Not signed in. \(status.grok.detail)")
                .font(.relayUI(12))
                .foregroundStyle(Palette.mute)
            if !status.grok.connected {
                SecureField("Grok API key", text: $grokKey)
                    .textFieldStyle(.plain)
                    .font(.relayMono(12))
                    .padding(8)
                    .background(Palette.inset, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            Toggle("Send every item to Grok", isOn: $grokSendAll)
                .font(.relayUI(12))
                .toggleStyle(.checkbox)
                .onChange(of: grokSendAll) { _, value in
                    ChannelSecrets.grokSendAll = value
                }
            Text("Default is unmatched or ambiguous items only, snippet plus metadata.")
                .font(.relayUI(11))
                .foregroundStyle(Palette.mute)
            HStack {
                if status.grok.connected {
                    Button("Disconnect Grok") {
                        ChannelSecrets.clear(ChannelSecrets.grok)
                        grokKey = ""
                        refreshStatus()
                    }
                    .buttonStyle(StampButton(kind: .ghost))
                } else {
                    Button("Connect Grok") {
                        Task { await connectGrok() }
                    }
                    .buttonStyle(StampButton(kind: .accent))
                    .disabled(busy)
                }
            }
        }
    }

    private func channelCard<Content: View>(name: String, state: ChannelConnectState, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                StatusBead(live: state.connected)
                Text(name)
                    .font(.relayUI(13, weight: .medium))
                    .foregroundStyle(Palette.ink)
                Spacer()
                Text(state.connected ? "Connected" : "Not signed in")
                    .font(.relayStamp())
                    .foregroundStyle(state.connected ? Palette.okInk : Palette.mute)
                    .textCase(.uppercase)
                    .tracking(1.2)
            }
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.panel, in: RoundedRectangle(cornerRadius: Palette.cardRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Palette.cardRadius, style: .continuous)
                .strokeBorder(Palette.line, lineWidth: 1)
        )
    }

    private func labeledField(_ label: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.relayUI(11))
                .foregroundStyle(Palette.mute)
            TextField(label, text: text)
                .textFieldStyle(.plain)
                .font(.relayMono(12))
                .padding(8)
                .background(Palette.inset, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }

    private func refreshStatus() {
        status = ChannelStatus.snapshot()
        gmailClientId = ChannelSecrets.gmailClientId
        microsoftClientId = ChannelSecrets.microsoftClientId
        grokSendAll = ChannelSecrets.grokSendAll
    }

    private func connectSlack() {
        let token = slackToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard token.hasPrefix("xoxp-") else {
            note = "Paste a Slack user token that starts with xoxp-. Harbor does not invent tokens."
            return
        }
        ChannelSecrets.save(token, account: ChannelSecrets.slack)
        slackToken = ""
        note = "Slack user token saved in Keychain."
        refreshStatus()
    }

    private func connectGrok() async {
        let key = grokKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            note = "Paste a Grok API key. Harbor does not invent credentials."
            return
        }
        busy = true
        ChannelSecrets.save(key, account: ChannelSecrets.grok)
        note = await GrokClassifier.ping(key: key)
        grokKey = ""
        busy = false
        refreshStatus()
    }

    private func connectGmail() async {
        ChannelSecrets.gmailClientId = gmailClientId.trimmingCharacters(in: .whitespacesAndNewlines)
        busy = true
        do {
            try await ChannelOAuth.signInGmail()
            note = "Gmail signed in. Refresh token is in Keychain."
        } catch {
            note = error.localizedDescription
        }
        busy = false
        refreshStatus()
    }

    private func connectTeams() async {
        ChannelSecrets.microsoftClientId = microsoftClientId.trimmingCharacters(in: .whitespacesAndNewlines)
        busy = true
        do {
            try await ChannelOAuth.signInMicrosoft()
            note = "Microsoft signed in. Refresh token is in Keychain."
        } catch {
            note = error.localizedDescription
        }
        busy = false
        refreshStatus()
    }

    private func openFullDiskAccess() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
        note = "Grant Full Disk Access to Harbor, then reopen Connections."
        refreshStatus()
    }
}
