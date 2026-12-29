import SwiftUI

/// Everything connected to one project, and the place to change it.
struct ProjectSettings: View {
    @Bindable var session: HarborSession
    let project: UserProject
    @State private var name = ""
    @State private var channelSearch = ""
    @State private var workSearch = ""
    @State private var accounts: [(service: String, detail: String)] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            general
            repositories
            slack
            mail
            work
            connectedAccounts
        }
        .onAppear {
            name = project.name
            loadAccounts()
        }
        .onChange(of: project.id) { _, _ in
            name = project.name
            channelSearch = ""
            workSearch = ""
        }
        .onChange(of: session.shell.showConnections) { _, shown in
            if !shown { loadAccounts() }
        }
    }

    private var general: some View {
        card("Project") {
            HStack(spacing: 8) {
                field("Project name", text: $name)
                    .onSubmit { session.renameProject(id: project.id, to: name) }
                Button("Rename") { session.renameProject(id: project.id, to: name) }
                    .buttonStyle(ListAction())
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || name == project.name)
                Button("Remove project") { session.confirmRemoveProject(id: project.id, name: project.name) }
                    .buttonStyle(ListAction())
            }
        }
    }

    private var repositories: some View {
        let repos = session.repos(in: project)
        return card("Repositories", count: repos.count) {
            if repos.isEmpty { note("No repositories yet.") }
            ForEach(repos) { repo in
                row(repo.title, repo.primaryPath ?? "") {
                    Button("Remove") { session.removeRepo(projectId: project.id, repoId: repo.id) }
                        .buttonStyle(ListAction())
                        .accessibilityLabel("Remove \(repo.title)")
                }
            }
            Button("Add repo") { session.beginAddRepo(projectId: project.id) }
                .buttonStyle(ListAction(accent: true))
        }
    }

    private var slack: some View {
        let choices = session.availableSlackChannels.filter {
            channelSearch.isEmpty || "\($0.workspaceName) \($0.channelName)".localizedCaseInsensitiveContains(channelSearch)
        }
        return card("Slack channels", count: session.projectSlackChannels.count) {
            if session.projectSlackChannels.isEmpty { note("No Slack channels linked yet.") }
            ForEach(session.projectSlackChannels) { channel in
                row(channel.channelName, channel.workspaceName) {
                    Button("Unlink") { session.unlinkSlackChannel(channel) }
                        .buttonStyle(ListAction())
                        .accessibilityLabel("Unlink \(channel.channelName)")
                }
            }
            HStack(spacing: 8) {
                if session.availableSlackChannels.isEmpty {
                    Button("Add channel") { session.loadSlackChannelsForLinking() }
                        .buttonStyle(ListAction(accent: true))
                        .disabled(session.isSlackBusy)
                } else {
                    field("Search channels", text: $channelSearch)
                        .frame(maxWidth: 200)
                    Picker("Channel", selection: $session.selectedSlackChannelId) {
                        ForEach(choices) { Text("\($0.workspaceName) \($0.channelName)").tag($0.id) }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 300)
                    Button("Link") { session.linkSelectedSlackChannel() }
                        .buttonStyle(ListAction(accent: true))
                        .fixedSize()
                        .disabled(session.isSlackBusy || !choices.contains { $0.id == session.selectedSlackChannelId })
                }
                Button("Import files and links") { session.importLinkedSlackAssets() }
                    .buttonStyle(ListAction())
                    .fixedSize()
                    .disabled(session.isSlackBusy || session.projectSlackChannels.isEmpty)
            }
            // Keeps the picker on a channel that the search still shows.
            .onChange(of: channelSearch) { _, _ in
                if !choices.contains(where: { $0.id == session.selectedSlackChannelId }) {
                    session.selectedSlackChannelId = choices.first?.id ?? ""
                }
            }
            if !session.slackLinkNote.isEmpty { note(session.slackLinkNote) }
        }
    }

    private var mail: some View {
        let rules = session.mailRules.filter { $0.projectId == project.id }
        return card("Mail rules", count: rules.count) {
            note(SparkMail.isInstalled
                ? "Spark mail from the last 90 days matching any rule shows in this project's Info tab."
                : "Spark was not found on this Mac.")
            ForEach(rules) { rule in
                row(rule.value, rule.label) {
                    Button("Remove") { session.removeMailRule(rule) }
                        .buttonStyle(ListAction())
                        .accessibilityLabel("Remove \(rule.value)")
                }
            }
            HStack(spacing: 8) {
                field("Domain, address or words, e.g. client.com", text: $session.newMailRule)
                    .onSubmit { session.addMailRule() }
                Button("Add rule") { session.addMailRule() }
                    .buttonStyle(ListAction(accent: true))
                    .fixedSize()
                    .disabled(session.newMailRule.trimmingCharacters(in: .whitespacesAndNewlines).count < 3)
            }
        }
    }

    private var work: some View {
        let choices = session.workChoices.filter {
            workSearch.isEmpty || $0.label.localizedCaseInsensitiveContains(workSearch)
        }
        return card("Jira and Trello", count: session.workSources.count) {
            if session.workSources.isEmpty { note("No Jira project or Trello board linked yet.") }
            ForEach(session.workSources) { source in
                row(source.name, source.kind == .trello ? "Trello" : "Jira · \(source.key)") {
                    Button("Unlink") { session.unlinkWork(source) }
                        .buttonStyle(ListAction())
                        .accessibilityLabel("Unlink \(source.name)")
                }
            }
            HStack(spacing: 8) {
                if session.workChoices.isEmpty {
                    Button("Add project or board") { session.loadWorkChoices() }
                        .buttonStyle(ListAction(accent: true))
                } else {
                    field("Search projects and boards", text: $workSearch)
                        .frame(maxWidth: 200)
                    Picker("Project or board", selection: $session.selectedWorkChoiceId) {
                        ForEach(choices) { Text($0.label).tag($0.id) }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 300)
                    Button("Link") { session.linkSelectedWork() }
                        .buttonStyle(ListAction(accent: true))
                        .fixedSize()
                        .disabled(!choices.contains { $0.id == session.selectedWorkChoiceId })
                }
            }
            .onChange(of: workSearch) { _, _ in
                if !choices.contains(where: { $0.id == session.selectedWorkChoiceId }) {
                    session.selectedWorkChoiceId = choices.first?.id ?? ""
                }
            }
            if !session.workNote.isEmpty { note(session.workNote) }
        }
    }

    private var connectedAccounts: some View {
        card("Accounts on this Mac") {
            ForEach(accounts, id: \.service) { account in
                row(account.service, account.detail) { EmptyView() }
            }
            Button("Manage connections") { session.shell.showConnections = true }
                .buttonStyle(ListAction())
        }
    }

    /// What is saved, not a live check: a token can expire and still be listed.
    private func loadAccounts() {
        let jira = WorkServiceSecrets.jiraCloudAccounts().flatMap { $0.sites.map(\.name) }
            + WorkServiceSecrets.jiraDataCenterInstances().map(\.host)
        let found: [(String, [String])] = [
            ("Slack", ChannelSecrets.savedSlackWorkspaces().map(\.name)),
            ("Jira", jira),
            ("Trello", WorkServiceSecrets.trelloAccounts().map(\.name)),
            ("Mail", SparkMail.isInstalled ? ["Spark on this Mac"] : []),
        ]
        accounts = found.map { ($0.0, $0.1.isEmpty ? "Not connected" : $0.1.joined(separator: ", ")) }
    }

    private func card<Content: View>(_ title: String, count: Int? = nil, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.relayDisplay(15, weight: .bold))
                    .foregroundStyle(Palette.ink)
                if let count {
                    Text(count == 0 ? "None" : "\(count)")
                        .font(.relayUI(12))
                        .foregroundStyle(Palette.mute)
                }
            }
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .sectionCard()
    }

    private func row<Actions: View>(_ title: String, _ detail: String, @ViewBuilder actions: () -> Actions) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.relayUI(13, weight: .medium))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
            Text(detail)
                .font(.relayUI(12))
                .foregroundStyle(Palette.mute)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
            actions()
        }
        .padding(.vertical, 3)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.relayUI(12))
            .foregroundStyle(Palette.mute)
    }

    private func field(_ label: String, text: Binding<String>) -> some View {
        TextField(label, text: text)
            .textFieldStyle(.plain)
            .font(.relayUI(13))
            .padding(8)
            .background(Palette.inset, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}
