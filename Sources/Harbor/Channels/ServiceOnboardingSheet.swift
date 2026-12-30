import AppKit
import SwiftUI

enum ServiceOnboarding {
    static let completedKey = "harbor.onboarding.services.completed"

    static var completed: Bool {
        get { UserDefaults.standard.bool(forKey: completedKey) }
        set { UserDefaults.standard.set(newValue, forKey: completedKey) }
    }

    static func shouldPresentOnLaunch() -> Bool {
        if completed { return false }
        return !savedInDefaults(ChannelSecrets.slackWorkspacesKey)
            || !savedInDefaults(WorkServiceSecrets.jiraCloudKey) && !savedInDefaults(WorkServiceSecrets.jiraDataCenterKey)
            || !savedInDefaults(WorkServiceSecrets.trelloKey)
    }

    static func savedInDefaults(_ key: String) -> Bool {
        guard let data = UserDefaults.standard.data(forKey: key) else { return false }
        return !data.isEmpty
    }

    static func missingServices() -> Bool {
        slackMissing() || jiraMissing() || trelloMissing()
    }

    static func slackMissing() -> Bool {
        ChannelSecrets.slackWorkspaces().isEmpty && ChannelSecrets.token(ChannelSecrets.slack) == nil
    }

    static func jiraMissing() -> Bool {
        WorkServiceSecrets.jiraCloudAccounts().isEmpty && WorkServiceSecrets.jiraDataCenterInstances().isEmpty
    }

    static func trelloMissing() -> Bool {
        WorkServiceSecrets.trelloAccounts().isEmpty
    }
}

private enum OnboardingStep: Int, CaseIterable {
    case overview
    case slack
    case jira
    case trello
}

