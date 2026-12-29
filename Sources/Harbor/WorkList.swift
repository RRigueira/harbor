import AppKit
import SwiftUI

/// A project's Jira tickets and Trello cards. Read-only; a row opens in the browser.
struct WorkList: View {
    @Bindable var session: HarborSession
    @State private var onlyMine = false
    @State private var search = ""

    private var items: [WorkItem] {
        session.workItems.filter { item in
            (!onlyMine || item.isMine)
                && (search.isEmpty || "\(item.key) \(item.title) \(item.status) \(item.assignee)".localizedCaseInsensitiveContains(search))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("Jira and Trello")
                    .font(.relayDisplay(15, weight: .bold))
                    .foregroundStyle(Palette.ink)
                Text(session.isWorkBusy ? "Loading…" : items.isEmpty ? "None" : "\(items.count)")
                    .font(.relayUI(12))
                    .foregroundStyle(Palette.mute)
                Spacer()
                if !session.workSources.isEmpty {
                    Toggle("Only mine", isOn: $onlyMine)
                        .toggleStyle(.checkbox)
                        .font(.relayUI(12))
                }
            }
            ForEach(session.workSources) { source in
                HStack {
                    Text(source.label)
                        .font(.relayUI(12, weight: .medium))
                        .foregroundStyle(Palette.mute)
                        .lineLimit(1)
                    Spacer()
                    Button("Unlink") { session.unlinkWork(source) }
                        .buttonStyle(ListAction())
                        .accessibilityLabel("Unlink \(source.name)")
                }
            }
            linkControls
            if !session.workNote.isEmpty {
                note(session.workNote)
            }
            if session.workSources.isEmpty {
                note("Link a Jira project or Trello board to see its open work here.")
            } else {
                if session.workItems.count > 10 {
                    TextField("Filter by text, status or person", text: $search)
                        .textFieldStyle(.roundedBorder)
                        .font(.relayUI(12))
                }
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(items) { row($0) }
                }
            }
        }
        .sectionCard()
    }

    private var linkControls: some View {
        HStack(spacing: 8) {
            if session.workChoices.isEmpty {
                Button("Add project or board") { session.loadWorkChoices() }
                    .buttonStyle(ListAction())
            } else {
                Picker("Project or board", selection: $session.selectedWorkChoiceId) {
                    ForEach(session.workChoices) { Text($0.label).tag($0.id) }
                }
                .labelsHidden()
                .frame(maxWidth: 260)
                Button("Link") { session.linkSelectedWork() }
                    .buttonStyle(ListAction(accent: true))
                    .fixedSize()
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.relayUI(12))
            .foregroundStyle(Palette.mute)
    }

    private func row(_ item: WorkItem) -> some View {
        Button {
            if let url = URL(string: item.url) { NSWorkspace.shared.open(url) }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.relayUI(13))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(2)
                Text([item.key, item.status, item.assignee].filter { !$0.isEmpty }.joined(separator: "  ·  "))
                    .font(.relayUI(11))
                    .foregroundStyle(Palette.mute)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
