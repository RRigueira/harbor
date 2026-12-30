# Structure

```
harbor/
├── Package.swift
├── Makefile
├── Sources/Harbor/
│   ├── HarborApp.swift
│   ├── Views.swift
│   ├── NoteEditor.swift
│   ├── NoteImageStore.swift
│   ├── HarborSession.swift
│   ├── Theme.swift
│   ├── Models.swift
│   ├── RepoScanner.swift
│   ├── GitStateService.swift
│   ├── GitRemoteParser.swift
│   ├── HarborStore.swift
│   ├── HarborRules.swift
│   ├── MCP/HarborMCP.swift
│   ├── MCP/MCPProtocol.swift
│   ├── MCP/HarborTools.swift
│   ├── MCP/NoteText.swift
│   ├── Matcher.swift
│   ├── ProcessRunner.swift
│   ├── KeychainStore.swift
│   ├── Channels/WorkServiceSecrets.swift
│   ├── Channels/JiraConnector.swift
│   ├── Channels/TrelloConnector.swift
│   ├── Channels/MiroConnector.swift
│   ├── Channels/WorkServiceConnectionCards.swift
│   ├── Channels/ServiceOnboardingSheet.swift
│   ├── Channels/SlackDesktopCache.swift
│   ├── Channels/SnappyBlock.swift
│   ├── Channels/V8ValueDeserializer.swift
│   ├── Diagnostics.swift
│   ├── FeedbackReport.swift
│   ├── FeedbackViews.swift
│   ├── SentryReporting.swift
│   └── Info.plist
├── Tests/HarborTests/
├── scripts/
│   ├── sign-identity.sh
│   └── make-icon.swift
└── Harbor.entitlements
```

Runtime: `HarborApp` owns `HarborSession`. The window is a project sidebar, a header with text tabs for Overview / Tasks / Notes / Secrets / Files / Git / AI, one center list, and a details pane that opens for a selected repo, task, file, pull request, session, skill, or unmatched item. Opening a project lands on Overview. Notes keeps a list on the left of the canvas and a title plus rich-text editor on the right. The body is stored as rich text, with a plain preview in the list. Notes can keep checklists, clickable links, and pasted or dropped images. Image files live in a `notes` folder next to the store. Secret names live in SQLite. String values stay in Keychain. Secret files are copied into a `secrets` folder next to the store. Lists stay compact: counts in the headers, file rows with a channel name, and the selected sidebar row in blue. Unmatched is a compact inbox list. SQLite lives in `~/Library/Application Support/Harbor/harbor.sqlite` unless Connections has chosen another folder. Logs live in `~/Library/Logs/Harbor/`.
