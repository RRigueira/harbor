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
                mainBody
            }
        }
        .background(Palette.desk)
        .environment(\.projectTint, session.openTint)
        .disabled(session.storeUnavailable)
        .overlay {
            if session.storeUnavailable {
                StoreUnavailableView(session: session)
            }
        }
        .tint(Palette.ink)
        .preferredColorScheme(appearance.colorScheme)
        .sheet(isPresented: $session.shell.showConnections) {
            ChannelBridge.connectionsSheet()
        }
        .sheet(isPresented: $session.shell.showServiceOnboarding) {
            ServiceOnboardingSheet()
        }
        .sheet(isPresented: $session.showNewProject) {
            NewProjectSheet(session: session)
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
        // The autosave waits for a pause in typing; do not lose what came after it.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            session.saveSelectedNote()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willResignActiveNotification)) { _ in
            session.saveSelectedNote()
        }
        .confirmationDialog(
            session.pendingDelete?.title ?? "",
            isPresented: Binding(get: { session.pendingDelete != nil }, set: { if !$0 { session.pendingDelete = nil } }),
            presenting: session.pendingDelete
        ) { pending in
            Button(pending.button, role: .destructive) { pending.action() }
            Button("Cancel", role: .cancel) {}
        } message: { pending in
            Text(pending.message)
        }
    }

    @ViewBuilder
    private var mainBody: some View {
        HStack(spacing: 0) {
            if session.showingUnmatched {
                UnmatchedView(session: session)
            } else {
                ProjectCanvas(session: session)
            }
            if session.detailSelection != nil {
                Rectangle().fill(Palette.line).frame(width: 1)
                DetailsPane(session: session)
                    .frame(width: Palette.railWidth)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Palette.desk)
    }
}

/// Covers the window, so nothing can be typed that would not be saved.
struct StoreUnavailableView: View {
    let session: HarborSession

    var body: some View {
        VStack(spacing: 12) {
            Text("Harbor can’t open its store")
                .font(.relayDisplay(22, weight: .medium))
            Text("Nothing was found at \(HarborStoreLocation.displayPath()). If it is on an external drive, connect it and try again.")
                .font(.relayUI(13))
                .foregroundStyle(Palette.mute)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            HStack {
                Button("Quit") { NSApplication.shared.terminate(nil) }
                    .buttonStyle(StampButton(kind: .ghost))
                if !HarborStoreLocation.isDefault {
                    Button("Use default folder") { session.useDefaultStore() }
                        .buttonStyle(StampButton(kind: .ghost))
                }
                Button("Try again") { session.retryStore() }
                    .buttonStyle(StampButton(kind: .accent))
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.desk)
    }
}

extension HarborSession {
    /// The project that is open, or that holds the open repo.
    var openProject: UserProject? {
        guard !showingUnmatched else { return nil }
        if let repo = selectedProjectId {
            return userProjects.first { $0.repoIds.contains(repo) }
        }
        return selectedUserProject
    }

    func tint(for project: UserProject?) -> ProjectTint {
        ProjectTint.at(userProjects.firstIndex { $0.id == project?.id })
    }