struct ServiceOnboardingSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var step = OnboardingStep.overview
    @State private var note = ""
    @State private var busy = false

    @State private var slackToken = ""
    @State private var slackConnected = ServiceOnboarding.savedInDefaults(ChannelSecrets.slackWorkspacesKey)

    @State private var jiraEmail = ""
    @State private var jiraToken = ""
    @State private var jiraSite = ""
    @State private var jiraHost = ""
    @State private var jiraPAT = ""
    @State private var jiraConnected = ServiceOnboarding.savedInDefaults(WorkServiceSecrets.jiraCloudKey)
        || ServiceOnboarding.savedInDefaults(WorkServiceSecrets.jiraDataCenterKey)

    @State private var trelloKey = ""
    @State private var trelloToken = ""
    @State private var trelloConnected = ServiceOnboarding.savedInDefaults(WorkServiceSecrets.trelloKey)

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            stepRail

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    switch step {
                    case .overview: overview
                    case .slack: slackStep
                    case .jira: jiraStep
                    case .trello: trelloStep
                    }
                }
            }

            if !note.isEmpty {
                Text(note)
                    .font(.relayUI(12))
                    .foregroundStyle(Palette.mute)
            }

            HStack {
                Button("Finish later") { finishLater() }
                    .buttonStyle(StampButton(kind: .ghost))
                Spacer()
                if step != .overview {
                    Button("Skip") { advance() }
                        .buttonStyle(StampButton(kind: .ghost))
                }
                Button(primaryTitle) { primaryAction() }
                    .buttonStyle(StampButton(kind: .accent))
                    .disabled(busy)
            }
        }
        .padding(20)
        .safeAreaInset(edge: .top, spacing: 0) {
            SheetHeader(title: "Connect services", subtitle: "Harbor reads Slack, Jira, and Trello. Secrets stay in Keychain. Nothing is posted. You can skip a service and finish later from Connections.")
        }
        .frame(width: 720, height: 860)
        .background(Palette.desk)
        .onAppear {
            Task { refreshConnected() }
        }
    }

    private var stepRail: some View {
        HStack(spacing: 8) {
            railChip("Overview", step: .overview, live: true)
            railChip("Slack", step: .slack, live: slackConnected)
            railChip("Jira", step: .jira, live: jiraConnected)
            railChip("Trello", step: .trello, live: trelloConnected)
        }
    }

    private var overview: some View {
        VStack(alignment: .leading, spacing: 10) {
            helper("Several Slack workspaces, Jira accounts, and Trello accounts can be added. Each one keeps its own credential.")
            overviewCard(
                name: "Slack",
                connected: slackConnected,
                steps: [
                    "Create an app at https://api.slack.com/apps. OAuth & Permissions is not in the Slack desktop app.",
                    "Add User Token Scopes, install to the workspace, and copy the User OAuth Token.",
                    "Paste a token that starts with xoxp- or xoxe.xoxp-. Harbor calls auth.test before saving.",
                    "Add another workspace later with a second user token.",
                ]
            )
            overviewCard(
                name: "Jira",
                connected: jiraConnected,
                steps: [
                    "Cloud needs the Atlassian email, API token, and Cloud site URL. Create the token at https://id.atlassian.com/manage-profile/security/api-tokens.",
                    "Data Center needs the host and a personal access token.",
                    "A second Atlassian account or Data Center instance needs a second credential.",
                ]
            )
            overviewCard(
                name: "Trello",
                connected: trelloConnected,
                steps: [
                    "Create a Power-Up at https://trello.com/apps/admin and copy the API key.",
                    "Open https://trello.com/1/authorize?expiration=never&scope=read&response_type=token&key={APIKey}, replacing {APIKey} with that key.",
                    "Click Allow and copy the token.",
                    "Paste the API key and the token in Harbor.",
                    "One token covers that account's boards and workspaces. A second Trello account needs a second token.",
                ]
            )
        }
    }

    private var slackStep: some View {
        serviceCard(name: "Slack", connected: slackConnected) {
            helper("Create an app at https://api.slack.com/apps. If Your Apps is empty, click Create an App, then Pick features. Name it Harbor and pick the workspace.")
            helper("Open OAuth & Permissions. Add scopes only under User Token Scopes: channels:history, groups:history, im:history, mpim:history, channels:read, groups:read, im:read, mpim:read, users:read.")
            helper("Install to the workspace and copy User OAuth Token, not Bot User OAuth Token. A token may start with xoxp- or xoxe.xoxp-.")
            helper("Paste the token below. Harbor calls auth.test before saving. Several Slack workspaces can be added, each with its own token.")
            labeledSecureField("User OAuth Token", text: $slackToken)
            HStack {
                Button("Open Slack apps") {
                    openPage("https://api.slack.com/apps", note: "Create the Harbor app, then copy the User OAuth Token.")
                }
                .buttonStyle(StampButton(kind: .ghost))
                ConnectButton(slackConnected ? "Add workspace" : "Connect Slack") {
                    await connectSlack()
                }
                .buttonStyle(StampButton(kind: .accent))
                .disabled(busy)
            }
        }
    }

    private var jiraStep: some View {
        serviceCard(name: "Jira", connected: jiraConnected) {
            helper("Harbor reads Jira and does not write issues. Several Jira accounts can be added.")
            helper("Cloud needs the Atlassian email, API token, and Cloud site URL. Create the token at https://id.atlassian.com/manage-profile/security/api-tokens.")
            helper("Data Center needs the host and a personal access token. Create it on Profile, Personal access tokens, Jira 8.14 or later.")
            labeledField("Atlassian email", text: $jiraEmail)
            labeledSecureField("API token", text: $jiraToken)
            labeledField("Cloud site URL", text: $jiraSite)
            HStack {
                Button("Open API tokens") {
                    openPage(
                        "https://id.atlassian.com/manage-profile/security/api-tokens",
                        note: "Create an Atlassian API token, then paste the email, token, and a Cloud site URL."
                    )
                }
                .buttonStyle(StampButton(kind: .ghost))
                ConnectButton(jiraConnected ? "Add Cloud account" : "Connect Jira Cloud") {
                    await connectJiraCloud()
                }
                .buttonStyle(StampButton(kind: .accent))
                .disabled(busy)
            }
            labeledField("Data Center host", text: $jiraHost)
            labeledSecureField("Personal access token", text: $jiraPAT)
            ConnectButton(jiraConnected ? "Add Data Center instance" : "Connect Jira Data Center") {
                await connectJiraDataCenter()
            }
            .buttonStyle(StampButton(kind: .accent))
            .disabled(busy)
        }
    }

    private var trelloStep: some View {
        serviceCard(name: "Trello", connected: trelloConnected) {
            helper("Harbor reads Trello and does not write boards. Several Trello accounts can be added.")
            helper("1. Create a Power-Up at https://trello.com/apps/admin and copy the API key.")
            helper("2. Open https://trello.com/1/authorize?expiration=never&scope=read&response_type=token&key={APIKey}, replacing {APIKey} with that key.")
            helper("3. Click Allow and copy the token.")
            helper("4. Paste the API key and the token in Harbor.")
            helper("5. One token covers that account's boards and workspaces. A second Trello account needs a second token.")
            labeledField("Power-Up API key", text: $trelloKey)
            labeledSecureField("User token", text: $trelloToken)
            HStack {
                Button("Open Power-Ups") {
                    openPage("https://trello.com/apps/admin", note: "Create a Power-Up, copy the API key, then authorize a read token.")
                }
                .buttonStyle(StampButton(kind: .ghost))
                Button("Open authorize") {
                    if let url = TrelloConnector.authorizeURL(key: trelloKey) {
                        openPage(url, note: "Allow read access, then paste the user token here.")
                    } else {
                        note = "Paste the Power-Up API key first, then open the authorize page."
                    }
                }
                .buttonStyle(StampButton(kind: .ghost))
                ConnectButton(trelloConnected ? "Add Trello account" : "Connect Trello") {
                    await connectTrello()
                }
                .buttonStyle(StampButton(kind: .accent))
                .disabled(busy)
            }
        }
    }

    private var primaryTitle: String {
        switch step {
        case .overview: "Start setup"
        case .trello: "Done"
        default: "Next"
        }
    }

    private func primaryAction() {
        if step == .trello {
            finishLater()
            return
        }
        advance()
    }

    private func advance() {
        note = ""
        if let next = OnboardingStep(rawValue: step.rawValue + 1) {
            step = next
        } else {
            finishLater()
        }
    }

    private func finishLater() {
        ServiceOnboarding.completed = true
        dismiss()
    }

    private func refreshConnected() {
        slackConnected = !ServiceOnboarding.slackMissing()
        jiraConnected = !ServiceOnboarding.jiraMissing()
        trelloConnected = !ServiceOnboarding.trelloMissing()
    }

    private func overviewCard(name: String, connected: Bool, steps: [String]) -> some View {
        serviceCard(name: name, connected: connected) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, text in
                helper("\(index + 1). \(text)")
            }
        }
    }

    private func serviceCard<Content: View>(name: String, connected: Bool, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                StatusBead(live: connected)
                Text(name)
                    .font(.relayDisplay(15, weight: .bold))
                    .foregroundStyle(Palette.ink)
                Spacer()
                Text(connected ? "Connected" : "Missing")
                    .font(.relayStamp())
                    .foregroundStyle(connected ? Palette.okGreenInk : Palette.mute)
                    .textCase(.uppercase)
                    .tracking(1.2)
            }
            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(name) connect steps, \(connected ? "Connected" : "Missing")")
    }

    private func railChip(_ title: String, step target: OnboardingStep, live: Bool) -> some View {
        Button(title) { step = target }
            .buttonStyle(StampButton(kind: .tiny, selected: step == target))
            .accessibilityLabel("\(title)\(live && target != .overview ? ", connected" : "")")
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

    private func labeledSecureField(_ label: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.relayUI(11))
                .foregroundStyle(Palette.mute)
            SecureField(label, text: text)
                .textFieldStyle(.plain)
                .font(.relayMono(12))
                .padding(8)
                .background(Palette.inset, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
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
            refreshConnected()
            return
        }
        ChannelSecrets.saveSlackWorkspace(teamId: auth.teamId, name: auth.teamName, token: token)
        slackToken = ""
        busy = false
        note = "Slack user token saved for \(auth.teamName). You can add another workspace."
        refreshConnected()
    }

    private func connectJiraCloud() async {
        busy = true
        let result = await JiraConnector.connectCloud(email: jiraEmail, token: jiraToken, site: jiraSite)
        busy = false
        guard let account = result.account else {
            note = result.failure ?? "Jira Cloud connect failed."
            return
        }
        // A second site is added to a saved account, not put in place of the first.
        var saved = account
        if let existing = WorkServiceSecrets.jiraCloudAccounts().first(where: { $0.id == account.id }) {
            saved.sites = existing.sites + account.sites.filter { site in
                !existing.sites.contains { $0.url == site.url }
            }
        }
        WorkServiceSecrets.saveJiraCloudAccount(saved, token: jiraToken.trimmingCharacters(in: .whitespacesAndNewlines))
        jiraToken = ""
        jiraSite = ""
        note = "Jira Cloud saved for \(account.email). You can add another account."
        refreshConnected()
    }

    private func connectJiraDataCenter() async {
        busy = true
        let result = await JiraConnector.connectDataCenter(host: jiraHost, token: jiraPAT)
        busy = false
        guard let instance = result.instance else {
            note = result.failure ?? "Jira Data Center connect failed."
            return
        }
        WorkServiceSecrets.saveJiraDataCenter(instance, token: jiraPAT.trimmingCharacters(in: .whitespacesAndNewlines))
        jiraPAT = ""
        jiraHost = ""
        note = "Jira Data Center saved for \(instance.host)."
        refreshConnected()
    }

    private func connectTrello() async {
        busy = true
        let result = await TrelloConnector.connect(key: trelloKey, token: trelloToken)
        busy = false
        guard let account = result.account else {
            note = result.failure ?? "Trello connect failed."
            return
        }
        WorkServiceSecrets.saveTrelloAccount(
            account,
            key: trelloKey.trimmingCharacters(in: .whitespacesAndNewlines),
            token: trelloToken.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        trelloToken = ""
        note = "Trello saved for \(account.name). You can add another account."
        refreshConnected()
    }

    private func openPage(_ string: String, note text: String) {
        if let url = URL(string: string) {
            NSWorkspace.shared.open(url)
        }
        note = text
    }
}
