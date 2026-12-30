import AppKit
import Foundation
import SwiftUI

struct PendingDelete {
    var title: String
    var message: String
    var button: String
    var action: @MainActor () -> Void
}

@MainActor
@Observable
final class HarborSession {
    var shell = AppShell()
    var projects: [TrackedProject] = []
    var discoveredRepos: [TrackedProject] = []
    var userProjects: [UserProject] = [] {
        didSet { reloadChannelLinks() }
    }
    /// Slack channel ids linked to each project.
    private(set) var linkedChannels: [String: Set<String>] = [:]
    var selectedProjectId: String? {
        didSet {
            guard oldValue != selectedProjectId else { return }
            newTaskTitle = ""
        }
    }
    var selectedUserProjectId: String? {
        didSet {
            guard oldValue != selectedUserProjectId else { return }
            newTaskTitle = ""
            newAssetTitle = ""
            newAssetTarget = ""
            newSecretName = ""
            newSecretValue = ""
            newSecretFileURL = nil
            secretNote = ""
            revealedSecretId = nil
        }
    }
    var showingUnmatched = false
    var workspaceTab: WorkspaceTab = .overview
    var detailSelection: DetailSelection?
    var showNewProject = false
    var addRepoProjectId: String?
    var newProjectName = ""
    var items: [ChannelItem] = [] {
        didSet {
            sortUnfiled()
        }
    }
    private(set) var unmatchedItems: [ChannelItem] = []
    private(set) var dismissedCount = 0
    var pendingDelete: PendingDelete?
    @ObservationIgnored private var channelImport: Task<Void, Never>?
    @ObservationIgnored private var importAgain = false
    private(set) var storeUnavailable = false
    private(set) var openTaskCounts: [String: Int] = [:]
    var tasks: [ProjectTask] = []
    var probes: [SSHProbe] = []
    var accounts: [GitHubAccount] = []
    var hosts: [SSHHost] = []
    var connections = ConnectionStatus()
    var isRefreshing = false
    var filter = ""
    var newTaskTitle = ""
    var taskComposerFocus = 0
    var projectAssets: [ProjectAsset] = []
    var newAssetTitle = ""
    var newAssetTarget = ""
    var projectNotes: [ProjectNote] = []
    var selectedNoteId: String?
    var noteTitleDraft = ""
    var noteBodyDraft = ""
    var noteBodyRTF = Data()
    /// Set by the note editor. Copies unsaved typing into the drafts.
    @ObservationIgnored var flushNoteEditor: ((_ noteId: String?, _ epoch: Int) -> Void)?
    var noteEditorEpoch = 0
    var noteTitleFocus = 0
    var projectSecrets: [ProjectSecret] = []
    var newSecretName = ""
    var newSecretValue = ""
    var newSecretKind: ProjectSecretKind = .string
    var newSecretFileURL: URL?
    var revealedSecretId: String?
    var secretNote = ""
    var projectSlackChannels: [ProjectSlackChannel] = []
    var availableSlackChannels: [SlackChannelChoice] = []
    var selectedSlackChannelId = ""
    var slackLinkNote = ""
    var isSlackBusy = false
    @ObservationIgnored private var workLoad: Task<Void, Never>?
    @ObservationIgnored private var workProjectId: String?
    var mailRules: [ProjectMailRule] = []
    var dropFailure: String?
    var newMailRule = ""
    var workSources: [WorkSource] = []
    var workItems: [WorkItem] = []
    var workChoices: [WorkSource] = []
    var selectedWorkChoiceId = ""
    var workNote = ""
    var isWorkBusy = false
    var scanNote = "Scanning local checkouts…"
    var aiSessions: [AISession] = []
    var aiSkills: [AISkill] = []
    var projectAISessions: [LabeledAISession] = []
    var projectAISkills: [LabeledAISkill] = []

    private let store = HarborStore()
    private var refreshTask: Task<Void, Never>?
    private var storeObserver: NSObjectProtocol?
    private var noteSaveTask: Task<Void, Never>?

    var selectedProject: TrackedProject? {
        projects.first(where: { $0.id == selectedProjectId })
    }

    var selectedUserProject: UserProject? {
        userProjects.first(where: { $0.id == selectedUserProjectId })
    }

    var showingProjectOverview: Bool {
        !showingUnmatched && selectedProjectId == nil && selectedUserProject != nil
    }

    func repos(in userProject: UserProject) -> [TrackedProject] {
        userProject.repoIds.compactMap { repo(for: $0) }
    }