    var openTint: ProjectTint { tint(for: openProject) }
}

struct SidebarView: View {
    @Bindable var session: HarborSession

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Harbor")
                    .font(.relayDisplay(18, weight: .bold))
                    .foregroundStyle(.white)
                Spacer()
                Button {
                    session.beginNewProject()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.8))
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .help("New project")
                .accessibilityLabel("New project")
            }
            .padding(.horizontal, 14)
            .padding(.top, 16)
            .padding(.bottom, 10)

            sidebarRow(
                tint: ProjectTint(color: Palette.badge, on: .white),
                title: "Unmatched",
                count: session.unmatchedItems.count,
                selected: session.showingUnmatched,
                indent: false
            ) { session.selectUnmatched() }
            .accessibilityLabel("Unmatched, \(session.unmatchedItems.count)")
            .padding(.horizontal, 8)

            HStack {
                Text("Projects")
                    .font(.relayUI(11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.38))
                    .textCase(.uppercase)
                Spacer()
                Text("\(session.userProjects.count)")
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
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .padding(.horizontal, 10)
                .padding(.bottom, 6)

            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if session.filteredUserProjects.isEmpty {
                        Text("No projects yet.")
                            .font(.relayUI(12))
                            .foregroundStyle(.white.opacity(0.4))
                            .padding(.horizontal, 10)
                            .padding(.top, 6)
                    }
                    ForEach(session.filteredUserProjects) { group in
                        let tint = session.tint(for: group)
                        VStack(alignment: .leading, spacing: 2) {
                            sidebarRow(
                                tint: tint,
                                title: group.name,
                                count: group.repoIds.count,
                                selected: session.selectedUserProjectId == group.id && session.selectedProjectId == nil,
                                indent: false,
                                emphasized: true
                            ) { session.selectUserProject(id: group.id) }
                            .contextMenu {
                                Button("Add repo") { session.beginAddRepo(projectId: group.id) }
                                Button("Remove project", role: .destructive) { session.confirmRemoveProject(id: group.id, name: group.name) }
                            }
                            .accessibilityLabel(group.name)

                            ForEach(group.repoIds, id: \.self) { repoId in
                                if let repo = session.repo(for: repoId) {
                                    sidebarRow(
                                        tint: tint,
                                        title: repo.repo,
                                        count: session.openTaskCount(for: repo.id),
                                        selected: session.selectedProjectId == repo.id,
                                        indent: true,
                                        live: !repo.stale && repo.lastRefresh != nil
                                    ) { session.select(projectId: repo.id) }
                                    .contextMenu {
                                        Button("Remove repo", role: .destructive) {
                                            session.removeRepo(projectId: group.id, repoId: repo.id)
                                        }
                                    }
                                    .accessibilityLabel("\(repo.repo), \(repo.title), \(session.openTaskCount(for: repo.id))")
                                }
                            }
                        }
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

    private func sidebarRow(
        tint: ProjectTint,
        title: String,
        count: Int,
        selected: Bool,
        indent: Bool,
        emphasized: Bool = false,
        live: Bool? = nil,
        action: @escaping () -> Void
    ) -> some View {
        let filled = selected && !indent
        let badge = !emphasized && !indent && count > 0
        return HStack(spacing: 8) {
            if emphasized {
                ProjectSquare(
                    name: title,
                    tint: filled ? ProjectTint(color: tint.on, on: tint.color) : tint,
                    size: 20
                )
            } else if !indent {
                Image(systemName: "tray.fill")
                    .font(.system(size: 12))
                    .frame(width: 20)
            } else if let live {
                StatusBead(live: live)
            }
            Text(indent ? "# \(title)" : title)
                .font(.relayUI(13, weight: selected || emphasized ? .semibold : .regular))
                .lineLimit(1)
            Spacer(minLength: 4)
            if badge {
                Text("\(count)")
                    .font(.relayUI(11, weight: .bold))
                    .foregroundStyle(filled ? tint.color : tint.on)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(filled ? tint.on : tint.color, in: Capsule())
            } else {
                Text("\(count)")
                    .font(.relayUI(11))
                    .opacity(0.55)
            }
        }
        .foregroundStyle(filled ? tint.on : .white.opacity(selected ? 1 : 0.82))
        .padding(.horizontal, 8)
        .padding(.leading, indent ? 14 : 0)
        .padding(.vertical, 5)
        .background(
            filled ? tint.color : (selected ? tint.color.opacity(0.3) : .clear),
            in: RoundedRectangle(cornerRadius: Palette.rowRadius, style: .continuous)
        )
        .contentShape(Rectangle())
        .onTapGesture(perform: action)
        .accessibilityAddTraits(.isButton)
    }
}

struct MainHeader: View {
    @Bindable var session: HarborSession
    @Binding var appearance: AppearanceChoice
    @Environment(\.projectTint) private var tint

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                if let project = session.openProject {
                    ProjectSquare(name: project.name, tint: tint, size: 48)
                        .padding(.trailing, 4)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(headerTitle)
                        .font(.relayDisplay(28, weight: .bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .foregroundStyle(Palette.ink)
                    Text(headerSubtitle)
                        .font(.relayUI(12))
                        .foregroundStyle(Palette.mute)
                        .lineLimit(1)
                }
                Spacer()
                AppearanceMenu(appearance: $appearance)
                HeaderAction(title: "Connections") { session.shell.showConnections = true }
                HeaderAction(title: "Refresh") { session.refresh() }
                if session.showingProjectOverview, let projectId = session.selectedUserProjectId {
                    HeaderAction(title: "Add repo") { session.beginAddRepo(projectId: projectId) }
                }
                if session.selectedProject != nil || session.showingProjectOverview {
                    if session.workspaceTab == .notes {
                        HeaderAction(title: "New note", accent: true) { session.beginNewNote() }
                    } else if session.workspaceTab == .secrets {
                        HeaderAction(title: "Add secret", accent: true) { session.beginAddSecret() }
                    } else {
                        HeaderAction(title: "New task", accent: true) { session.beginNewTask() }
                    }
                } else {
                    HeaderAction(title: "New project", accent: true) { session.beginNewProject() }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, 12)

            if showsTabs {
                HStack(spacing: 6) {
                    ForEach(WorkspaceTab.allCases) { tab in
                        ChannelTab(title: tab.label, selected: session.workspaceTab == tab) {
                            session.selectTab(tab)
                        }
                    }
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
            }
        }
        .background {
            LinearGradient(
                colors: [headerTint.color.opacity(0.34), headerTint.color.opacity(0.08)],
                startPoint: .top,
                endPoint: .bottom
            )
            .background(Palette.desk)
        }
        .overlay(alignment: .bottom) {
            headerTint.color.frame(height: 3)
        }
    }

    private var headerTint: ProjectTint {
        session.showingUnmatched ? ProjectTint(color: Palette.badge, on: .white) : tint
    }

    private var showsTabs: Bool {
        !session.showingUnmatched && (session.selectedProject != nil || session.showingProjectOverview)
    }

    private var headerTitle: String {
        if session.showingUnmatched { return "Unmatched" }
        if let project = session.selectedProject { return project.title }
        return session.selectedUserProject?.name ?? "Projects"
    }

    private var headerSubtitle: String {
        if session.showingUnmatched { return "Items with no project yet" }
        if let project = session.selectedProject { return project.primaryPath ?? session.scanNote }
        if let userProject = session.selectedUserProject {
            let count = userProject.repoIds.count
            return count == 1 ? "1 repo" : "\(count) repos"
        }
        return session.scanNote
    }
}

struct ProjectCanvas: View {
    @Bindable var session: HarborSession
    @FocusState private var taskFieldFocused: Bool
    @FocusState private var noteTitleFocused: Bool
    @State private var noteEditorController = NoteEditorController()
    @State private var showsAssetForm = false

    var body: some View {
        Group {
            if session.workspaceTab == .notes, session.selectedProject != nil || session.showingProjectOverview {
                notesTab
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if session.selectedProject != nil || session.showingProjectOverview {
                            tabBody
                        } else {
                            emptyState
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .onChange(of: session.noteTitleFocus) { _, _ in
            noteTitleFocused = true
        }
    }

    @ViewBuilder
    private var tabBody: some View {
        switch session.workspaceTab {
        case .overview:
            overviewTab
        case .tasks:
            tasksTab
        case .notes:
            notesTab
        case .secrets:
            secretsTab
        case .files:
            filesTab
        case .git:
            gitTab
        case .ai:
            aiTab
        }
    }

    @ViewBuilder
    private var overviewTab: some View {
        if let project = session.selectedProject {
            repoOverview(project)
        } else if let userProject = session.selectedUserProject {
            projectOverview(userProject)
        }
    }

    @ViewBuilder
    private var filesTab: some View {
        slackChannelsList.sectionCard()
        assetsList.sectionCard()
    }

    @ViewBuilder
    private var gitTab: some View {
        if let project = session.selectedProject {
            pullsList(project).sectionCard()
            worktreesList(project).sectionCard()
            branchesList(project).sectionCard()
        } else if let userProject = session.selectedUserProject {
            projectGitTab(userProject)
        }
    }

    @ViewBuilder
    private var aiTab: some View {
        if session.selectedProject != nil {
            sessionsList.sectionCard()
            skillsList.sectionCard()
        } else {
            projectSessionsList.sectionCard()
            projectSkillsList.sectionCard()
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Select a project")
                .font(.relayDisplay(22, weight: .medium))
                .foregroundStyle(Palette.ink)
            Text("Projects stay in the sidebar. Open one to land on Overview.")
                .font(.relayUI(13))
                .foregroundStyle(Palette.mute)
        }
        .padding(.top, 12)
    }

    private var tasksTab: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader("Tasks", note: session.tasks.isEmpty ? "None" : "\(session.tasks.count)")
            HStack(spacing: 8) {
                composerField("New task", text: $session.newTaskTitle)
                    .focused($taskFieldFocused)
                    .onSubmit { session.addTask() }
                Button("Add") { session.addTask() }
                    .buttonStyle(ListAction())
            }
            .onChange(of: session.taskComposerFocus) { _, _ in
                taskFieldFocused = true
            }
            .padding(.horizontal, 8)
            if session.tasks.isEmpty {
                emptyNote("No tasks yet.")
            }
            ForEach(session.tasks) { task in
                HStack(spacing: 10) {
                    Button {
                        session.toggle(task)
                    } label: {
                        Image(systemName: task.status == .done ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(task.status == .done ? Palette.okInk : Palette.mute)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(task.status == .done ? "Mark \(task.title) open" : "Mark \(task.title) done")
                    Button {
                        session.detailSelection = .task(task.id)
                    } label: {
                        Text(task.title)
                            .font(.relayUI(13))
                            .foregroundStyle(Palette.ink)
                            .strikethrough(task.status == .done)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(rowFill(session.detailSelection == .task(task.id)))
                .contextMenu {
                    Button("Details") { session.detailSelection = .task(task.id) }
                    Button(task.status == .done ? "Mark open" : "Mark done") { session.toggle(task) }
                    Button("Delete", role: .destructive) { session.removeTask(task) }
                }
            }
        }
        .sectionCard()
    }

    private var notesTab: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Notes")
                        .font(.relayDisplay(15, weight: .bold))
                        .foregroundStyle(Palette.ink)
                    Text(session.projectNotes.isEmpty ? "None" : "\(session.projectNotes.count)")
                        .font(.relayUI(12))
                        .foregroundStyle(Palette.mute)
                    Spacer()
                    Button("New note") { session.createNote() }
                        .buttonStyle(ListAction(accent: true))
                }
                .padding(.horizontal, 8)
                if session.projectNotes.isEmpty {
                    emptyNote("No notes yet.")
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(session.projectNotes) { note in
                            Button {
                                session.selectNote(note.id)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(note.displayTitle)
                                        .font(.relayUI(13, weight: .medium))
                                        .foregroundStyle(Palette.ink)
                                        .lineLimit(1)
                                    Text(note.preview)
                                        .font(.relayUI(11))
                                        .foregroundStyle(Palette.mute)
                                        .lineLimit(1)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                                .background(rowFill(session.selectedNoteId == note.id))
                                // An unselected row has no fill, so clicks in its gaps would miss.
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button("Delete", role: .destructive) {
                                    session.selectNote(note.id)
                                    session.confirmDeleteSelectedNote()
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 12)
            .frame(width: 240)
            .frame(maxHeight: .infinity, alignment: .top)
            .background(Palette.slip, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            noteEditor
                .background(Palette.slip, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Palette.desk)
    }

    @ViewBuilder
    private var noteEditor: some View {
        if session.selectedNoteId != nil {
            VStack(alignment: .leading, spacing: 10) {
                TextField("Title", text: $session.noteTitleDraft)
                    .textFieldStyle(.plain)
                    .font(.relayUI(22, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                    .focused($noteTitleFocused)
                    .onChange(of: session.noteTitleDraft) { _, _ in
                        session.scheduleNoteSave()
                    }
                noteFormatBar
                NoteRichTextEditor(
                    noteId: session.selectedNoteId,
                    projectId: session.selectedUserProjectId,
                    epoch: session.noteEditorEpoch,
                    controller: noteEditorController,
                    rtf: $session.noteBodyRTF,
                    plain: $session.noteBodyDraft,
                    onChange: { session.scheduleNoteSave() },
                    attachFlush: { session.flushNoteEditor = $0 },
                    onClose: { session.saveSelectedNote() }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                HStack {
                    Spacer()
                    Button("Delete") { session.confirmDeleteSelectedNote() }
                        .buttonStyle(ListAction())
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text("Select a note")
                    .font(.relayUI(15, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                Text("Create a note to start writing.")
                    .font(.relayUI(13))
                    .foregroundStyle(Palette.mute)
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private var noteFormatBar: some View {
        HStack(spacing: 6) {
            formatButton("Bold", command: .bold)
            formatButton("Italic", command: .italic)
            formatButton("Underline", command: .underline)
            formatButton("Title", command: .title)
            formatButton("Heading", command: .heading)
            formatButton("Body", command: .body)
            formatButton("List", command: .bullet)
            formatButton("Numbers", command: .numbered)
            formatButton("Check", command: .checklist)
            formatButton("Link", command: .link)
            Spacer()
        }
    }

    private func formatButton(_ title: String, command: NoteFormatCommand) -> some View {
        Button(title) { noteEditorController.apply(command) }
            .buttonStyle(ListAction())
    }

    private var secretsTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
            sectionHeader("New secret", note: "")
            VStack(alignment: .leading, spacing: 8) {
            composerField("Name", text: $session.newSecretName)
            HStack(spacing: 8) {
                Button("String") { session.newSecretKind = .string }
                    .buttonStyle(ListAction(accent: session.newSecretKind == .string))
                Button("File") { session.newSecretKind = .file }
                    .buttonStyle(ListAction(accent: session.newSecretKind == .file))
                Spacer()
            }
            if session.newSecretKind == .string {
                SecureField("Value", text: $session.newSecretValue)
                    .textFieldStyle(.plain)
                    .font(.relayUI(13))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Palette.panel, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(Palette.line, lineWidth: 1)
                    )
            } else {
                HStack(spacing: 8) {
                    Text(session.newSecretFileURL?.lastPathComponent ?? "No file chosen")
                        .font(.relayUI(12))
                        .foregroundStyle(Palette.mute)
                        .lineLimit(1)
                    Spacer()
                    Button("Choose file") { session.chooseSecretFile() }
                        .buttonStyle(ListAction())
                }
            }
            HStack {
                Button("Add") { session.addProjectSecret() }
                    .buttonStyle(ListAction(accent: true))
                Spacer()
            }
            }
            .padding(.horizontal, 8)
            if !session.secretNote.isEmpty {
                emptyNote(session.secretNote)
            }
            }
            .sectionCard()
            VStack(alignment: .leading, spacing: 8) {
            sectionHeader("Secrets", note: session.projectSecrets.isEmpty ? "None" : "\(session.projectSecrets.count)")
            if session.projectSecrets.isEmpty {
                emptyNote("No secrets yet.")
            }
            ForEach(session.projectSecrets) { secret in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 10) {
                        Image(systemName: secret.kind == .file ? "doc" : "key")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Palette.mute)
                            .frame(width: 16)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(secret.name)
                                .font(.relayUI(13, weight: .medium))
                                .foregroundStyle(Palette.ink)
                            Text(secret.kind == .file ? (secret.fileName ?? "File") : "String")
                                .font(.relayUI(11))
                                .foregroundStyle(Palette.mute)
                        }
                        Spacer()
                        if secret.kind == .string {
                            Button(session.revealedSecretId == secret.id ? "Hide" : "Reveal") {
                                session.toggleReveal(secret)
                            }
                            .buttonStyle(ListAction())
                        }
                        Button("Copy") { session.copySecret(secret) }
                            .buttonStyle(ListAction())
                        Button("Delete") { session.confirmRemoveSecret(secret) }
                            .buttonStyle(ListAction())
                    }
                    if let value = session.revealedValue(for: secret) {
                        Text(value)
                            .font(.relayMono(12))
                            .foregroundStyle(Palette.ink)
                            .textSelection(.enabled)
                            .padding(.leading, 26)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
            }
        }
            .sectionCard()
        }
    }

    private var slackChannelsList: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader("Slack channels", note: session.projectSlackChannels.isEmpty ? "None" : "\(session.projectSlackChannels.count)")
            if session.projectSlackChannels.isEmpty {
                emptyNote("No Slack channels linked yet.")
            }
            ForEach(session.projectSlackChannels) { channel in
                HStack(spacing: 10) {
                    Text("#\(channel.channelName.trimmingCharacters(in: CharacterSet(charactersIn: "#")))")
                        .font(.relayUI(13, weight: .medium))
                        .foregroundStyle(Palette.ink)
                    Text(channel.workspaceName)
                        .font(.relayUI(12))
                        .foregroundStyle(Palette.mute)
                    Spacer()
                    Button("Unlink") { session.unlinkSlackChannel(channel) }
                        .buttonStyle(ListAction())
                        .accessibilityLabel("Unlink \(channel.channelName)")
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
            }
            HStack {
                Button("Load channels") { session.loadSlackChannelsForLinking() }
                    .buttonStyle(ListAction())
                    .disabled(session.isSlackBusy)
                if !session.availableSlackChannels.isEmpty {
                    Picker("Channel", selection: $session.selectedSlackChannelId) {
                        ForEach(session.availableSlackChannels) { channel in
                            Text("\(channel.workspaceName) \(channel.channelName)").tag(channel.id)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 280)
                    Button("Link channel") { session.linkSelectedSlackChannel() }
                        .buttonStyle(ListAction())
                        .disabled(session.isSlackBusy)
                }
                Button("Import files and links") { session.importLinkedSlackAssets() }
                    .buttonStyle(ListAction(accent: true))
                    .disabled(session.isSlackBusy || session.projectSlackChannels.isEmpty)
            }
            .padding(.horizontal, 8)
            if !session.slackLinkNote.isEmpty {
                emptyNote(session.slackLinkNote)
            }
        }
    }

    private var assetsList: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader("Files and links", note: session.projectAssets.isEmpty ? "None" : "\(session.projectAssets.count)")
            Button(showsAssetForm ? "Cancel" : "Add link or file") { showsAssetForm.toggle() }
                .buttonStyle(ListAction())
                .padding(.horizontal, 8)
            if showsAssetForm {
                VStack(alignment: .leading, spacing: 8) {
                    composerField("Title", text: $session.newAssetTitle)
                    HStack(spacing: 8) {
                        composerField("URL or file path", text: $session.newAssetTarget, mono: true)
                        Button("Add") { session.addProjectAsset() }
                            .buttonStyle(ListAction(accent: true))
                    }
                }
                .padding(.horizontal, 8)
            }
            if session.projectAssets.isEmpty {
                emptyNote("No related assets or links yet.")
            }
            ForEach(session.projectAssets) { asset in
                Button {
                    session.detailSelection = .asset(asset.id)
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(systemName: assetKind(asset) == "LINK" ? "link" : "doc")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Palette.mute)
                            .frame(width: 16)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(asset.displayTitle)
                                .font(.relayUI(13, weight: .medium))
                                .foregroundStyle(Palette.ink)
                                .lineLimit(1)
                            Text(asset.sourceLine)
                                .font(.relayUI(11))
                                .foregroundStyle(Palette.mute)
                                .lineLimit(1)
                        }
                        Spacer()
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(rowFill(session.detailSelection == .asset(asset.id)))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func assetKind(_ asset: ProjectAsset) -> String {
        let raw = asset.target.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: raw), let scheme = url.scheme?.lowercased() else { return "FILE" }
        return scheme == "http" || scheme == "https" ? "LINK" : "FILE"
    }

    private var sessionsList: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader("AI sessions", note: session.aiSessions.isEmpty ? "None" : "\(session.aiSessions.count)")
            if session.aiSessions.isEmpty {
                emptyNote("No sessions for this repo.")
            }
            ForEach(session.aiSessions.prefix(12)) { item in
                selectableRow(
                    mark: item.tool.label,
                    title: item.title,
                    note: sessionNote(URL(fileURLWithPath: item.folder).lastPathComponent, item.updatedAt),
                    selected: session.detailSelection == .session(item.id)
                ) {
                    session.detailSelection = .session(item.id)
                }
            }
        }
    }

    private var skillsList: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader("Skills", note: session.aiSkills.isEmpty ? "None" : "\(session.aiSkills.count)")
            if session.aiSkills.isEmpty {
                emptyNote("No skills found.")
            }
            SkillGroupList(entries: session.aiSkills, skill: { $0 }) { skill in
                selectableRow(
                    mark: skill.tool.label,
                    title: skill.name,
                    note: skill.scope == "global" ? "global" : "repo",
                    selected: session.detailSelection == .skill(skill.id)
                ) {
                    session.detailSelection = .skill(skill.id)
                }
            }
        }
    }

    private var projectSessionsList: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader("AI sessions", note: session.projectAISessions.isEmpty ? "None" : "\(session.projectAISessions.count)")
            if session.projectAISessions.isEmpty {
                emptyNote("No sessions for this project.")
            }
            ForEach(session.projectAISessions.prefix(16)) { item in
                selectableRow(
                    mark: item.session.tool.label,
                    title: item.session.title,
                    note: sessionNote(item.repoTitle, item.session.updatedAt),
                    selected: session.detailSelection == .session(item.id)
                ) {
                    session.detailSelection = .session(item.id)
                }
            }
        }
    }

    private var projectSkillsList: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader("Skills", note: session.projectAISkills.isEmpty ? "None" : "\(session.projectAISkills.count)")
            if session.projectAISkills.isEmpty {
                emptyNote("No skills found.")
            }
            SkillGroupList(entries: session.projectAISkills, skill: { $0.skill }) { item in
                selectableRow(
                    mark: item.skill.tool.label,
                    title: item.skill.name,
                    note: item.repoTitle,
                    selected: session.detailSelection == .skill(item.id)
                ) {
                    session.detailSelection = .skill(item.id)
                }
            }
        }
    }

    private func sessionNote(_ place: String, _ date: Date?) -> String {
        guard let date else { return place }
        return "\(place) · \(date.formatted(.relative(presentation: .named)))"
    }

    private func repoFacts(_ project: TrackedProject) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader("Local and origin", note: project.currentBranch ?? "—")
            fact("Checkout", project.primaryPath ?? "—")
            fact("Branch", project.currentBranch ?? "—")
            fact("Default", project.defaultBranch ?? "—")
            fact("Transport", project.usesSSH ? "SSH" : "HTTPS")
            fact("Dirty", project.checkouts.first?.dirty == true ? "Yes" : "No")
        }
    }

    private func worktreesList(_ project: TrackedProject) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader("Worktrees", note: project.worktrees.isEmpty ? "None" : "\(project.worktrees.count)")
            if project.worktrees.isEmpty {
                emptyNote("No worktrees loaded yet.")
            }
            ForEach(project.worktrees.prefix(8)) { tree in
                VStack(alignment: .leading, spacing: 2) {
                    Text(tree.branch ?? tree.head)
                        .font(.relayMono(12))
                        .foregroundStyle(Palette.ink)
                    Text(tree.path)
                        .font(.relayUI(11))
                        .foregroundStyle(Palette.mute)
                        .lineLimit(1)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
            }
        }
    }

    private func pullsList(_ project: TrackedProject) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader("Pull requests", note: project.statusNote ?? (project.pullRequests.isEmpty ? "None" : "\(project.pullRequests.count) open"))
            if project.pullRequests.isEmpty {
                emptyNote(project.statusNote ?? "No open pull requests.")
            }
            ForEach(project.pullRequests.prefix(12)) { pr in
                Button {
                    session.detailSelection = .pull(repoId: project.id, number: pr.number)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("#\(pr.number)  \(pr.title)")
                            .font(.relayUI(13))
                            .foregroundStyle(Palette.ink)
                        Text("\(pr.headRefName) → \(pr.baseRefName)")
                            .font(.relayMono(11))
                            .foregroundStyle(Palette.mute)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(rowFill(session.detailSelection == .pull(repoId: project.id, number: pr.number)))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func branchesList(_ project: TrackedProject) -> some View {
        let local = Set(project.localBranches.map(\.name))
        let remoteOnly = project.originBranches.filter { !local.contains($0.name) }
        return VStack(alignment: .leading, spacing: 4) {
            sectionHeader("Recent branches", note: "\(project.localBranches.count + remoteOnly.count)")
            emptyNote("Local")
            ForEach(project.localBranches.prefix(8)) { branchRow($0, in: project) }
            if !remoteOnly.isEmpty {
                emptyNote("Only on origin")
                ForEach(remoteOnly.prefix(8)) { branchRow($0, in: project) }
            }
        }
    }

    private func branchRow(_ branch: BranchInfo, in project: TrackedProject) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(branch.name)
                .font(.relayMono(12))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
            if let pr = project.pullRequests.first(where: { $0.headRefName == branch.name }) {
                Text("PR #\(pr.number)")
                    .font(.relayUI(11, weight: .medium))
                    .foregroundStyle(Palette.ink)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(session.openTint.color.opacity(0.3), in: Capsule())
            }
            Spacer(minLength: 8)
            if let date = branch.date {
                Text(date.formatted(.relative(presentation: .named)))
                    .font(.relayUI(11))
                    .foregroundStyle(Palette.mute)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 2)
    }

    private var messagesList: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader("Messages", note: session.matchedItems.isEmpty ? "None" : "\(session.matchedItems.count)")
            if session.matchedItems.isEmpty {
                emptyNote(ChannelHook.emptyState)
            }
            ForEach(session.matchedItems.prefix(20)) { item in
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(item.source.rawValue.capitalized)  ·  \(item.displayAuthor)")
                        .font(.relayUI(11))
                        .foregroundStyle(Palette.mute)
                    Text(item.displayTitle)
                        .font(.relayUI(13))
                        .foregroundStyle(Palette.ink)
                    Button("Make task") { session.makeTask(from: item) }
                        .buttonStyle(ListAction())
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
            }
        }
    }

    @ViewBuilder
    private func projectOverview(_ userProject: UserProject) -> some View {
        let repos = session.repos(in: userProject)
        let openTasks = session.tasks.filter { $0.status == .open }
        VStack(alignment: .leading, spacing: 14) {
            if repos.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    overviewHeader("Repos", note: "No repos yet.", tab: nil)
                    emptyNote("Add a local checkout to see pull requests, branches, and worktrees.")
                }
                .sectionCard()
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 10)], spacing: 10) {
                    ForEach(repos) { repo in
                        repoCard(repo)
                    }
                }
            }
            overviewTasks(openTasks).sectionCard()
            overviewFiles.sectionCard()
            overviewPulls(repos).sectionCard()
            overviewNotes.sectionCard()
            overviewSecrets.sectionCard()
        }
    }

    @ViewBuilder
    private func repoOverview(_ project: TrackedProject) -> some View {
        let openTasks = session.tasks.filter { $0.status == .open }
        VStack(alignment: .leading, spacing: 14) {
            repoFacts(project).sectionCard()
            overviewTasks(openTasks).sectionCard()
            overviewFiles.sectionCard()
            overviewNotes.sectionCard()
            overviewSecrets.sectionCard()
            messagesList
        }
    }

    private func repoCard(_ repo: TrackedProject) -> some View {
        Button {
            session.select(projectId: repo.id)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    StatusBead(live: !repo.stale && repo.lastRefresh != nil)
                    Text(repo.repo)
                        .font(.relayUI(14, weight: .semibold))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                }
                Text(repo.primaryPath ?? repo.originURL)
                    .font(.relayUI(11))
                    .foregroundStyle(Palette.mute)
                    .lineLimit(1)
                    .truncationMode(.middle)
                HStack(spacing: 6) {
                    Text(repo.currentBranch ?? "—")
                        .font(.relayMono(11))
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    Text(repo.statusNote ?? "\(repo.pullRequests.count) PRs")
                        .font(.relayUI(11, weight: .medium))
                        .lineLimit(1)
                }
                .foregroundStyle(Palette.ink.opacity(0.8))
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.inset, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(alignment: .top) {
                session.openTint.color.frame(height: 3)
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Open repo") { session.select(projectId: repo.id) }
            Button("Details") { session.detailSelection = .repo(repo.id) }
        }
    }

    private func overviewTasks(_ openTasks: [ProjectTask]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            overviewHeader("Open tasks", note: openTasks.isEmpty ? "None" : "\(openTasks.count)", tab: .tasks)
            ForEach(openTasks.prefix(6)) { task in
                Button {
                    session.detailSelection = .task(task.id)
                } label: {
                    Text(task.title)
                        .font(.relayUI(13))
                        .foregroundStyle(Palette.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(rowFill(session.detailSelection == .task(task.id)))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var overviewFiles: some View {
        VStack(alignment: .leading, spacing: 6) {
            overviewHeader("Recent files", note: session.projectAssets.isEmpty ? "None" : "\(session.projectAssets.count)", tab: .files)
            ForEach(session.projectAssets.prefix(8)) { asset in
                Button {
                    session.detailSelection = .asset(asset.id)
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(systemName: assetKind(asset) == "LINK" ? "link" : "doc")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Palette.mute)
                            .frame(width: 16)
                        Text(asset.displayTitle)
                            .font(.relayUI(13))
                            .foregroundStyle(Palette.ink)
                            .lineLimit(1)
                        Spacer()
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(rowFill(session.detailSelection == .asset(asset.id)))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var overviewNotes: some View {
        VStack(alignment: .leading, spacing: 6) {
            overviewHeader("Notes", note: session.projectNotes.isEmpty ? "None" : "\(session.projectNotes.count)", tab: .notes)
            if session.projectNotes.isEmpty {
                emptyNote("No notes yet.")
            }
            ForEach(session.projectNotes.prefix(6)) { note in
                Button {
                    session.openNote(note)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(note.displayTitle)
                            .font(.relayUI(13))
                            .foregroundStyle(Palette.ink)
                            .lineLimit(1)
                        Text(note.preview)
                            .font(.relayUI(11))
                            .foregroundStyle(Palette.mute)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func overviewPulls(_ repos: [TrackedProject]) -> some View {
        // Two repos can each have a pull request with the same number.
        let pulls = repos.flatMap { repo in
            repo.pullRequests.map { (id: "\(repo.id)#\($0.number)", repo: repo, pull: $0) }
        }
        return VStack(alignment: .leading, spacing: 4) {
            overviewHeader("Pull requests", note: pulls.isEmpty ? "None" : "\(pulls.count) open", tab: .git)
            ForEach(pulls.prefix(6), id: \.id) { _, repo, pull in
                Button {
                    session.detailSelection = .pull(repoId: repo.id, number: pull.number)
                } label: {
                    Text("#\(pull.number)  \(pull.title)")
                        .font(.relayUI(13))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(rowFill(session.detailSelection == .pull(repoId: repo.id, number: pull.number)))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var overviewSecrets: some View {
        VStack(alignment: .leading, spacing: 6) {
            overviewHeader("Secrets", note: session.projectSecrets.isEmpty ? "None" : "\(session.projectSecrets.count)", tab: .secrets)
            if session.projectSecrets.isEmpty {
                emptyNote("No secrets yet.")
            }
            ForEach(session.projectSecrets.prefix(6)) { secret in
                Button {
                    session.selectTab(.secrets)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: secret.kind == .file ? "doc" : "key")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Palette.mute)
                            .frame(width: 16)
                        Text(secret.name)
                            .font(.relayUI(13))
                            .foregroundStyle(Palette.ink)
                            .lineLimit(1)
                        Spacer()
                        Text(secret.kind == .file ? "File" : "String")
                            .font(.relayUI(11))
                            .foregroundStyle(Palette.mute)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func overviewHeader(_ title: String, note: String, tab: WorkspaceTab?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(.relayDisplay(15, weight: .bold))
                .foregroundStyle(Palette.ink)
            if !note.isEmpty {
                Text(note)
                    .font(.relayUI(12))
                    .foregroundStyle(Palette.mute)
            }
            Spacer()
            if let tab {
                Button("View all") { session.selectTab(tab) }
                    .buttonStyle(.plain)
                    .font(.relayUI(12, weight: .semibold))
                    .foregroundStyle(Palette.ink.opacity(0.75))
            }
        }
        .padding(.horizontal, 8)
    }

    private func projectGitTab(_ userProject: UserProject) -> some View {
        let repos = session.repos(in: userProject)
        return VStack(alignment: .leading, spacing: 16) {
            if repos.isEmpty {
                sectionHeader("Git", note: "None")
                emptyNote("Add a local checkout to see pull requests, branches, and worktrees.")
            }
            ForEach(repos) { repo in
                VStack(alignment: .leading, spacing: 8) {
                    Button {
                        session.select(projectId: repo.id)
                    } label: {
                        HStack {
                            Text(repo.title)
                                .font(.relayDisplay(18, weight: .bold))
                                .foregroundStyle(Palette.ink)
                            Spacer()
                            Text(repo.statusNote ?? "\(repo.pullRequests.count) open PRs")
                                .font(.relayUI(11))
                                .foregroundStyle(Palette.mute)
                        }
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button("Open repo") { session.select(projectId: repo.id) }
                        Button("Details") { session.detailSelection = .repo(repo.id) }
                    }
                    pullsList(repo).sectionCard()
                    worktreesList(repo).sectionCard()
                    branchesList(repo).sectionCard()
                }
            }
        }
    }

    private func sectionHeader(_ title: String, note: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(.relayDisplay(15, weight: .bold))
                .foregroundStyle(Palette.ink)
            Text(note)
                .font(.relayUI(12))
                .foregroundStyle(Palette.mute)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
    }

    private func emptyNote(_ text: String) -> some View {
        Text(text)
            .font(.relayUI(12))
            .foregroundStyle(Palette.mute)
            .padding(.horizontal, 8)
    }

    private func composerField(_ placeholder: String, text: Binding<String>, mono: Bool = false) -> some View {
        TextField(placeholder, text: text)
            .textFieldStyle(.plain)
            .font(mono ? .relayMono(12) : .relayUI(13))
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Palette.panel, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Palette.line, lineWidth: 1)
            )
    }

    private func selectableRow(mark: String, title: String, note: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(title)
                    .font(.relayUI(13))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text(note)
                    .font(.relayUI(11))
                    .foregroundStyle(Palette.mute)
                    .lineLimit(1)
                Text(mark)
                    .font(.relayUI(11))
                    .foregroundStyle(Palette.mute)
                    .lineLimit(1)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(rowFill(selected))
        }
        .buttonStyle(.plain)
    }

    private func rowFill(_ selected: Bool) -> Color {
        selected ? session.openTint.color.opacity(0.18) : Color.clear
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
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
    }
}

struct DetailsPane: View {
    @Bindable var session: HarborSession

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(detailHeading)
                        .font(.relayUI(13, weight: .semibold))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(2)
                    Spacer()
                    Button("Close") { session.detailSelection = nil }
                        .buttonStyle(.plain)
                        .font(.relayUI(12))
                        .foregroundStyle(Palette.mute)
                }
                detailBody
            }
            .padding(16)
        }
        .background(Palette.panel)
    }

    private var detailHeading: String {
        switch session.detailSelection {
        case .repo(let id):
            session.repo(for: id)?.title ?? "Details"
        case .task(let id):
            session.tasks.first(where: { $0.id == id })?.title ?? "Details"
        case .asset(let id):
            session.projectAssets.first(where: { $0.id == id })?.displayTitle ?? "Details"
        case .pull(let repoId, let number):
            if let pull = session.repo(for: repoId)?.pullRequests.first(where: { $0.number == number }) {
                "#\(pull.number)  \(pull.title)"
            } else {
                "#\(number)"
            }
        case .session(let id):
            session.aiSession(for: id)?.session.title ?? "Details"
        case .skill(let id):
            session.aiSkill(for: id)?.skill.name ?? "Details"
        case .item(let id):
            session.channelItem(for: id)?.title ?? "Details"
        case nil:
            "Details"
        }
    }

    @ViewBuilder
    private var detailBody: some View {
        switch session.detailSelection {
        case .repo(let id):
            if let repo = session.repo(for: id) {
                repoDetail(repo)
            }
        case .task(let id):
            if let task = session.tasks.first(where: { $0.id == id }) {
                taskDetail(task)
            }
        case .asset(let id):
            if let asset = session.projectAssets.first(where: { $0.id == id }) {
                assetDetail(asset)
            }
        case .pull(let repoId, let number):
            if let repo = session.repo(for: repoId), let pull = repo.pullRequests.first(where: { $0.number == number }) {
                pullDetail(pull, repo: repo)
            }
        case .session(let id):
            if let match = session.aiSession(for: id) {
                sessionDetail(match.session, note: match.note)
            }
        case .skill(let id):
            if let match = session.aiSkill(for: id) {
                skillDetail(match.skill, note: match.note)
            }
        case .item(let id):
            if let item = session.channelItem(for: id) {
                itemDetail(item)
            }
        case nil:
            EmptyView()
        }
    }

    private func repoDetail(_ project: TrackedProject) -> some View {
        VStack(alignment: .leading, spacing: 10) {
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
            summary("Default branch", project.defaultBranch ?? "—")
            summary("Open PRs", "\(project.pullRequests.count)")
            summary("Worktrees", "\(project.worktrees.count)")
            Button("Open repo") { session.select(projectId: project.id) }
                .buttonStyle(ListAction(expands: true))
            Button("Open on GitHub") {
                if let url = URL(string: "https://\(project.hostname)/\(project.owner)/\(project.repo)") {
                    NSWorkspace.shared.open(url)
                }
            }
            .buttonStyle(ListAction(expands: true))
        }
    }

    private func taskDetail(_ task: ProjectTask) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(task.status == .done ? "Done" : "Open")
                .font(.relayUI(12))
                .foregroundStyle(Palette.mute)
            if !task.notes.isEmpty {
                Text(task.notes)
                    .font(.relayUI(13))
                    .foregroundStyle(Palette.ink)
            }
            Button(task.status == .done ? "Mark open" : "Mark done") { session.toggle(task) }
                .buttonStyle(ListAction(expands: true))
            Button("Delete") { session.removeTask(task) }
                .buttonStyle(ListAction(expands: true))
        }
    }

    private func assetDetail(_ asset: ProjectAsset) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let channelName = asset.channelName, !channelName.isEmpty {
                Text(channelName)
                    .font(.relayUI(12))
                    .foregroundStyle(Palette.mute)
            }
            Text(asset.target)
                .font(.relayMono(12))
                .foregroundStyle(Palette.ink)
                .textSelection(.enabled)
            Button("Open") { session.openProjectAsset(asset) }
                .buttonStyle(ListAction(accent: true, expands: true))
            Button("Remove") { session.removeProjectAsset(asset) }
                .buttonStyle(ListAction(expands: true))
        }
    }

    private func pullDetail(_ pull: PullRequestInfo, repo: TrackedProject) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(repo.title)
                .font(.relayUI(12))
                .foregroundStyle(Palette.mute)
            Text("\(pull.headRefName) → \(pull.baseRefName)")
                .font(.relayMono(12))
                .foregroundStyle(Palette.ink)
            Text(pull.author)
                .font(.relayUI(12))
                .foregroundStyle(Palette.mute)
            Button("Open on GitHub") {
                if let url = URL(string: pull.url) {
                    NSWorkspace.shared.open(url)
                }
            }
            .buttonStyle(ListAction(expands: true))
        }
    }

    private func sessionDetail(_ item: AISession, note: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(item.tool.label)
                .font(.relayUI(12))
                .foregroundStyle(Palette.mute)
            Text(note)
                .font(.relayUI(12))
                .foregroundStyle(Palette.mute)
            Text(item.folder)
                .font(.relayMono(12))
                .foregroundStyle(Palette.ink)
                .textSelection(.enabled)
            Button("Open folder") {
                NSWorkspace.shared.open(URL(fileURLWithPath: item.folder))
            }
            .buttonStyle(ListAction(expands: true))
        }
    }

    private func skillDetail(_ skill: AISkill, note: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(skill.tool.label)
                .font(.relayUI(12))
                .foregroundStyle(Palette.mute)
            summary("Scope", skill.scope)
            Text(note)
                .font(.relayUI(12))
                .foregroundStyle(Palette.mute)
        }
    }

    private func itemDetail(_ item: ChannelItem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("\(item.source.rawValue.capitalized)  ·  \(item.displayAuthor)")
                .font(.relayUI(12))
                .foregroundStyle(Palette.mute)
            Text(item.displayBody)
                .font(.relayUI(13))
                .foregroundStyle(Palette.ink)
            if let permalink = item.permalink, let url = URL(string: permalink) {
                Button("Open") { NSWorkspace.shared.open(url) }
                    .buttonStyle(ListAction(expands: true))
            }
            ForEach(session.projects) { project in
                Button(project.title) { session.assign(item, to: project.id) }
                    .buttonStyle(ListAction(expands: true))
            }
        }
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
            LazyVStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("Inbox")
                        .font(.relayDisplay(15, weight: .bold))
                        .foregroundStyle(Palette.ink)
                    Text(session.unmatchedItems.isEmpty ? "None" : "\(session.unmatchedItems.count)")
                        .font(.relayUI(12))
                        .foregroundStyle(Palette.mute)
                    Spacer()
                }
                .padding(.horizontal, 8)
                if session.unmatchedItems.isEmpty {
                    Text("Nothing waiting for a project.")
                        .font(.relayUI(12))
                        .foregroundStyle(Palette.mute)
                        .padding(.horizontal, 8)
                        .sectionCard()
                }
                ForEach(session.unmatchedItems) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        Button {
                            session.detailSelection = .item(item.id)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.displayTitle)
                                    .font(.relayUI(13, weight: .medium))
                                    .foregroundStyle(Palette.ink)
                                    .lineLimit(1)
                                Text("\(item.source.rawValue.capitalized)  ·  \(item.displayAuthor)")
                                    .font(.relayUI(11))
                                    .foregroundStyle(Palette.mute)
                                Text(String(item.displayBody.prefix(160)))
                                    .font(.relayUI(12))
                                    .foregroundStyle(Palette.mute)
                                    .lineLimit(2)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                        HStack {
                            ForEach(session.projects.prefix(4)) { project in
                                Button(project.repo) { session.assign(item, to: project.id) }
                                    .buttonStyle(ListAction())
                            }
                            if session.projects.count > 4 {
                                Menu("More") {
                                    ForEach(session.projects.dropFirst(4)) { project in
                                        Button(project.title) { session.assign(item, to: project.id) }
                                    }
                                }
                                .menuStyle(.button)
                                .buttonStyle(ListAction())
                                .fixedSize()
                                .accessibilityLabel("Assign to another repo")
                            }
                            Spacer()
                            Button("Dismiss") { session.dismiss(item) }
                                .buttonStyle(ListAction())
                        }
                    }
                    .padding(14)
                    .background(Palette.slip, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(session.detailSelection == .item(item.id) ? Palette.badge : .clear, lineWidth: 2)
                    )
                }
                if session.dismissedCount > 0 {
                    Button("Restore \(session.dismissedCount) dismissed") { session.restoreDismissed() }
                        .buttonStyle(ListAction())
                        .padding(.horizontal, 8)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Palette.desk)
    }
}

