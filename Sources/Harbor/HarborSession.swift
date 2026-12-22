import AppKit
import Foundation
import SwiftUI

@MainActor
@Observable
final class HarborSession {
    var shell = AppShell()
    var projects: [TrackedProject] = []
    var selectedProjectId: String?
    var showingUnmatched = false
    var items: [ChannelItem] = []
    var tasks: [ProjectTask] = []
    var probes: [SSHProbe] = []
    var accounts: [GitHubAccount] = []
    var hosts: [SSHHost] = []
    var connections = ConnectionStatus()
    var isRefreshing = false
    var filter = ""
    var newTaskTitle = ""
    var scanNote = "Scanning local checkouts…"

    private let store = HarborStore()
    private var refreshTask: Task<Void, Never>?

    var selectedProject: TrackedProject? {
        projects.first(where: { $0.id == selectedProjectId })
    }

    var filteredProjects: [TrackedProject] {
        let q = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return projects }
        return projects.filter { $0.title.localizedCaseInsensitiveContains(q) || ($0.primaryPath ?? "").localizedCaseInsensitiveContains(q) }
    }

    var unmatchedItems: [ChannelItem] {
        items.filter { $0.projectIds.isEmpty }
    }

    var matchedItems: [ChannelItem] {
        guard let id = selectedProjectId else { return [] }
        return items.filter { $0.projectIds.contains(id) }
    }

    func start() {
        connections.ghAvailable = ProcessRunner.findExecutable("gh") != nil
        Task { items = await ChannelBridge.cachedItems() }
        refresh()
        refreshTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(300))
                await MainActor.run { self?.refresh() }
            }
        }
        if let note = Diagnostics.pendingCrashNote {
            shell.pendingCrashNote = note
            shell.showCrashPrompt = true
        }
    }

    func refresh() {
        guard !isRefreshing else { return }
        isRefreshing = true
        scanNote = "Scanning local checkouts…"
        Task.detached(priority: .userInitiated) {
            let hosts = SSHConfigService.loadHosts()
            let accounts = GitHubProbe.ghAccounts()
            let discovered = RepoScanner.scan(roots: RepoScanner.defaultRoots())
            var grouped: [String: TrackedProject] = [:]
            for checkout in discovered {
                guard let origin = checkout.origin, let owner = origin.owner, let repo = origin.repo else { continue }
                let hostname = Self.canonicalHost(origin.host ?? "github.com", hosts: hosts)
                guard hostname.contains("github") || hosts.contains(where: { $0.matches(origin.host ?? "") && $0.looksLikeGitHub }) else { continue }
                let id = "\(hostname)/\(owner)/\(repo)"
                var project = grouped[id] ?? TrackedProject(
                    id: id,
                    hostname: hostname,
                    owner: owner,
                    repo: repo,
                    originURL: origin.url,
                    usesSSH: origin.usesSSH,
                    sshAlias: hosts.first(where: { $0.matches(origin.host ?? hostname) })?.primaryAlias,
                    account: accounts.first?.user,
                    defaultBranch: nil,
                    checkouts: [],
                    worktrees: [],
                    localBranches: [],
                    originBranches: [],
                    pullRequests: [],
                    lastRefresh: nil,
                    stale: false,
                    statusNote: nil
                )
                if !project.checkouts.contains(where: { $0.path == checkout.path }) {
                    project.checkouts.append(CheckoutInfo(path: checkout.path, branch: checkout.branch, dirty: false))
                }
                grouped[id] = project
            }
            var built = grouped.values.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
            if let index = built.firstIndex(where: { project in
                project.checkouts.contains(where: { $0.path.contains("recheio-duo-ui-work") })
            }) ?? built.indices.first {
                built[index] = GitStateService.refresh(built[index])
                let selected = built[index]
                await MainActor.run {
                    self.hosts = hosts
                    self.accounts = accounts
                    self.projects = built
                    if self.selectedProjectId == nil {
                        self.selectedProjectId = selected.id
                    }
                    self.loadTasks()
                    self.scanNote = built.isEmpty ? "No GitHub checkouts found in the default folders." : "Tracking \(built.count) projects."
                    self.isRefreshing = false
                }
                await self.loadMatchedChannelItems()
            } else {
                await MainActor.run {
                    self.hosts = hosts
                    self.accounts = accounts
                    self.projects = []
                    self.scanNote = "No GitHub checkouts found in the default folders."
                    self.isRefreshing = false
                }
            }
            await self.probeSSH(hosts: hosts)
            await self.refreshRemaining(built)
        }
    }

    func refreshSelected() {
        guard let project = selectedProject else { return }
        Task.detached {
            let updated = GitStateService.refresh(project)
            await MainActor.run {
                if let index = self.projects.firstIndex(where: { $0.id == updated.id }) {
                    self.projects[index] = updated
                }
            }
        }
    }

    func select(projectId: String) {
        showingUnmatched = false
        selectedProjectId = projectId
        loadTasks()
        refreshSelected()
    }

    func selectUnmatched() {
        showingUnmatched = true
        selectedProjectId = nil
        tasks = []
    }

    func addTask() {
        guard let projectId = selectedProjectId else { return }
        let title = newTaskTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        let task = ProjectTask(
            id: UUID().uuidString,
            projectId: projectId,
            title: title,
            notes: "",
            status: .open,
            createdAt: Date(),
            doneAt: nil,
            sourceItemId: nil
        )
        store.upsert(task)
        newTaskTitle = ""
        loadTasks()
    }

    func toggle(_ task: ProjectTask) {
        var next = task
        if next.status == .open {
            next.status = .done
            next.doneAt = Date()
        } else {
            next.status = .open
            next.doneAt = nil
        }
        store.upsert(next)
        loadTasks()
    }

    func assign(_ item: ChannelItem, to projectId: String) {
        Task {
            await ChannelBridge.assign(item, to: [projectId], alwaysMap: false)
            let loaded = await ChannelBridge.cachedItems()
            await MainActor.run { self.items = loaded }
        }
    }

    func makeTask(from item: ChannelItem) {
        guard let projectId = selectedProjectId ?? item.projectIds.first else { return }
        let task = ProjectTask(
            id: UUID().uuidString,
            projectId: projectId,
            title: item.title,
            notes: item.bodyText,
            status: .open,
            createdAt: Date(),
            doneAt: nil,
            sourceItemId: item.id
        )
        store.upsert(task)
        loadTasks()
    }

    func openGhLogin() {
        let command = "gh auth login --hostname github.com --git-protocol ssh --web"
        let script = "tell application \"Terminal\" to do script \"\(command)\""
        var error: NSDictionary?
        NSAppleScript(source: script)?.executeAndReturnError(&error)
    }

    func openFolder() {
        Diagnostics.openFolder()
    }

    func loadMatchedChannelItems() async {
        items = await ChannelBridge.loadMatchedItems(projects: projects)
    }

    func openTaskCount(for projectId: String) -> Int {
        store.openTaskCount(for: projectId)
    }

    private func loadTasks() {
        guard let id = selectedProjectId else {
            tasks = []
            return
        }
        tasks = store.tasks(for: id)
    }

    private func probeSSH(hosts: [SSHHost]) async {
        let githubHosts = hosts.filter(\.looksLikeGitHub)
        var probes: [SSHProbe] = []
        for host in githubHosts.prefix(8) {
            probes.append(GitHubProbe.probe(alias: host.primaryAlias, hostname: host.hostName ?? "github.com"))
        }
        let username = probes.first(where: { $0.reachable })?.username
        await MainActor.run {
            self.probes = probes
            if let username {
                for index in self.projects.indices where self.projects[index].account == nil {
                    self.projects[index].account = username
                }
            }
        }
    }

    private func refreshRemaining(_ built: [TrackedProject]) async {
        let selectedId = await MainActor.run { self.selectedProjectId }
        for project in built where project.id != selectedId {
            let updated = GitStateService.refresh(project)
            await MainActor.run {
                if let index = self.projects.firstIndex(where: { $0.id == updated.id }) {
                    self.projects[index] = updated
                }
            }
        }
    }

    nonisolated private static func canonicalHost(_ host: String, hosts: [SSHHost]) -> String {
        if let match = hosts.first(where: { $0.matches(host) }) {
            return match.hostName ?? host
        }
        if host.contains("github") { return host.contains(".") ? host : "github.com" }
        return host
    }
}
