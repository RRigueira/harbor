import SwiftUI

/// The open page's Slack and Mail messages.
struct MessageFeed: View {
    let session: HarborSession
    @State private var filter = Filter.all
    @State private var expanded: Set<String> = []
    @State private var reading: ChannelItem?
    @State private var copiedId: String?

    private enum Filter: String, CaseIterable {
        case all = "All"
        case slack = "Slack"
        case mail = "Mail"

        func includes(_ source: ChannelSource) -> Bool {
            switch self {
            case .all: true
            case .slack: source == .slack
            case .mail: source == .mail
            }
        }
    }

    var body: some View {
        let messages = session.matchedItems.filter { filter.includes($0.source) }
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("Messages")
                    .font(.relayDisplay(15, weight: .bold))
                    .foregroundStyle(Palette.ink)
                Text(messages.isEmpty ? "None" : "\(messages.count)")
                    .font(.relayUI(12))
                    .foregroundStyle(Palette.mute)
                Spacer()
            }
            HStack(spacing: 6) {
                ForEach(Filter.allCases, id: \.self) { option in
                    Button(option.rawValue) { filter = option }
                        .buttonStyle(ListAction(accent: filter == option))
                }
            }
            if messages.isEmpty {
                Text(emptyText)
                    .font(.relayUI(12))
                    .foregroundStyle(Palette.mute)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(messages) { row($0) }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .sheet(item: $reading) { reader($0) }
    }

    private func reader(_ item: ChannelItem) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(item.displayTitle)
                    .font(.relayDisplay(18, weight: .bold))
                    .foregroundStyle(Palette.ink)
                Text("\(item.displayAuthor)  ·  \(item.receivedAt.formatted(date: .abbreviated, time: .shortened))")
                    .font(.relayUI(12))
                    .foregroundStyle(Palette.mute)
            }
            .textSelection(.enabled)
            ScrollView {
                Text(item.displayBody)
                    .font(.relayUI(13))
                    .foregroundStyle(Palette.ink)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 6) {
                copyButton(item)
                slackButton(item)
                sparkButton(item)
                Spacer()
                Button("Close") { reading = nil }
                    .buttonStyle(ListAction(accent: true))
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 620, height: 520)
        .background(Palette.desk)
    }

    private func copyButton(_ item: ChannelItem) -> some View {
        Button(copiedId == item.id ? "Copied" : "Copy") { copy(item) }
            .buttonStyle(ListAction())
            .fixedSize()
    }

    @ViewBuilder
    private func slackButton(_ item: ChannelItem) -> some View {
        if let link = item.permalink, let url = URL(string: link) {
            Button(item.source == .slack ? "Open in Slack" : "Open in browser") { NSWorkspace.shared.open(url) }
                .buttonStyle(ListAction())
                .fixedSize()
        }
    }

    @ViewBuilder
    private func sparkButton(_ item: ChannelItem) -> some View {
        if item.id.hasPrefix(SparkMail.itemPrefix) {
            Button("Open in Spark") {
                if let url = SparkMail.link(forItem: item.id) { NSWorkspace.shared.open(url) }
            }
            .buttonStyle(ListAction())
            .fixedSize()
        }
    }

    private func copy(_ item: ChannelItem) {
        let date = item.receivedAt.formatted(date: .abbreviated, time: .shortened)
        var lines = ["\(item.displayAuthor), \(date)"]
        if item.source != .slack { lines.append(item.displayTitle) }
        lines += ["", item.displayBody]
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
        copiedId = item.id
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            if copiedId == item.id { copiedId = nil }
        }
    }

    private var emptyText: String {
        if filter == .mail {
            return "No mail here yet. Harbor reads Mail with Full Disk Access, or Gmail once connected."
        }
        if session.selectedProject == nil {
            return "Nothing yet. Link a Slack channel or add a mail rule under Settings to see its messages here."
        }
        return "Nothing matched this repo yet."
    }

    private func row(_ item: ChannelItem) -> some View {
        // A Slack title is its channel; a mail title is the subject.
        let place = item.source == .slack ? item.displayTitle : item.source.rawValue.capitalized
        return VStack(alignment: .leading, spacing: 4) {
            Text("\(place)  ·  \(item.displayAuthor)")
                .font(.relayUI(11, weight: .medium))
                .foregroundStyle(Palette.mute)
                .lineLimit(1)
            Button {
                expanded.formSymmetricDifference([item.id])
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    if item.source != .slack {
                        Text(item.displayTitle)
                            .font(.relayUI(13, weight: .semibold))
                    }
                    Text(item.displayBody)
                        .font(.relayUI(13))
                        .lineLimit(expanded.contains(item.id) ? nil : 4)
                }
                .foregroundStyle(Palette.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            HStack(spacing: 6) {
                Text(item.receivedAt.formatted(.relative(presentation: .named, unitsStyle: .abbreviated)))
                    .font(.relayUI(11))
                    .foregroundStyle(Palette.mute)
                    .lineLimit(1)
                Spacer()
                copyButton(item)
                Button("Open") { reading = item }
                    .buttonStyle(ListAction())
                    .fixedSize()
                slackButton(item)
                sparkButton(item)
                Button("Make task") { session.makeTask(from: item) }
                    .buttonStyle(ListAction())
                    .fixedSize()
            }
        }
        .padding(10)
        .background(Palette.desk, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