struct NewProjectSheet: View {
    @Bindable var session: HarborSession

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("Project name", text: $session.newProjectName)
                .textFieldStyle(.plain)
                .font(.relayUI(13))
                .padding(8)
                .background(Palette.inset, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            HStack {
                Button("Cancel") { session.showNewProject = false }
                    .buttonStyle(StampButton(kind: .ghost))
                Spacer()
                Button("Create") { session.createProject() }
                    .buttonStyle(StampButton(kind: .accent))
            }
        }
        .padding(20)
        .safeAreaInset(edge: .top, spacing: 0) {
            SheetHeader(title: "New project", subtitle: "Name the project, then add one or more local checkouts.")
        }
        .frame(width: 420)
        .background(Palette.desk)
    }
}

struct AboutSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Tracks GitHub projects locally and on origin, and files matched mail and chat onto each project. Reads, never sends.")
                .font(.relayUI(13))
                .foregroundStyle(Palette.mute)
            HStack {
                Button("Diagnostics") { Diagnostics.openFolder() }
                    .buttonStyle(StampButton(kind: .ghost))
                Button("Coffee") { NSWorkspace.shared.open(HarborLinks.coffee) }
                    .buttonStyle(StampButton(kind: .ghost))
                Spacer()
                Button("Close") { dismiss() }
                    .buttonStyle(StampButton(kind: .accent))
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .safeAreaInset(edge: .top, spacing: 0) {
            SheetHeader(title: "Harbor")
        }
        .frame(width: 420)
        .background(Palette.desk)
    }
}

struct FeedbackSheet: View {
    @Bindable var session: HarborSession

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextEditor(text: $session.shell.feedbackDraft)
                .font(.relayUI(13))
                .scrollContentBackground(.hidden)
                .padding(8)
                .frame(height: 140)
                .background(Palette.inset, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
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
        .padding(20)
        .safeAreaInset(edge: .top, spacing: 0) {
            SheetHeader(title: "Tell Harbor")
        }
        .frame(width: 460)
        .background(Palette.desk)
    }
}
