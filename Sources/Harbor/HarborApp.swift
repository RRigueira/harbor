import AppKit
import SwiftUI

/// Without this the next launch reports the previous one as a crash.
private final class HarborAppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillTerminate(_ notification: Notification) {
        Diagnostics.markCleanExit()
    }
}

@main
enum HarborMain {
    static func main() {
        // `Harbor mcp` serves AI agents over stdio: no window, crash markers or Sentry.
        if CommandLine.arguments.dropFirst().first == "mcp" {
            HarborMCP.run()
        } else {
            HarborApp.main()
        }
    }
}

struct HarborApp: App {
    @NSApplicationDelegateAdaptor private var appDelegate: HarborAppDelegate
    @State private var session = HarborSession()

    init() {
        SentryReporting.install()
        Diagnostics.install()
    }

    var body: some Scene {
        WindowGroup {
            ContentView(session: session)
                .frame(minWidth: 1180, minHeight: 740)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1440, height: 960)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About Harbor") {
                    session.shell.showAbout = true
                }
            }
            CommandGroup(after: .appInfo) {
                Button("Buy me a coffee…") {
                    NSWorkspace.shared.open(HarborLinks.coffee)
                }
            }
            CommandGroup(replacing: .newItem) {
                Button("New task") {
                    session.addTask()
                }
                .keyboardShortcut("n")
            }
            CommandGroup(after: .help) {
                Button("Suggest a source…") { session.shell.feedbackKind = .source }
                Button("Send a suggestion…") { session.shell.feedbackKind = .suggestion }
                Button("Report a problem…") { session.shell.feedbackKind = .problem }
                Divider()
                Button("Open diagnostics folder") { Diagnostics.openFolder() }
            }
        }
        Settings {
            HarborSettingsView()
        }
    }
}
