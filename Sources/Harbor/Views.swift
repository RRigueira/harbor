import AppKit
import SwiftUI

struct ContentView: View {
    @Bindable var session: HarborSession
    @AppStorage("appearance") private var appearance = AppearanceChoice.system

    var body: some View {
        HStack(spacing: 0) {
            SidebarView(session: session)
                .frame(width: Palette.sidebarWidth)
            Rectangle().fill(Palette.line).frame(width: 1)
            VStack(spacing: 0) {
                MainHeader(session: session, appearance: $appearance)
                Rectangle().fill(Palette.line).frame(height: 1)
                mainBody
            }
        }
        .background(Palette.desk)
        .tint(Palette.ink)
        .preferredColorScheme(appearance.colorScheme)
        .sheet(isPresented: $session.shell.showConnections) {
            ChannelBridge.connectionsSheet()
        }
        .sheet(isPresented: $session.shell.showAbout) {
            AboutSheet()
        }
        .sheet(isPresented: Binding(
            get: { session.shell.feedbackKind != nil },
            set: { if !$0 { session.shell.feedbackKind = nil } }
        )) {
            FeedbackSheet(session: session)
        }
        .alert("Last session ended unexpectedly", isPresented: $session.shell.showCrashPrompt) {
            Button("Send report") {
                session.shell.feedbackKind = .problem
                session.shell.feedbackDraft = session.shell.pendingCrashNote ?? ""
                Diagnostics.clearCrashNote()
            }
            Button("Ignore", role: .cancel) {
                Diagnostics.clearCrashNote()
            }
        }
        .onAppear { session.start() }
    }

    @ViewBuilder
    private var mainBody: some View {
        if session.showingUnmatched {
            UnmatchedView(session: session)
        } else {
            HStack(alignment: .top, spacing: 14) {
                ProjectCanvas(session: session)
                ProjectRail(session: session)
                    .frame(width: Palette.railWidth)
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(Palette.desk)
        }
    }
}

struct SidebarView: View {
    @Bindable var session: HarborSession

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Harbor")
                    .font(.relayUI(15, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer()
                Button {
                    session.shell.showConnections = true
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.8))
                }
                .buttonStyle(.plain)
                .help("Track repo")
            }
            .padding(.horizontal, 14)
            .padding(.top, 16)
            .padding(.bottom, 10)

            Button {
                session.selectUnmatched()
            } label: {
                HStack {
                    Text("Unmatched")
                        .font(.relayUI(13, weight: session.showingUnmatched ? .medium : .regular))
                    Spacer()
                    Text("\(session.unmatchedItems.count)")
                        .font(.relayUI(11))
                        .foregroundStyle(.white.opacity(0.4))
                }
                .foregroundStyle(.white.opacity(session.showingUnmatched ? 1 : 0.82))
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(session.showingUnmatched ? Color.white.opacity(0.12) : Color.clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 8)

            HStack {
                Text("Projects")
                    .font(.relayUI(11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.38))
                    .textCase(.uppercase)
                Spacer()
                Text("\(session.projects.count)")
                    .font(.relayUI(11))
                    .foregroundStyle(.white.opacity(0.35))
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 6)

            TextField("Filter", text: $session.filter)
                .textFieldStyle(.plain)
                .font(.relayUI(12))
                .foregroundStyle(.white)
                .padding(8)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .padding(.horizontal, 10)
                .padding(.bottom, 6)

            ScrollView {
                VStack(spacing: 2) {
                    ForEach(session.filteredProjects) { project in
                        Button {
                            session.select(projectId: project.id)
                        } label: {
                            HStack(spacing: 8) {
                                StatusBead(live: !project.stale && project.lastRefresh != nil)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(project.title)
                                        .font(.relayUI(13, weight: session.selectedProjectId == project.id ? .medium : .regular))
                                        .foregroundStyle(.white.opacity(0.9))
                                        .lineLimit(1)
                                    if project.hostname != "github.com" {
                                        Text(project.hostname)
                                            .font(.relayUI(11))
                                            .foregroundStyle(.white.opacity(0.4))
                                    }
                                }
                                Spacer(minLength: 4)
                                Text("\(session.openTaskCount(for: project.id))")
                                    .font(.relayMono(11))
                                    .foregroundStyle(.white.opacity(0.4))
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(
                                session.selectedProjectId == project.id ? Color.white.opacity(0.12) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
            }

            Text("Reads, never sends")
                .font(.relayUI(11))
                .foregroundStyle(.white.opacity(0.35))
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
        }
        .background(Palette.sidebar)
        .environment(\.colorScheme, .dark)
    }
}

struct MainHeader: View {
    @Bindable var session: HarborSession
    @Binding var appearance: AppearanceChoice

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(headerTitle)
                    .font(.relayUI(13, weight: .medium))
                    .foregroundStyle(Palette.ink)
                Text(headerSubtitle)
                    .font(.relayUI(11))
                    .foregroundStyle(Palette.mute)
                    .lineLimit(1)
            }
            Spacer()
            AppearanceMenu(appearance: $appearance)
            Button("Connections") { session.shell.showConnections = true }
                .buttonStyle(StampButton(kind: .ghost))
            Button("Refresh") { session.refresh() }
                .buttonStyle(StampButton(kind: .ghost))
            if session.selectedProject != nil {
                Button("New task") { session.addTask() }
                    .buttonStyle(StampButton(kind: .accent))
            } else {
                Button("Track repo") { session.refresh() }
                    .buttonStyle(StampButton(kind: .accent))
            }
        }
        .padding(.horizontal, 16)
        .frame(height: Palette.headerHeight)
        .background(Palette.desk)
    }

