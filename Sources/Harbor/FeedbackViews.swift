import AppKit
import SwiftUI

struct AboutSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Tracks GitHub projects locally and on origin, and files matched mail and chat onto each project. Reads, never sends.")
                .font(.relayUI(13))
                .foregroundStyle(Palette.mute)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Diagnostics folder") { Diagnostics.openFolder() }
                    .buttonStyle(StampButton(kind: .ghost))
                Button("GitHub") { NSWorkspace.shared.open(HarborLinks.repo) }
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
            SheetHeader(title: "Harbor", subtitle: "Version \(Diagnostics.appVersion)")
        }
        .frame(width: 460)
        .background(Palette.desk)
    }
}

struct FeedbackSheet: View {
    @Bindable var session: HarborSession
    @State private var kind: FeedbackKind
    @State private var attachesLog: Bool

    init(session: HarborSession) {
        self.session = session
        let initial = session.shell.feedbackKind ?? .suggestion
        _kind = State(initialValue: initial)
        _attachesLog = State(initialValue: initial == .problem)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 2) {
                ForEach(FeedbackKind.allCases) { choice in
                    Button(choice.rawValue) {
                        kind = choice
                        attachesLog = choice == .problem
                    }
                    .buttonStyle(StampButton(kind: .tiny, selected: kind == choice, expands: true))
                }
            }
            .padding(2)
            .background(Palette.inset, in: Capsule())
            TextEditor(text: $session.shell.feedbackDraft)
                .font(.relayUI(13))
                .scrollContentBackground(.hidden)
                .padding(8)
                .frame(height: 140)
                .background(Palette.inset, in: RoundedRectangle(cornerRadius: Palette.fieldRadius, style: .continuous))
                .overlay(alignment: .topLeading) {
                    if session.shell.feedbackDraft.isEmpty {
                        Text(placeholder)
                            .font(.relayUI(13))
                            .foregroundStyle(Palette.mute)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 8)
                            .allowsHitTesting(false)
                    }
                }
                .accessibilityLabel(placeholder)
            Toggle("Attach the recent log", isOn: $attachesLog)
                .font(.relayUI(12))
            Text(privacyLine)
                .font(.relayUI(11))
                .foregroundStyle(Palette.mute)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Copy report") { copy() }
                    .buttonStyle(StampButton(kind: .ghost))
                Spacer()
                Button("Close") { session.shell.feedbackKind = nil }
                    .buttonStyle(StampButton(kind: .ghost))
                    .keyboardShortcut(.cancelAction)
                Button("Open GitHub issue") {
                    if let url = report.issueURL {
                        NSWorkspace.shared.open(url)
                    }
                }
                .buttonStyle(StampButton(kind: .accent))
            }
        }
        .padding(20)
        .safeAreaInset(edge: .top, spacing: 0) {
            SheetHeader(title: "Tell Harbor")
        }
        .frame(width: 460)
        .background(Palette.desk)
    }

    private var placeholder: String {
        switch kind {
        case .source: "Which source is missing?"
        case .suggestion: "What should Harbor do?"
        case .problem: "What happened, and what did you expect?"
        }
    }

    private var privacyLine: String {
        let log = "The issue is public. Your home folder path is removed from an attached log, but check it for project names before you submit."
        guard !SentryReporting.resolvedDSN.isEmpty else { return log }
        return "Crashes and errors go to Sentry with home paths stripped. \(log)"
    }

    private var report: FeedbackReport {
        FeedbackReport(
            kind: kind,
            message: session.shell.feedbackDraft,
            appVersion: Diagnostics.appVersion,
            systemVersion: "macOS \(ProcessInfo.processInfo.operatingSystemVersionString)",
            log: attachesLog ? SentryReporting.redactPaths(Diagnostics.recentLog()) : nil
        )
    }

    private func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(report.body, forType: .string)
    }
}
