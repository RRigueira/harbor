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
    @State private var showOnboarding = false
    @State private var slackCacheBusy = false
    @State private var slackCacheNote = ""
    @State private var slackCacheWorkspaces: [SlackDesktopWorkspace] = []
    @State private var storePath = HarborStoreLocation.displayPath()
    @State private var storeNote = ""
    @State private var storeIsDefault = HarborStoreLocation.isDefault

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Connections")
                .font(.relayDisplay(24, weight: .medium))
                .foregroundStyle(Palette.ink)
            Text("Harbor reads Mail, Gmail, Slack, Teams, Grok, Jira, and Trello. Secrets stay in Keychain. Nothing is sent.")
                .font(.relayUI(12))
                .foregroundStyle(Palette.mute)
            Button("Set up Slack, Jira, and Trello") {
                showOnboarding = true
            }
            .buttonStyle(StampButton(kind: .ghost))

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    storeCard
                    mailCard
                    gmailCard
                    slackCard
                    slackCacheCard
                    WorkServiceConnectionCards(busy: $busy, note: $note)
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
        .padding(20)
        .frame(width: 580, height: 920)
        .background(Palette.desk)
        .onAppear { refreshStatus() }
        .sheet(isPresented: $showOnboarding) {
            ServiceOnboardingSheet()
        }
    }

    private var storeCard: some View {
        channelCard(
            name: "Store",
            state: ChannelConnectState(connected: true, title: storeIsDefault ? "Default" : "Custom", detail: "")
        ) {
            helper("Harbor keeps projects, tasks, notes, assets, links, linked Slack channels, and secret files in this folder. Logs stay in ~/Library/Logs/Harbor. String secrets stay in Keychain.")
            Text(storePath)
                .font(.relayMono(11))
                .foregroundStyle(Palette.mute)
                .textSelection(.enabled)
            HStack {
                Button("Choose folder") { chooseStoreFolder() }
                    .buttonStyle(StampButton(kind: .ghost))
                if !storeIsDefault {
                    Button("Use default folder") { useDefaultStoreFolder() }
                        .buttonStyle(StampButton(kind: .ghost))
                }
            }
            if !storeNote.isEmpty {
                helper(storeNote)
            }
        }
    }

    private var mailCard: some View {
        channelCard(name: "Mail", state: status.mail) {
            helper(status.appleMailReadable
                ? "Mail is readable. Harbor reads downloaded messages and never sends."
                : "Grant Full Disk Access so Harbor can read Mail on this Mac. Nothing is pasted and nothing is sent.")
            HStack {
                Button("Open Full Disk Access") {
                    openFullDiskAccess()
                }
                .buttonStyle(StampButton(kind: status.appleMailReadable ? .ghost : .accent))
            }
        }
    }

    private var gmailCard: some View {
        channelCard(name: "Gmail", state: status.gmail) {
            helper(status.gmail.connected
                ? "Gmail is signed in. The refresh token stays in Keychain. Harbor never sends mail."
                : "Paste a Google installed-app client id, then sign in. Harbor never invents a client id and never sends mail.")
            labeledField("Google client id", text: $gmailClientId)
            HStack {
                Button("Open Google credentials") {
                    openPage(
                        "https://console.cloud.google.com/apis/credentials",
                        note: "Create an installed-app OAuth client, then paste the client id here."
                    )
                }
                .buttonStyle(StampButton(kind: .ghost))
                Button("Save client id") {
                    ChannelSecrets.gmailClientId = gmailClientId.trimmingCharacters(in: .whitespacesAndNewlines)
                    refreshStatus()
                }
                .buttonStyle(StampButton(kind: .ghost))
                if status.gmail.connected {
                    Button("Disconnect Gmail") {
                        ChannelSecrets.clear(ChannelSecrets.gmailAccess)
                        ChannelSecrets.clear(ChannelSecrets.gmailRefresh)
                        refreshStatus()
                    }
                    .buttonStyle(StampButton(kind: .ghost))
                } else {
                    Button("Connect Gmail") {
                        Task { await connectGmail() }
                    }
                    .buttonStyle(StampButton(kind: .accent))
                    .disabled(busy)
                }
            }
        }
    }

    private var slackCard: some View {
        channelCard(name: "Slack", state: status.slack) {
            if status.slack.connected {
                helper("Each workspace keeps its own user token in Keychain. Harbor reads conversations and does not post.")
            }
            ForEach(status.slackWorkspaces) { workspace in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(workspace.name)
                            .font(.relayUI(13, weight: .medium))
                            .foregroundStyle(Palette.ink)
                        Text(workspace.teamId == ChannelSecrets.legacySlackTeamId ? "Migrating saved token" : workspace.teamId)
                            .font(.relayMono(11))
                            .foregroundStyle(Palette.mute)
                    }
                    Spacer()
                    Button("Remove") {
                        ChannelSecrets.removeSlackWorkspace(teamId: workspace.teamId)
                        refreshStatus()
                    }
                    .buttonStyle(StampButton(kind: .ghost))
                    .accessibilityLabel("Remove \(workspace.name)")
                }
            }
            helper("OAuth & Permissions is not in the Slack desktop app. Open https://api.slack.com/apps.")
            helper("If Your Apps is empty, click Create an App, then Pick features. Name it Harbor and pick the workspace.")
            helper("Open OAuth & Permissions. Install stays disabled until a scope exists.")
            helper("Add scopes only under User Token Scopes, using the lower Add an OAuth Scope button. Leave Bot Token Scopes empty.")
            helper("User scopes: channels:history, groups:history, im:history, mpim:history, channels:read, groups:read, im:read, mpim:read, users:read.")
            helper("Then Install to the workspace and allow. Copy User OAuth Token, not Bot User OAuth Token.")
            helper("A token may start with xoxp- or xoxe.xoxp-. A rotated token expires in 12 hours.")
            helper("Before pasting into Harbor, test in Terminal: curl -sS -H \"Authorization: Bearer TOKEN\" https://slack.com/api/auth.test. ok true means the token works. invalid_auth means revoked or wrong. missing_scope means a user scope is missing.")
            SecureField("User OAuth Token", text: $slackToken)
                .textFieldStyle(.plain)
                .font(.relayMono(12))
                .padding(8)
                .background(Palette.inset, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            HStack {
                Button("Open Slack apps") {
                    openPage(
                        "https://api.slack.com/apps",
                        note: "OAuth & Permissions is on https://api.slack.com/apps, not in the Slack desktop app."
                    )
                }
                .buttonStyle(StampButton(kind: .ghost))
                Button(status.slack.connected ? "Add workspace" : "Connect Slack") {
                    Task { await connectSlack() }
                }
                .buttonStyle(StampButton(kind: .accent))
                .disabled(busy)
            }
        }
        .onAppear {
            Task {
                await ChannelSecrets.migrateLegacySlackWorkspace()
                refreshStatus()
            }
        }
    }

    private var slackCacheCard: some View {
        channelCard(
            name: "Slack desktop cache",
            state: ChannelConnectState(
                connected: !slackCacheWorkspaces.isEmpty,
                title: slackCacheWorkspaces.isEmpty ? "Missing" : "Readable",
                detail: ""
            )
        ) {
            helper("Harbor can read workspaces and named channels from the Slack desktop snapshot on this Mac. This does not install a Slack app and does not use cookies or session tokens.")
            helper("The snapshot only includes workspaces signed into Slack desktop, and only channels Slack has already cached.")
            Button(slackCacheBusy ? "Scanning…" : "Scan Slack desktop cache") {
                scanSlackDesktopCache()
            }
            .buttonStyle(StampButton(kind: .ghost))
            .disabled(slackCacheBusy)
            if !slackCacheNote.isEmpty {
                helper(slackCacheNote)
            }
            ForEach(slackCacheWorkspaces) { workspace in
                VStack(alignment: .leading, spacing: 6) {
                    Text(workspace.name)
                        .font(.relayUI(13, weight: .medium))
                        .foregroundStyle(Palette.ink)
                    Text("\(workspace.domain.isEmpty ? workspace.id : workspace.domain)  ·  \(workspace.namedChannels.count) named channels  ·  \(workspace.cachedMessageConversations) conversations with cached messages")
                        .font(.relayMono(11))
                        .foregroundStyle(Palette.mute)
                    ForEach(workspace.namedChannels) { channel in
                        Text(channel.isPrivate ? "\(channel.name)  private" : channel.name)
                            .font(.relayUI(12))
                            .foregroundStyle(Palette.ink)
                    }
                }
                .padding(.top, 4)
            }
        }
    }

    private var teamsCard: some View {
        channelCard(name: "Teams", state: status.teams) {
            helper(status.teams.connected
                ? "Microsoft token is in Keychain. Harbor reads chats and channels and does not post."
                : "Paste an Entra public client id, then sign in. Personal Microsoft accounts cannot read Teams chats.")
            labeledField("Entra client id", text: $microsoftClientId)
            HStack {
                Button("Open Entra apps") {
                    openPage(
                        "https://portal.azure.com/#view/Microsoft_AAD_RegisteredApps/ApplicationsListBlade",
                        note: "Register a public client, then paste the application client id here."
                    )
                }
                .buttonStyle(StampButton(kind: .ghost))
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
            helper(status.grok.connected
                ? "Grok API key is in Keychain. Matching uses unmatched or ambiguous items by default."
                : "Paste a Grok Console API key. Harbor stores it in Keychain only and does not invent a key.")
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
            HStack {
                Button("Open Grok Console") {
                    openPage(
                        "https://console.x.ai/",
                        note: "Create an API key in Grok Console, then paste it here."
                    )
                }
                .buttonStyle(StampButton(kind: .ghost))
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
                Text(state.title)
                    .font(.relayStamp())
                    .foregroundStyle(state.connected ? Palette.okInk : Palette.mute)
                    .textCase(.uppercase)
                    .tracking(1.2)
            }
            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.panel, in: RoundedRectangle(cornerRadius: Palette.cardRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Palette.cardRadius, style: .continuous)
                .strokeBorder(Palette.line, lineWidth: 1)
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(name), \(state.title)")
    }

    private func helper(_ text: String) -> some View {
        HelperText(text: text)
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
        refreshStorePath()
    }

    private func refreshStorePath() {
        storePath = HarborStoreLocation.displayPath()
        storeIsDefault = HarborStoreLocation.isDefault
    }

    private func chooseStoreFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = "Use folder"
        panel.message = "Harbor will keep its store in this folder."
        panel.directoryURL = HarborStoreLocation.directory
        guard panel.runModal() == .OK, let url = panel.url else { return }
        applyStoreFolder(url)
    }

    private func useDefaultStoreFolder() {
        applyStoreFolder(HarborStoreLocation.defaultDirectory)
    }

    private func applyStoreFolder(_ url: URL) {
        do {
            storeNote = try HarborStore.relocate(to: url)
            refreshStorePath()
        } catch {
            refreshStorePath()
            storeNote = error.localizedDescription
        }
    }

    private func scanSlackDesktopCache() {
        slackCacheBusy = true
        slackCacheNote = "Scanning Slack desktop cache…"
        Task.detached {
            let scan = SlackDesktopCache.scan()
            await MainActor.run {
                slackCacheWorkspaces = scan.workspaces
                slackCacheNote = scan.note
                slackCacheBusy = false
            }
        }
    }

    private func connectSlack() async {
        let token = slackToken.trimmingCharacters(in: .whitespacesAndNewlines)
        if let rejection = SlackIngestor.rejection(for: token) {
            note = rejection
            return
        }
        busy = true
        await ChannelSecrets.migrateLegacySlackWorkspace()
        let result = await SlackIngestor.authenticate(token: token)
        guard let auth = result.auth else {
            busy = false
            note = result.failure ?? "Slack auth.test failed."
            refreshStatus()
            return
        }
        ChannelSecrets.saveSlackWorkspace(teamId: auth.teamId, name: auth.teamName, token: token)
        slackToken = ""
        busy = false
        note = token.hasPrefix("xoxe.xoxp-")
            ? "Rotated Slack user token saved for \(auth.teamName). It expires in 12 hours. Harbor cannot refresh it."
            : "Slack user token saved for \(auth.teamName)."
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
        openPage(
            "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles",
            note: "Grant Full Disk Access to Harbor, then reopen Connections."
        )
        refreshStatus()
    }

    private func openPage(_ string: String, note text: String) {
        if let url = URL(string: string) {
            NSWorkspace.shared.open(url)
        }
        note = text
    }
}