    private var headerTitle: String {
        if session.showingUnmatched { return "Unmatched" }
        return session.selectedProject?.title ?? "Projects"
    }

    private var headerSubtitle: String {
        if session.showingUnmatched { return "Items with no project yet" }
        return session.selectedProject?.primaryPath ?? session.scanNote
    }
}

struct ProjectCanvas: View {
    @Bindable var session: HarborSession

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if let project = session.selectedProject {
                    tasksCard
                    worktreesCard(project)
                    pullsCard(project)
                    branchesCard(project)
                    localCard(project)
                    messagesCard
                } else {
                    emptyCards
                }
            }
        }
    }

    private var tasksCard: some View {
        WorkspaceCard(title: "Tasks", subtitle: "Open tasks stay on this project.", symbol: "checklist") {
            HStack {
                TextField("New task", text: $session.newTaskTitle)
                    .textFieldStyle(.plain)
                    .font(.relayUI(13))
                    .padding(8)
                    .background(Palette.inset, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                Button("Add") { session.addTask() }
                    .buttonStyle(StampButton(kind: .ghost))
            }
            if session.tasks.isEmpty {
                Text("No tasks yet.")
                    .font(.relayUI(12))
                    .foregroundStyle(Palette.mute)
            }
            ForEach(session.tasks) { task in
                Button {
                    session.toggle(task)
                } label: {
                    HStack {
                        Image(systemName: task.status == .done ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(task.status == .done ? Palette.okInk : Palette.mute)
                        Text(task.title)
                            .font(.relayUI(13))
                            .foregroundStyle(Palette.ink)
                            .strikethrough(task.status == .done)
                        Spacer()
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func localCard(_ project: TrackedProject) -> some View {
        WorkspaceCard(title: "Local and origin", subtitle: project.originURL, symbol: "externaldrive") {
            fact("Checkout", project.primaryPath ?? "—")
            fact("Branch", project.currentBranch ?? "—")
            fact("Default", project.defaultBranch ?? "—")
            fact("Transport", project.usesSSH ? "SSH" : "HTTPS")
            fact("Dirty", project.checkouts.first?.dirty == true ? "Yes" : "No")
        }
    }

    private func worktreesCard(_ project: TrackedProject) -> some View {
        WorkspaceCard(title: "Worktrees", subtitle: "\(project.worktrees.count) checkouts", symbol: "square.split.2x1") {
            if project.worktrees.isEmpty {
                Text("No worktrees loaded yet.")
                    .font(.relayUI(12))
                    .foregroundStyle(Palette.mute)
            }
            ForEach(project.worktrees.prefix(6)) { tree in
                VStack(alignment: .leading, spacing: 2) {
                    Text(tree.branch ?? tree.head)
                        .font(.relayMono(12))
                        .foregroundStyle(Palette.ink)
                    Text(tree.path)
                        .font(.relayUI(11))
                        .foregroundStyle(Palette.mute)
                        .lineLimit(1)
                }
            }
        }
    }

    private func pullsCard(_ project: TrackedProject) -> some View {
        WorkspaceCard(title: "Pull requests", subtitle: project.statusNote ?? "\(project.pullRequests.count) open", symbol: "arrow.triangle.pull") {
            if project.pullRequests.isEmpty {
                Text(project.statusNote ?? "No open pull requests.")
                    .font(.relayUI(12))
                    .foregroundStyle(Palette.mute)
            }
            ForEach(project.pullRequests.prefix(6)) { pr in
                VStack(alignment: .leading, spacing: 2) {
                    Text("#\(pr.number)  \(pr.title)")
                        .font(.relayUI(13))
                        .foregroundStyle(Palette.ink)
                    Text("\(pr.headRefName) → \(pr.baseRefName)")
                        .font(.relayMono(11))
                        .foregroundStyle(Palette.mute)
                }
            }
        }
    }

    private func branchesCard(_ project: TrackedProject) -> some View {
        WorkspaceCard(title: "Recent branches", subtitle: "Local and origin, newest first", symbol: "arrow.triangle.branch") {
            Text("Local")
                .font(.relayStamp())
                .foregroundStyle(Palette.circuit)
                .textCase(.uppercase)
            ForEach(project.localBranches.prefix(5)) { branch in
                Text(branch.name)
                    .font(.relayMono(12))
                    .foregroundStyle(Palette.ink)
            }
            Text("Origin")
                .font(.relayStamp())
                .foregroundStyle(Palette.circuit)
                .textCase(.uppercase)
                .padding(.top, 6)
            ForEach(project.originBranches.prefix(5)) { branch in
                Text(branch.name)
                    .font(.relayMono(12))
                    .foregroundStyle(Palette.ink)
            }
        }
    }

    private var messagesCard: some View {
        WorkspaceCard(title: "Messages", subtitle: "Mail, Slack, and Teams matched to this project", symbol: "tray") {
            if session.matchedItems.isEmpty {
                Text(ChannelHook.emptyState)
                    .font(.relayUI(12))
                    .foregroundStyle(Palette.mute)
            }
            ForEach(session.matchedItems.prefix(20)) { item in
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(item.source.rawValue.uppercased())  \(item.author)")
                        .font(.relayStamp())
                        .foregroundStyle(Palette.circuit)
                    Text(item.title)
                        .font(.relayUI(13))
                        .foregroundStyle(Palette.ink)
                    Button("Make task") { session.makeTask(from: item) }
                        .buttonStyle(StampButton(kind: .ghost))
                }
            }
        }
    }

    private var emptyCards: some View {
        VStack(alignment: .leading, spacing: 14) {
            WorkspaceCard(title: "Tasks", subtitle: "Select a project") { EmptyView() }
            WorkspaceCard(title: "Worktrees", subtitle: "Select a project") { EmptyView() }
            WorkspaceCard(title: "Pull requests", subtitle: "Select a project") { EmptyView() }
            WorkspaceCard(title: "Recent branches", subtitle: "Select a project") { EmptyView() }
        }
    }

    private func fact(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
                .font(.relayUI(12))
                .foregroundStyle(Palette.mute)
            Spacer()
            Text(value)
                .font(.relayMono(12))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
        }
    }
}

struct ProjectRail: View {
    @Bindable var session: HarborSession

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let project = session.selectedProject {
                    Text(project.title)
                        .font(.relayDisplay(22, weight: .medium))
                        .foregroundStyle(Palette.ink)
                    Text(project.primaryPath ?? project.originURL)
                        .font(.relayUI(12))
                        .foregroundStyle(Palette.mute)
                    if let branch = project.currentBranch {
                        Text(branch)
                            .font(.relayMono(12))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Palette.inset, in: Capsule())
                    }
                    HStack {
                        StatusBead(live: project.usesSSH && session.probes.contains(where: { $0.reachable }))
                        Text(project.account ?? "No GitHub account bound")
                            .font(.relayUI(12))
                            .foregroundStyle(Palette.mute)
                    }
                    Button("Refresh") { session.refreshSelected() }
                        .buttonStyle(StampButton(kind: .ghost, expands: true))
                    Button("Open on GitHub") {
                        if let url = URL(string: "https://\(project.hostname)/\(project.owner)/\(project.repo)") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .buttonStyle(StampButton(kind: .ghost, expands: true))
                    summary("Default branch", project.defaultBranch ?? "—")
                    summary("Open PRs", "\(project.pullRequests.count)")
                    summary("Worktrees", "\(project.worktrees.count)")
                    summary("Open tasks", "\(session.tasks.filter { $0.status == .open }.count)")
                    summary("Messages", "\(session.matchedItems.count)")
                } else {
                    Text("No project selected")
                        .font(.relayDisplay(22, weight: .medium))
                    Button("Track repo") { session.refresh() }
                        .buttonStyle(StampButton(kind: .block))
                }
            }
            .padding(16)
        }
        .background(Palette.panel, in: RoundedRectangle(cornerRadius: Palette.workspaceRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Palette.workspaceRadius, style: .continuous)
                .strokeBorder(Palette.line, lineWidth: 1)
        )
    }

    private func summary(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
                .font(.relayUI(12))
                .foregroundStyle(Palette.mute)
            Spacer()
            Text(value)
                .font(.relayUI(12, weight: .medium))
                .foregroundStyle(Palette.ink)
        }
    }
}