    var filteredProjects: [TrackedProject] {
        let q = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return projects }
        return projects.filter { $0.title.localizedCaseInsensitiveContains(q) || ($0.primaryPath ?? "").localizedCaseInsensitiveContains(q) }
    }

    var filteredUserProjects: [UserProject] {
        let q = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return userProjects }
        return userProjects.compactMap { project in
            if project.name.localizedCaseInsensitiveContains(q) {
                return project
            }
            let repoIds = project.repoIds.filter { repoId in
                guard let repo = repo(for: repoId) else { return false }
                return repo.title.localizedCaseInsensitiveContains(q) || (repo.primaryPath ?? "").localizedCaseInsensitiveContains(q)
            }
            guard !repoIds.isEmpty else { return nil }
            return UserProject(id: project.id, name: project.name, repoIds: repoIds)
        }
    }

    func repo(for repoId: String) -> TrackedProject? {
        projects.first(where: { $0.id == repoId }) ?? discoveredRepos.first(where: { $0.id == repoId })
    }

    func aiSession(for id: String) -> (session: AISession, note: String)? {
        if let session = aiSessions.first(where: { $0.id == id }) {
            return (session, selectedProject?.title ?? URL(fileURLWithPath: session.folder).lastPathComponent)
        }
        if let labeled = projectAISessions.first(where: { $0.id == id }) {
            return (labeled.session, labeled.repoTitle)
        }
        return nil
    }

    func aiSkill(for id: String) -> (skill: AISkill, note: String)? {
        if let skill = aiSkills.first(where: { $0.id == id }) {
            return (skill, skill.scope == "global" ? "global" : "repo")
        }
        if let labeled = projectAISkills.first(where: { $0.id == id }) {
            return (labeled.skill, labeled.repoTitle)
        }
        return nil
    }

    func channelItem(for id: String) -> ChannelItem? {
        items.first(where: { $0.id == id })
    }

    /// Messages of the open page, newest first. A project also gets what matched
    /// any of its repos and what was said in its linked Slack channels.
    var matchedItems: [ChannelItem] {
        var ids: Set<String> = []
        var channels: Set<String> = []
        if let id = selectedProjectId {
            ids = [id]
        } else if let project = selectedUserProject {
            ids = Set(repos(in: project).map(\.id) + [project.id])
            channels = linkedChannels[project.id] ?? []
        }
        return items
            .filter { !ids.isDisjoint(with: $0.projectIds) || ($0.source == .slack && channels.contains($0.conversationId)) }
            .sorted { $0.receivedAt > $1.receivedAt }
    }

    private func reloadChannelLinks() {
        linkedChannels = Dictionary(uniqueKeysWithValues: userProjects.map {
            ($0.id, Set(store.slackChannels(for: $0.id).map(\.channelId)))
        })
        sortUnfiled()
    }

    /// Unfiled means no project id and no linked channel.
    private func sortUnfiled() {
        let linked = linkedChannels.values.reduce(into: Set<String>()) { $0.formUnion($1) }
        let unfiled = items.filter { $0.projectIds.isEmpty && !($0.source == .slack && linked.contains($0.conversationId)) }
        unmatchedItems = unfiled.filter { !$0.dismissed }
        dismissedCount = unfiled.filter(\.dismissed).count
    }

    func start() {
        // Reopening the window calls this again.
        guard refreshTask == nil else { return }
        Task { connections.ghAvailable = await ProcessRunner.offMain { ProcessRunner.findExecutable("gh") != nil } }
        storeUnavailable = !store.isOpen
        userProjects = store.userProjects()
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
        storeObserver = NotificationCenter.default.addObserver(
            forName: HarborStoreLocation.didRelocate,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.reloadAfterStoreMove()
            }
        }
        Task { @MainActor in
            if ServiceOnboarding.shouldPresentOnLaunch() {
                shell.showServiceOnboarding = true
            }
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
            let built = grouped.values.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
            await MainActor.run {
                self.hosts = hosts
                self.accounts = accounts
                self.discoveredRepos = built
                self.userProjects = self.store.userProjects()
                self.projects = self.trackedAddedRepos(from: built)
                if let selected = self.selectedProjectId, !self.projects.contains(where: { $0.id == selected }) {
                    self.selectedProjectId = nil
                }
                if let selectedUser = self.selectedUserProjectId, !self.userProjects.contains(where: { $0.id == selectedUser }) {
                    self.selectedUserProjectId = nil
                }
                self.loadTasks()
                self.loadProjectNotes()
                self.loadProjectSecrets()
                self.scanNote = built.isEmpty
                    ? "No GitHub checkouts found in the default folders."
                    : "Found \(built.count) local checkouts."
                self.loadLocalAI()
                self.loadProjectAI()
            }
            await self.startChannelImport()
            if let selected = await MainActor.run(body: { self.selectedProject }) {
                await self.refreshRepos([selected])
                await MainActor.run { self.loadLocalAI() }
            } else if let overviewRepos = await MainActor.run(body: { self.selectedUserProject.map { self.repos(in: $0) } }) {
                await self.refreshRepos(overviewRepos)
            }
            await self.probeSSH(hosts: hosts)
            let added = await MainActor.run { self.projects }
            await self.refreshRemaining(added)
            await MainActor.run { self.isRefreshing = false }
        }
    }

    func refreshSelected() {
        if let project = selectedProject {
            Task {
                await refreshRepos([project])
                loadLocalAI()
            }
            return
        }
        guard let userProject = selectedUserProject else { return }
        loadProjectWork()
        let overviewRepos = repos(in: userProject)
        Task.detached {
            await self.refreshRepos(overviewRepos)
            await MainActor.run { self.loadProjectAI() }
        }
    }

    func select(projectId: String) {
        showingUnmatched = false
        workspaceTab = .overview
        detailSelection = nil
        selectedProjectId = projectId
        if selectedUserProjectId == nil || !(selectedUserProject?.repoIds.contains(projectId) ?? false) {
            selectedUserProjectId = userProjects.first(where: { $0.repoIds.contains(projectId) })?.id
        }
        aiSessions = []
        aiSkills = []
        projectAISessions = []
        projectAISkills = []
        availableSlackChannels = []
        selectedSlackChannelId = ""
        slackLinkNote = ""
        loadTasks()
        loadLocalAI()
        loadProjectAssets()
        loadProjectNotes()
        loadProjectSecrets()
        loadProjectSlackChannels()
        refreshSelected()
    }

    func selectUserProject(id: String) {
        showingUnmatched = false
        workspaceTab = .overview
        detailSelection = nil
        selectedUserProjectId = id
        selectedProjectId = nil
        aiSessions = []
        aiSkills = []
        projectAISessions = []
        projectAISkills = []
        availableSlackChannels = []
        selectedSlackChannelId = ""
        slackLinkNote = ""
        loadTasks()
        loadProjectAssets()
        loadProjectNotes()
        loadProjectSecrets()
        loadProjectSlackChannels()
        loadProjectWork()
        newMailRule = ""
        mailRules = store.mailRules()
        loadProjectAI()
        refreshSelected()
    }

    func selectUnmatched() {
        saveSelectedNote()
        showingUnmatched = true
        workspaceTab = .overview
        detailSelection = nil
        selectedProjectId = nil
        selectedUserProjectId = nil
        tasks = []
        aiSessions = []
        aiSkills = []
        projectAISessions = []
        projectAISkills = []
        projectAssets = []
        newAssetTitle = ""
        newAssetTarget = ""
        clearNotes()
        clearSecrets()
        projectSlackChannels = []
        availableSlackChannels = []
        selectedSlackChannelId = ""
        slackLinkNote = ""
    }

    func beginNewProject() {
        newProjectName = ""
        showNewProject = true
    }

    func createProject() {
        let name = newProjectName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let id = UUID().uuidString
        store.insertProject(id: id, name: name)
        userProjects = store.userProjects()
        newProjectName = ""
        showNewProject = false
        selectUserProject(id: id)
        beginAddRepo(projectId: id)
    }

    func addMailRule() {
        let value = newMailRule.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let projectId = selectedUserProjectId, value.count > 2 else { return }
        store.addMailRule(ProjectMailRule(projectId: projectId, value: value))
        newMailRule = ""
        applyMailRules()
    }

    func removeMailRule(_ rule: ProjectMailRule) {
        store.removeMailRule(rule)
        applyMailRules()
    }

    private func applyMailRules() {
        mailRules = store.mailRules()
        Task {
            await ChannelPipeline.shared.syncSpark()
            items = await ChannelBridge.cachedItems()
        }
    }

    func renameProject(id: String, to newName: String) {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        store.renameProject(id: id, name: name)
        userProjects = store.userProjects()
    }

    func beginAddRepo(projectId: String) {
        addRepoProjectId = projectId
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.canCreateDirectories = false
        panel.prompt = "Add"
        panel.message = "Choose one or more git checkouts to add to this project."
        let projectsRoot = URL(fileURLWithPath: "/Volumes/Lexar/Projects")
        if FileManager.default.fileExists(atPath: projectsRoot.path) {
            panel.directoryURL = projectsRoot
        }
        guard panel.runModal() == .OK else { return }
        addFolders(panel.urls)
    }

    func addFolders(_ urls: [URL]) {
        guard let projectId = addRepoProjectId else { return }
        var addedIds: [String] = []
        var skipped = 0
        for url in urls {
            let path = url.standardizedFileURL.path
            guard let checkout = RepoScanner.inspectCheckout(at: url),
                  let project = trackedProject(from: checkout, hosts: hosts, accounts: accounts)
            else {
                skipped += 1
                continue
            }
            store.addRepo(projectId: projectId, repoId: project.id, checkoutPath: path)
            if let index = discoveredRepos.firstIndex(where: { $0.id == project.id }) {
                if !discoveredRepos[index].checkouts.contains(where: { $0.path == path }) {
                    discoveredRepos[index].checkouts.append(CheckoutInfo(path: path, branch: checkout.branch, dirty: false))
                }
            } else {
                discoveredRepos.append(project)
            }
            addedIds.append(project.id)
        }
        userProjects = store.userProjects()
        projects = trackedAddedRepos(from: discoveredRepos)
        if skipped == 1 {
            scanNote = "Skipped 1 folder that is not a git checkout."
        } else if skipped > 1 {
            scanNote = "Skipped \(skipped) folders that are not git checkouts."
        } else if addedIds.count == 1 {
            scanNote = "Added 1 repo."
        } else if addedIds.count > 1 {
            scanNote = "Added \(addedIds.count) repos."
        }
        if !addedIds.isEmpty {
            selectUserProject(id: projectId)
        }
    }

    func confirmRemoveProject(id: String, name: String) {
        pendingDelete = PendingDelete(
            title: "Remove “\(name)”?",
            message: "Its tasks, notes, secrets and files kept in Harbor are deleted. Your repositories are not touched. This cannot be undone.",
            button: "Remove project"
        ) { [weak self] in self?.removeProject(id: id) }
    }

    func confirmDeleteSelectedNote() {
        guard let id = selectedNoteId else { return }
        let title = noteTitleDraft.isEmpty ? "this note" : "“\(noteTitleDraft)”"
        pendingDelete = PendingDelete(title: "Delete \(title)?", message: "This cannot be undone.", button: "Delete note") { [weak self] in
            guard self?.selectedNoteId == id else { return }
            self?.deleteSelectedNote()
        }
    }

    func confirmRemoveSecret(_ secret: ProjectSecret) {
        pendingDelete = PendingDelete(title: "Delete “\(secret.name)”?", message: "This cannot be undone.", button: "Delete secret") { [weak self] in
            self?.removeProjectSecret(secret)
        }
    }

    func removeProject(id: String) {
        let removedRepoIds = Set(userProjects.first(where: { $0.id == id })?.repoIds ?? [])
        ProjectSecretStore.deleteAll(store.secrets(for: id), projectId: id)
        NoteImageStore.deleteProject(projectId: id)
        let assets = store.assets(for: id)
        store.deleteProject(id: id)
        assets.forEach(trashCopy)
        userProjects = store.userProjects()
        projects = trackedAddedRepos(from: discoveredRepos)
        if selectedUserProjectId == id {
            selectedUserProjectId = nil
            selectedProjectId = nil
            tasks = []
            aiSessions = []
            aiSkills = []
            projectAISessions = []
            projectAISkills = []
            projectAssets = []
            newAssetTitle = ""
            newAssetTarget = ""
            clearNotes()
            clearSecrets()
            projectSlackChannels = []
            availableSlackChannels = []
            selectedSlackChannelId = ""
            slackLinkNote = ""
        } else if let selected = selectedProjectId, removedRepoIds.contains(selected), !projects.contains(where: { $0.id == selected }) {
            selectedProjectId = nil
            loadTasks()
            loadLocalAI()
            loadProjectAI()
        }
    }

    func removeRepo(projectId: String, repoId: String) {
        store.removeRepo(projectId: projectId, repoId: repoId)
        userProjects = store.userProjects()
        projects = trackedAddedRepos(from: discoveredRepos)
        if selectedProjectId == repoId, !projects.contains(where: { $0.id == repoId }) {
            selectedProjectId = nil
            selectedUserProjectId = projectId
            loadTasks()
            loadLocalAI()
            loadProjectAI()
        } else if selectedUserProjectId == projectId, selectedProjectId == nil {
            loadProjectAI()
            loadProjectAssets()
            loadProjectSlackChannels()
        }
    }

    private func trackedAddedRepos(from discovered: [TrackedProject]) -> [TrackedProject] {
        let memberships = store.memberships()
        var byId: [String: TrackedProject] = [:]
        for membership in memberships {
            var repo = discovered.first(where: { $0.id == membership.repoId })
                ?? discovered.first(where: { $0.checkouts.contains(where: { $0.path == membership.checkoutPath }) })
            if repo == nil, let checkout = RepoScanner.inspectCheckout(at: URL(fileURLWithPath: membership.checkoutPath)) {
                repo = trackedProject(from: checkout, hosts: hosts, accounts: accounts)
            }
            guard var repo else { continue }
            if let index = repo.checkouts.firstIndex(where: { $0.path == membership.checkoutPath }) {
                let chosen = repo.checkouts.remove(at: index)
                repo.checkouts.insert(chosen, at: 0)
            } else {
                repo.checkouts.insert(CheckoutInfo(path: membership.checkoutPath, branch: nil, dirty: false), at: 0)
            }
            byId[repo.id] = repo
        }
        return byId.values
            .map { keepingGitState($0) }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    func beginNewTask() {
        workspaceTab = .tasks
        let title = newTaskTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if title.isEmpty {
            taskComposerFocus += 1
            return
        }
        addTask()
    }

    func addTask() {
        guard let projectId = selectedProjectId ?? selectedUserProjectId else { return }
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

    func removeTask(_ task: ProjectTask) {
        store.deleteTask(id: task.id)
        if detailSelection == .task(task.id) {
            detailSelection = nil
        }
        loadTasks()
    }

    func addProjectAsset() {
        guard let projectId = selectedUserProjectId else { return }
        let title = newAssetTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let target = newAssetTarget.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, !target.isEmpty else { return }
        store.upsert(
            ProjectAsset(
                id: UUID().uuidString,
                projectId: projectId,
                title: title,
                target: target,
                createdAt: Date()
            )
        )
        newAssetTitle = ""
        newAssetTarget = ""
        loadProjectAssets()
    }

    /// Files are copied into Harbor's folder; a dragged web address is kept as a link.
    func addDropped(_ urls: [URL]) {
        guard let project = openProject else { return }
        Task {
            var failed: [String] = []
            for url in urls {
                var title = url.lastPathComponent
                var target = url.absoluteString
                if url.isFileURL {
                    do {
                        target = try await ProcessRunner.offMain {
                            Result { try HarborFiles.store(url, project: project.name).path }
                        }.get()
                    } catch {
                        failed.append("\(title): \(error.localizedDescription)")
                        continue
                    }
                } else {
                    title = url.host() ?? target
                }
                guard userProjects.contains(where: { $0.id == project.id }) else { return }
                store.upsert(ProjectAsset(id: UUID().uuidString, projectId: project.id, title: title, target: target, createdAt: Date()))
            }
            // Show where they went, unless another project was opened meanwhile.
            if openProject?.id == project.id {
                selectUserProject(id: project.id)
                selectTab(.files)
                loadProjectAssets()
            }
            dropFailure = failed.isEmpty ? nil : failed.joined(separator: "\n")
        }
    }

    func removeProjectAsset(_ asset: ProjectAsset) {
        store.deleteAsset(id: asset.id)
        trashCopy(of: asset)
        if detailSelection == .asset(asset.id) {
            detailSelection = nil
        }
        loadProjectAssets()
    }

    /// Harbor's own copy goes to the Trash once no row points at it.
    /// A linked original is left alone.
    private func trashCopy(of asset: ProjectAsset) {
        guard asset.target.hasPrefix("/"), !store.hasAsset(target: asset.target) else { return }
        let file = URL(fileURLWithPath: asset.target)
        guard HarborFiles.isCopy(file) else { return }
        try? FileManager.default.trashItem(at: file, resultingItemURL: nil)
    }

    func openProjectAsset(_ asset: ProjectAsset) {
        let raw = asset.target.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }
        if raw.contains("://"), let url = URL(string: raw) {
            NSWorkspace.shared.open(url)
            return
        }
        let path = (raw as NSString).expandingTildeInPath
        NSWorkspace.shared.open(URL(fileURLWithPath: path))
    }

    func loadSlackChannelsForLinking() {
        isSlackBusy = true
        slackLinkNote = "Loading Slack channels…"
        Task {
            var channels: [SlackChannelChoice] = []
            var notes: [String] = []
            var seen = Set<String>()
            for workspace in ChannelSecrets.savedSlackWorkspaces() {
                let result = await SlackIngestor.listChannels(teamId: workspace.teamId, workspaceName: workspace.name)
                for channel in result.channels where seen.insert(channel.id).inserted {
                    channels.append(channel)
                }
                if let failure = result.failure {
                    notes.append("\(workspace.name): \(failure)")
                }
            }
            let cached = await ProcessRunner.offMain { SlackDesktopCache.channelChoices() }
            var cachedAdded = 0
            for channel in cached where seen.insert(channel.id).inserted {
                channels.append(channel)
                cachedAdded += 1
            }
            if cachedAdded > 0 {
                notes.append("\(cachedAdded) channels came from the Slack desktop cache.")
            }
            await MainActor.run {
                self.availableSlackChannels = channels
                if self.selectedSlackChannelId.isEmpty || !channels.contains(where: { $0.id == self.selectedSlackChannelId }) {
                    self.selectedSlackChannelId = channels.first?.id ?? ""
                }
                self.isSlackBusy = false
                if channels.isEmpty {
                    self.slackLinkNote = notes.isEmpty
                        ? "No Slack channels were readable. Connect a token or scan the Slack desktop cache."
                        : notes.joined(separator: " ")
                } else {
                    self.slackLinkNote = notes.isEmpty ? "\(channels.count) channels ready to link." : "\(channels.count) channels ready to link. \(notes.joined(separator: " "))"
                }
            }
        }
    }

    func linkSelectedSlackChannel() {
        guard let projectId = selectedUserProjectId else { return }
        guard let choice = availableSlackChannels.first(where: { $0.id == selectedSlackChannelId }) else {
            slackLinkNote = "Load Slack channels, then pick one to link."
            return
        }
        store.linkSlackChannel(
            ProjectSlackChannel(
                projectId: projectId,
                teamId: choice.teamId,
                channelId: choice.channelId,
                channelName: choice.channelName,
                workspaceName: choice.workspaceName
            )
        )
        loadProjectSlackChannels()
        reloadChannelLinks()
        startChannelImport()
        slackLinkNote = "Linked \(choice.channelName) from \(choice.workspaceName)."
    }

    func unlinkSlackChannel(_ channel: ProjectSlackChannel) {
        store.unlinkSlackChannel(projectId: channel.projectId, teamId: channel.teamId, channelId: channel.channelId)
        loadProjectSlackChannels()
        reloadChannelLinks()
        slackLinkNote = "Unlinked \(channel.channelName)."
    }

    func importLinkedSlackAssets() {
        guard let projectId = selectedUserProjectId else { return }
        let channels = projectSlackChannels
        guard !channels.isEmpty else {
            slackLinkNote = "Link a Slack channel before importing files and links."
            return
        }
        isSlackBusy = true
        slackLinkNote = "Importing files and links…"
        Task {
            var imported = 0
            var notes: [String] = []
            for channel in channels {
                let tokenResult = await SlackIngestor.importAssets(from: channel)
                if tokenResult.failure == nil {
                    for asset in tokenResult.assets {
                        store.upsert(asset)
                        imported += 1
                    }
                    continue
                }
                let cacheResult = await ProcessRunner.offMain { SlackDesktopCache.importAssets(from: channel) }
                for asset in cacheResult.assets {
                    store.upsert(asset)
                    imported += 1
                }
                if cacheResult.assets.isEmpty {
                    let tokenNote = tokenResult.failure ?? "Slack token import failed."
                    let cacheNote = cacheResult.note ?? "The Slack desktop cache had no files or links."
                    notes.append("\(channel.channelName): \(tokenNote) \(cacheNote)")
                } else if let cacheNote = cacheResult.note {
                    notes.append("\(channel.channelName): \(cacheNote)")
                }
            }
            await MainActor.run {
                self.loadProjectAssets()
                self.isSlackBusy = false
                guard self.selectedUserProjectId == projectId else { return }
                if imported == 0 {
                    self.slackLinkNote = notes.isEmpty
                        ? "The linked channels were readable, but no files or links were found."
                        : notes.joined(separator: " ")
                } else {
                    let extra = notes.isEmpty ? "" : " \(notes.joined(separator: " "))"
                    self.slackLinkNote = "Imported \(imported) files and links.\(extra)"
                }
            }
        }
    }

    func assign(_ item: ChannelItem, to projectId: String) {
        Task {
            await ChannelBridge.assign(item, to: [projectId], alwaysMap: false)
            let loaded = await ChannelBridge.cachedItems()
            await MainActor.run {
                self.items = loaded
                if self.detailSelection == .item(item.id) {
                    self.detailSelection = nil
                }
            }
        }
    }

    func makeTask(from item: ChannelItem) {
        let openProject = showingUnmatched ? nil : selectedProjectId ?? selectedUserProjectId
        guard let projectId = openProject ?? item.projectIds.first else { return }
        let task = ProjectTask(
            id: UUID().uuidString,
            projectId: projectId,
            title: taskTitle(for: item),
            notes: item.displayBody,
            status: .open,
            createdAt: Date(),
            doneAt: nil,
            sourceItemId: item.id
        )
        store.upsert(task)
        loadTasks()
    }

    /// A Slack title is only its channel, so the message's first line names the task.
    private func taskTitle(for item: ChannelItem) -> String {
        guard item.source == .slack,
              let line = item.displayBody.split(whereSeparator: \.isNewline).first
        else { return item.displayTitle }
        return String(line.prefix(80))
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

    func dismiss(_ item: ChannelItem) {
        Task {
            await ChannelBridge.dismiss(item)
            items = await ChannelBridge.cachedItems()
            if detailSelection == .item(item.id) { detailSelection = nil }
        }
    }

    func restoreDismissed() {
        Task {
            await ChannelBridge.restoreDismissed()
            items = await ChannelBridge.cachedItems()
        }
    }

    /// One import at a time; a slow one does not hold up git or pull requests.
    private func startChannelImport() {
        guard channelImport == nil else {
            importAgain = true
            return
        }
        channelImport = Task {
            repeat {
                importAgain = false
                await loadMatchedChannelItems()
            } while importAgain
            channelImport = nil
        }
    }

    func loadMatchedChannelItems() async {
        items = await ChannelBridge.loadMatchedItems(projects: projects)
    }

    func openTaskCount(for projectId: String) -> Int {
        openTaskCounts[projectId] ?? 0
    }

    func loadLocalAI() {
        guard let project = selectedProject else {
            aiSessions = []
            aiSkills = []
            return
        }
        let projectId = project.id
        Task {
            let result = await ProcessRunner.offMain { LocalAIScanner.scan(for: project) }
            await MainActor.run {
                guard self.selectedProjectId == projectId else { return }
                self.aiSessions = result.sessions
                self.aiSkills = result.skills
            }
        }
    }

    func loadProjectAI() {
        guard selectedProjectId == nil, let userProject = selectedUserProject else {
            projectAISessions = []
            projectAISkills = []
            return
        }
        let projectId = userProject.id
        let overviewRepos = repos(in: userProject)
        Task {
            var sessions: [LabeledAISession] = []
            var skills: [LabeledAISkill] = []
            var seenGlobal = Set<String>()
            for repo in overviewRepos {
                let result = await ProcessRunner.offMain { LocalAIScanner.scan(for: repo) }
                sessions.append(contentsOf: result.sessions.map {
                    LabeledAISession(repoId: repo.id, repoTitle: repo.title, session: $0)
                })
                for skill in result.skills {
                    if skill.scope == "global" {
                        guard seenGlobal.insert(skill.id).inserted else { continue }
                        skills.append(LabeledAISkill(repoId: "global", repoTitle: "global", skill: skill))
                    } else {
                        skills.append(LabeledAISkill(repoId: repo.id, repoTitle: repo.title, skill: skill))
                    }
                }
            }
            sessions.sort { ($0.session.updatedAt ?? .distantPast) > ($1.session.updatedAt ?? .distantPast) }
            await MainActor.run {
                guard self.selectedUserProjectId == projectId, self.selectedProjectId == nil else { return }
                self.projectAISessions = sessions
                self.projectAISkills = skills
            }
        }
    }

    func retryStore() {
        HarborStore.reopenAll()
        storeUnavailable = !store.isOpen
        if !storeUnavailable {
            reloadAfterStoreMove()
            refresh()
        }
    }

    func useDefaultStore() {
        UserDefaults.standard.removeObject(forKey: HarborStoreLocation.defaultsKey)
        retryStore()
    }

    private func reloadAfterStoreMove() {
        userProjects = store.userProjects()
        if let selectedUser = selectedUserProjectId, !userProjects.contains(where: { $0.id == selectedUser }) {
            selectedUserProjectId = nil
        }
        detailSelection = nil
        clearNotes()
        loadTasks()
        loadProjectAssets()
        loadProjectNotes()
        loadProjectSecrets()
        loadProjectSlackChannels()
        Task { items = await ChannelBridge.cachedItems() }
    }

    func selectTab(_ tab: WorkspaceTab) {
        if workspaceTab == .notes {
            saveSelectedNote()
        }
        if workspaceTab == .secrets {
            revealedSecretId = nil
        }
        if tab == .notes || tab == .secrets {
            detailSelection = nil
        }
        workspaceTab = tab
    }

    func beginAddSecret() {
        workspaceTab = .secrets
        detailSelection = nil
    }

    func chooseSecretFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.message = "Choose a file to keep with this project. Harbor copies it into the store folder."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        newSecretFileURL = url
        if newSecretName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            newSecretName = url.lastPathComponent
        }
    }

    func addProjectSecret() {
        guard let projectId = selectedUserProjectId else { return }
        let name = newSecretName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let id = UUID().uuidString
        var secret = ProjectSecret(id: id, projectId: projectId, name: name, kind: .string, fileName: nil, createdAt: Date())
        switch newSecretKind {
        case .string:
            guard !newSecretValue.isEmpty else { return }
            guard ProjectSecretStore.saveString(newSecretValue, projectId: projectId, secretId: id) else {
                secretNote = "The Keychain did not save that value. Nothing was added."
                return
            }
        case .file:
            guard let source = newSecretFileURL else { return }
            do {
                try ProjectSecretStore.copyFile(from: source, projectId: projectId, secretId: id)
            } catch {
                secretNote = "Harbor could not copy that file."
                return
            }
            secret.kind = .file
            secret.fileName = source.lastPathComponent
        }
        guard store.upsert(secret) else {
            ProjectSecretStore.delete(secret)
            secretNote = "Harbor could not write to its store. Nothing was added."
            return
        }
        newSecretName = ""
        newSecretValue = ""
        newSecretFileURL = nil
        secretNote = ""
        revealedSecretId = nil
        loadProjectSecrets()
    }

    func toggleReveal(_ secret: ProjectSecret) {
        guard secret.kind == .string else { return }
        revealedSecretId = revealedSecretId == secret.id ? nil : secret.id
    }

    func revealedValue(for secret: ProjectSecret) -> String? {
        guard revealedSecretId == secret.id, secret.kind == .string else { return nil }
        return ProjectSecretStore.stringValue(projectId: secret.projectId, secretId: secret.id)
    }

    func copySecret(_ secret: ProjectSecret) {
        guard let value = ProjectSecretStore.copy(for: secret) else {
            secretNote = "Harbor could not read that secret."
            return
        }
        ProjectSecretStore.paste(value)
        secretNote = secret.kind == .file ? "Copied the file path." : "Copied."
    }

    func removeProjectSecret(_ secret: ProjectSecret) {
        ProjectSecretStore.delete(secret)
        store.deleteSecret(id: secret.id)
        if revealedSecretId == secret.id {
            revealedSecretId = nil
        }
        loadProjectSecrets()
    }

    func beginNewNote() {
        guard selectedUserProjectId != nil else { return }
        saveSelectedNote()
        workspaceTab = .notes
        detailSelection = nil
        createNote()
    }

    func createNote() {
        guard let projectId = selectedUserProjectId else { return }
        saveSelectedNote()
        let now = Date()
        let note = ProjectNote(
            id: UUID().uuidString,
            projectId: projectId,
            title: "",
            body: "",
            bodyRTF: nil,
            createdAt: now,
            updatedAt: now
        )
        guard store.upsert(note) else {
            Diagnostics.logError("Could not create a note in the store.")
            return
        }
        projectNotes = store.notes(for: projectId)
        selectedNoteId = note.id
        noteTitleDraft = ""
        noteBodyDraft = ""
        noteBodyRTF = Data()
        noteEditorEpoch += 1
        noteTitleFocus += 1
    }

    func selectNote(_ id: String) {
        guard selectedNoteId != id else { return }
        saveSelectedNote()
        selectedNoteId = id
        guard let note = projectNotes.first(where: { $0.id == id }) else { return }
        noteTitleDraft = note.title
        noteBodyDraft = note.body
        noteBodyRTF = note.bodyRTF ?? Data()
        noteEditorEpoch += 1
    }

    func scheduleNoteSave() {
        noteSaveTask?.cancel()
        noteSaveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            self?.saveSelectedNote()
        }
    }

    func saveSelectedNote() {
        noteSaveTask?.cancel()
        noteSaveTask = nil
        flushNoteEditor?(selectedNoteId, noteEditorEpoch)
        guard let id = selectedNoteId,
              var note = projectNotes.first(where: { $0.id == id })
        else { return }
        let nextRTF = noteBodyRTF.isEmpty ? nil : noteBodyRTF
        guard note.title != noteTitleDraft || note.body != noteBodyDraft || note.bodyRTF != nextRTF else { return }
        note.title = noteTitleDraft
        note.body = noteBodyDraft
        note.bodyRTF = nextRTF
        note.updatedAt = Date()
        guard store.upsert(note) else {
            // Keep the old in-memory copy so the next save tries again.
            Diagnostics.logError("Could not save a note to the store.")
            return
        }
        if let index = projectNotes.firstIndex(where: { $0.id == id }) {
            projectNotes[index] = note
            projectNotes.sort { $0.updatedAt > $1.updatedAt }
        }
    }

    func deleteSelectedNote() {
        guard let id = selectedNoteId else { return }
        noteSaveTask?.cancel()
        noteSaveTask = nil
        if let projectId = selectedUserProjectId {
            NoteImageStore.deleteNote(projectId: projectId, noteId: id)
        }
        store.deleteNote(id: id)
        selectedNoteId = nil
        noteTitleDraft = ""
        noteBodyDraft = ""
        noteBodyRTF = Data()
        noteEditorEpoch += 1
        loadProjectNotes()
    }

    func openNote(_ note: ProjectNote) {
        selectTab(.notes)
        selectNote(note.id)
    }

    private func loadTasks() {
        openTaskCounts = store.openTaskCounts()
        guard let id = selectedProjectId ?? selectedUserProjectId else {
            tasks = []
            return
        }
        tasks = store.tasks(for: id)
    }

    private func loadProjectAssets() {
        guard let projectId = selectedUserProjectId else {
            projectAssets = []
            return
        }
        projectAssets = store.assets(for: projectId)
    }

    private func loadProjectNotes() {
        saveSelectedNote()
        guard let projectId = selectedUserProjectId else {
            clearNotes()
            return
        }
        let previousId = selectedNoteId
        projectNotes = store.notes(for: projectId)
        if let previousId, projectNotes.contains(where: { $0.id == previousId }) {
            selectedNoteId = previousId
            return
        }
        if let first = projectNotes.first {
            selectedNoteId = first.id
            noteTitleDraft = first.title
            noteBodyDraft = first.body
            noteBodyRTF = first.bodyRTF ?? Data()
            noteEditorEpoch += 1
        } else {
            selectedNoteId = nil
            noteTitleDraft = ""
            noteBodyDraft = ""
            noteBodyRTF = Data()
            noteEditorEpoch += 1
        }
    }

    private func clearNotes() {
        noteSaveTask?.cancel()
        noteSaveTask = nil
        projectNotes = []
        selectedNoteId = nil
        noteTitleDraft = ""
        noteBodyDraft = ""
        noteBodyRTF = Data()
        noteEditorEpoch += 1
    }

    private func loadProjectSecrets() {
        guard let projectId = selectedUserProjectId else {
            clearSecrets()
            return
        }
        projectSecrets = store.secrets(for: projectId)
        if let revealedSecretId, !projectSecrets.contains(where: { $0.id == revealedSecretId }) {
            self.revealedSecretId = nil
        }
    }

    private func clearSecrets() {
        projectSecrets = []
        newSecretName = ""
        newSecretValue = ""
        newSecretKind = .string
        newSecretFileURL = nil
        revealedSecretId = nil
        secretNote = ""
    }

    /// Fetches the open tickets and cards of the selected project's linked sources.
    func loadProjectWork() {
        let projectId = selectedUserProjectId
        let sources = projectId.map { store.workSources(for: $0) } ?? []
        // Keep what is on screen while the same project reloads.
        if sources != workSources || projectId != workProjectId {
            workProjectId = projectId
            workSources = sources
            workItems = []
            workNote = ""
        }
        workLoad?.cancel()
        isWorkBusy = !sources.isEmpty
        guard !sources.isEmpty else { return }
        workLoad = Task {
            var items: [WorkItem] = []
            var notes: [String] = []
            for source in sources {
                let result = await WorkItems.fetch(source)
                items += result.items
                if let note = result.note { notes.append(note) }
            }
            guard !Task.isCancelled, selectedUserProjectId == projectId else { return }
            workItems = items.sorted { $0.updated > $1.updated }
            workNote = notes.joined(separator: " ")
            isWorkBusy = false
        }
    }

    func loadWorkChoices() {
        workNote = "Loading projects and boards…"
        Task {
            let result = await WorkItems.choices()
            workChoices = result.sources
            selectedWorkChoiceId = result.sources.first?.id ?? ""
            if !result.notes.isEmpty {
                workNote = result.notes.joined(separator: " ")
            } else {
                workNote = result.sources.isEmpty ? "Connect Jira or Trello under Connections first." : ""
            }
        }
    }

    func linkSelectedWork() {
        guard let projectId = selectedUserProjectId,
              let source = workChoices.first(where: { $0.id == selectedWorkChoiceId }) else { return }
        store.linkWork(source, projectId: projectId)
        loadProjectWork()
    }

    func unlinkWork(_ source: WorkSource) {
        guard let projectId = selectedUserProjectId else { return }
        store.unlinkWork(source, projectId: projectId)
        loadProjectWork()
    }

    private func loadProjectSlackChannels() {
        guard let projectId = selectedUserProjectId else {
            projectSlackChannels = []
            return
        }
        projectSlackChannels = store.slackChannels(for: projectId)
    }

    private func probeSSH(hosts: [SSHHost]) async {
        let githubHosts = Array(hosts.filter(\.looksLikeGitHub).prefix(8))
        let probes = await ProcessRunner.offMain {
            githubHosts.map { GitHubProbe.probe(alias: $0.primaryAlias, hostname: $0.hostName ?? "github.com") }
        }
        self.probes = probes
        if let username = probes.first(where: { $0.reachable })?.username {
            for index in projects.indices where projects[index].account == nil {
                projects[index].account = username
            }
        }
    }

    private func refreshRepos(_ repos: [TrackedProject]) async {
        for snapshot in repos {
            let project = projects.first { $0.id == snapshot.id } ?? snapshot
            let updated = await ProcessRunner.offMain { GitStateService.refresh(project) }
            applyGitState(updated)
        }
    }

    private func refreshRemaining(_ built: [TrackedProject]) async {
        let selectedId = selectedProjectId
        await refreshRepos(built.filter { $0.id != selectedId })
    }

    /// Copies only what git and gh report. The project may have changed on the
    /// main actor while the commands were running.
    private func applyGitState(_ updated: TrackedProject) {
        guard let index = projects.firstIndex(where: { $0.id == updated.id }) else { return }
        var project = projects[index]
        project.worktrees = updated.worktrees
        project.localBranches = updated.localBranches
        project.originBranches = updated.originBranches
        project.defaultBranch = updated.defaultBranch
        // A failed load carries the list it started with, which may be older than this one.
        if !updated.stale {
            project.pullRequests = updated.pullRequests
            project.lastRefresh = updated.lastRefresh
        }
        project.statusNote = updated.statusNote
        project.stale = updated.stale
        for position in project.checkouts.indices {
            guard let fresh = updated.checkouts.first(where: { $0.path == project.checkouts[position].path }) else { continue }
            project.checkouts[position] = fresh
        }
        projects[index] = project
    }

    /// A rescan only reads the checkout folders. Keep the last git and gh
    /// results on screen until the next refresh replaces them.
    private func keepingGitState(_ scanned: TrackedProject) -> TrackedProject {
        guard let previous = projects.first(where: { $0.id == scanned.id }) else { return scanned }
        var project = scanned
        project.worktrees = previous.worktrees
        project.localBranches = previous.localBranches
        project.originBranches = previous.originBranches
        project.defaultBranch = previous.defaultBranch ?? scanned.defaultBranch
        project.pullRequests = previous.pullRequests
        project.statusNote = previous.statusNote
        project.lastRefresh = previous.lastRefresh
        project.account = previous.account ?? scanned.account
        for position in project.checkouts.indices {
            guard let old = previous.checkouts.first(where: { $0.path == project.checkouts[position].path }) else { continue }
            project.checkouts[position].dirty = old.dirty
        }
        return project
    }

    private func trackedProject(from checkout: DiscoveredCheckout, hosts: [SSHHost], accounts: [GitHubAccount]) -> TrackedProject? {
        let path = URL(fileURLWithPath: checkout.path).standardizedFileURL.path
        let origin = checkout.origin
        let hostname: String
        let owner: String
        let repo: String
        let id: String
        if let origin, let originOwner = origin.owner, let originRepo = origin.repo {
            hostname = Self.canonicalHost(origin.host ?? "github.com", hosts: hosts)
            owner = originOwner
            repo = originRepo
            id = "\(hostname)/\(owner)/\(repo)"
        } else {
            hostname = "local"
            owner = "local"
            repo = checkout.name
            id = "local:\(path)"
        }
        return TrackedProject(
            id: id,
            hostname: hostname,
            owner: owner,
            repo: repo,
            originURL: origin?.url ?? "",
            usesSSH: origin?.usesSSH ?? false,
            sshAlias: hosts.first(where: { $0.matches(origin?.host ?? hostname) })?.primaryAlias,
            account: accounts.first?.user,
            defaultBranch: nil,
            checkouts: [CheckoutInfo(path: path, branch: checkout.branch, dirty: false)],
            worktrees: [],
            localBranches: [],
            originBranches: [],
            pullRequests: [],
            lastRefresh: nil,
            stale: false,
            statusNote: nil
        )
    }

    nonisolated private static func canonicalHost(_ host: String, hosts: [SSHHost]) -> String {
        if let match = hosts.first(where: { $0.matches(host) }) {
            return match.hostName ?? host
        }
        if host.contains("github") { return host.contains(".") ? host : "github.com" }
        return host
    }
}
