import AppKit
import SwiftUI

struct WorkServiceConnectionCards: View {
    @Binding var busy: Bool
    @Binding var note: String

    @State private var jiraCloudAccounts = WorkServiceSecrets.jiraCloudAccounts()
    @State private var jiraDataCenter = WorkServiceSecrets.jiraDataCenterInstances()
    @State private var trelloAccounts = WorkServiceSecrets.trelloAccounts()

    @State private var jiraEmail = ""
    @State private var jiraToken = ""
    @State private var jiraSite = ""
    @State private var jiraSiteByAccount: [String: String] = [:]
    @State private var jiraHost = ""
    @State private var jiraPAT = ""
    @State private var trelloKey = ""
    @State private var trelloToken = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            jiraCard
            trelloCard
        }
        .onAppear { refresh() }
    }

    private var jiraCard: some View {
        channelCard(name: "Jira", connected: !jiraCloudAccounts.isEmpty || !jiraDataCenter.isEmpty) {
            helper("Harbor reads Jira and does not write issues. Secrets stay in Keychain.")
            helper("Cloud needs the Atlassian email, API token, and Cloud site URL. One token covers every Cloud site that account can open. A second Atlassian account needs a second token.")
            helper("Create the token at https://id.atlassian.com/manage-profile/security/api-tokens. Classic tokens call https://your-domain.atlassian.net. Scoped tokens call https://api.atlassian.com/ex/jira/{cloudId}. Tokens expire in up to one year.")
            helper("Harbor still needs each Cloud site URL. After the account is saved, paste another site URL to add it.")
            helper("Data Center needs the host and a personal access token. One PAT covers that instance only. Create it on Profile, Personal access tokens, Jira 8.14 or later.")

            ForEach(jiraCloudAccounts) { account in
                VStack(alignment: .leading, spacing: 6) {
                    connectedRow(
                        title: account.displayName,
                        detail: account.email,
                        removeLabel: "Remove \(account.email)"
                    ) {
                        WorkServiceSecrets.removeJiraCloudAccount(id: account.id)
                        refresh()
                    }
                    ForEach(account.sites) { site in
                        Text(site.url)
                            .font(.relayMono(11))
                            .foregroundStyle(Palette.mute)
                    }
                    labeledField("Add Cloud site URL", text: siteBinding(for: account.id))
                    Button("Add site") {
                        Task { await addJiraSite(account) }
                    }
                    .buttonStyle(StampButton(kind: .ghost))
                    .disabled(busy)
                }
            }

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
                Button(jiraCloudAccounts.isEmpty ? "Connect Jira Cloud" : "Add Cloud account") {
                    Task { await connectJiraCloud() }
                }
                .buttonStyle(StampButton(kind: .accent))
                .disabled(busy)
            }

            ForEach(jiraDataCenter) { instance in
                connectedRow(
                    title: instance.displayName,
                    detail: instance.host,
                    removeLabel: "Remove \(instance.host)"
                ) {
                    WorkServiceSecrets.removeJiraDataCenter(id: instance.id)
                    refresh()
                }
            }

            labeledField("Data Center host", text: $jiraHost)
            labeledSecureField("Personal access token", text: $jiraPAT)
            Button(jiraDataCenter.isEmpty ? "Connect Jira Data Center" : "Add Data Center instance") {
                Task { await connectJiraDataCenter() }
            }
            .buttonStyle(StampButton(kind: .accent))
            .disabled(busy)
        }
    }

    private var trelloCard: some View {
        channelCard(name: "Trello", connected: !trelloAccounts.isEmpty) {
            helper("Harbor reads Trello and does not write boards. Secrets stay in Keychain.")
            helper("1. Create a Power-Up at https://trello.com/apps/admin and copy the API key.")
            helper("2. Open https://trello.com/1/authorize?expiration=never&scope=read&response_type=token&key={APIKey}, replacing {APIKey} with that key.")
            helper("3. Click Allow and copy the token.")
            helper("4. Paste the API key and the token in Harbor.")
            helper("5. One token covers that account's boards and workspaces. A second Trello account needs a second token.")
            helper("Trello has one cloud. There is no self-hosted Trello instance.")

            ForEach(trelloAccounts) { account in
                VStack(alignment: .leading, spacing: 4) {
                    connectedRow(
                        title: account.name,
                        detail: "@\(account.username)",
                        removeLabel: "Remove \(account.name)"
                    ) {
                        WorkServiceSecrets.removeTrelloAccount(id: account.id)
                        refresh()
                    }
                    if !account.workspaces.isEmpty {
                        Text("Workspaces: \(account.workspaces.joined(separator: ", "))")
                            .font(.relayUI(11))
                            .foregroundStyle(Palette.mute)
                    }
                    if !account.boards.isEmpty {
                        Text("Boards: \(account.boards.prefix(8).joined(separator: ", "))")
                            .font(.relayUI(11))
                            .foregroundStyle(Palette.mute)
                    }
                }
            }

            labeledField("Power-Up API key", text: $trelloKey)
            labeledSecureField("User token", text: $trelloToken)
            HStack {
                Button("Open Power-Ups") {
                    openPage(
                        "https://trello.com/apps/admin",
                        note: "Create a Power-Up, copy the API key, then authorize a read token."
                    )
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
                Button(trelloAccounts.isEmpty ? "Connect Trello" : "Add Trello account") {
                    Task { await connectTrello() }
                }
                .buttonStyle(StampButton(kind: .accent))
                .disabled(busy)
            }
        }
    }

    private func channelCard<Content: View>(name: String, connected: Bool, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                StatusBead(live: connected)
                Text(name)
                    .font(.relayUI(13, weight: .medium))
                    .foregroundStyle(Palette.ink)
                Spacer()
                Text(connected ? "Connected" : "Missing")
                    .font(.relayStamp())
                    .foregroundStyle(connected ? Palette.okInk : Palette.mute)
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
        .accessibilityLabel("\(name), \(connected ? "Connected" : "Missing")")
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

    private func connectedRow(title: String, detail: String, removeLabel: String, remove: @escaping () -> Void) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.relayUI(13, weight: .medium))
                    .foregroundStyle(Palette.ink)
                Text(detail)
                    .font(.relayMono(11))
                    .foregroundStyle(Palette.mute)
            }
            Spacer()
            Button("Remove", action: remove)
                .buttonStyle(StampButton(kind: .ghost))
                .accessibilityLabel(removeLabel)
        }
    }

    private func siteBinding(for accountId: String) -> Binding<String> {
        Binding(
            get: { jiraSiteByAccount[accountId] ?? "" },
            set: { jiraSiteByAccount[accountId] = $0 }
        )
    }

    private func refresh() {
        jiraCloudAccounts = WorkServiceSecrets.jiraCloudAccounts()
        jiraDataCenter = WorkServiceSecrets.jiraDataCenterInstances()
        trelloAccounts = WorkServiceSecrets.trelloAccounts()
    }

    private func connectJiraCloud() async {
        busy = true
        let result = await JiraConnector.connectCloud(email: jiraEmail, token: jiraToken, site: jiraSite)
        busy = false
        guard let account = result.account else {
            note = result.failure ?? "Jira Cloud connect failed."
            return
        }
        var saved = account
        if let existing = WorkServiceSecrets.jiraCloudAccounts().first(where: { $0.id == account.id }) {
            saved.sites = existing.sites
            if !saved.sites.contains(where: { $0.url == account.sites[0].url }) {
                saved.sites.append(account.sites[0])
            }
        }
        WorkServiceSecrets.saveJiraCloudAccount(saved, token: jiraToken.trimmingCharacters(in: .whitespacesAndNewlines))
        jiraToken = ""
        jiraSite = ""
        note = "Jira Cloud saved for \(saved.email). One token covers the Cloud sites you add."
        refresh()
    }

    private func addJiraSite(_ account: JiraCloudAccount) async {
        busy = true
        let site = jiraSiteByAccount[account.id] ?? ""
        let result = await JiraConnector.addCloudSite(account: account, site: site)
        busy = false
        guard let next = result.account, let token = WorkServiceSecrets.jiraCloudToken(id: account.id) else {
            note = result.failure ?? "Could not add that Jira Cloud site."
            return
        }
        WorkServiceSecrets.saveJiraCloudAccount(next, token: token)
        jiraSiteByAccount[account.id] = ""
        note = "Jira Cloud site saved for \(next.email)."
        refresh()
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
        refresh()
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
        note = "Trello saved for \(account.name). This token covers that account's workspaces and boards."
        refresh()
    }

    private func openPage(_ string: String, note text: String) {
        if let url = URL(string: string) {
            NSWorkspace.shared.open(url)
        }
        note = text
    }
}