struct UnmatchedView: View {
    @Bindable var session: HarborSession

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Unmatched")
                    .font(.relayDisplay(24, weight: .medium))
                if session.unmatchedItems.isEmpty {
                    Text("Nothing waiting for a project.")
                        .font(.relayUI(13))
                        .foregroundStyle(Palette.mute)
                }
                ForEach(session.unmatchedItems) { item in
                    WorkspaceCard(title: item.title, subtitle: item.author) {
                        Text(String(item.bodyText.prefix(240)))
                            .font(.relayUI(12))
                            .foregroundStyle(Palette.mute)
                        HStack {
                            ForEach(session.projects.prefix(6)) { project in
                                Button(project.title) { session.assign(item, to: project.id) }
                                    .buttonStyle(StampButton(kind: .tiny))
                            }
                        }
                    }
                }
            }
            .padding(20)
        }
        .background(Palette.desk)
    }
}

struct AboutSheet: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Harbor")
                .font(.relayDisplay(24, weight: .medium))
            Text("Tracks GitHub projects locally and on origin, and files matched mail and chat onto each project. Reads, never sends.")
                .font(.relayUI(13))
                .foregroundStyle(Palette.mute)
            HStack {
                Button("Diagnostics") { Diagnostics.openFolder() }
                    .buttonStyle(StampButton(kind: .ghost))
                Button("Coffee") { NSWorkspace.shared.open(HarborLinks.coffee) }
                    .buttonStyle(StampButton(kind: .ghost))
            }
        }
        .padding(24)
        .frame(width: 420)
    }
}

struct FeedbackSheet: View {
    @Bindable var session: HarborSession

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Tell Harbor")
                .font(.relayDisplay(22, weight: .medium))
            TextEditor(text: $session.shell.feedbackDraft)
                .font(.relayUI(13))
                .frame(height: 140)
            HStack {
                Button("Open GitHub issue") {
                    let title = session.shell.feedbackDraft.split(separator: "\n").first.map(String.init) ?? "from Harbor"
                    var components = URLComponents(url: HarborLinks.issuesNew, resolvingAgainstBaseURL: false)
                    components?.queryItems = [
                        URLQueryItem(name: "title", value: title),
                        URLQueryItem(name: "body", value: session.shell.feedbackDraft),
                    ]
                    if let url = components?.url {
                        NSWorkspace.shared.open(url)
                    }
                }
                .buttonStyle(StampButton(kind: .accent))
                Button("Close") { session.shell.feedbackKind = nil }
                    .buttonStyle(StampButton(kind: .ghost))
            }
        }
        .padding(24)
        .frame(width: 460)
    }
}
