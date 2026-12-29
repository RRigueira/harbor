# Local Harbor

## Requirements

- macOS 14+
- Xcode command-line tools (`swift`)
- `git`
- `gh` for pull requests
- Optional: Full Disk Access for Mail, Grok API key, Slack user token, Slack desktop cache, Teams Entra consent, Jira Cloud email and API token, Jira Data Center PAT, Trello Power-Up key and user token, Miro OAuth token

## Commands

```bash
make run
make app
swift build
make clean
```

## Signing

Builds are ad-hoc signed, so macOS asks for Keychain access again after a rebuild. To keep "Always Allow", put a signing identity in `local.mk` (ignored by git):

```make
SIGN_ID := Apple Development: Your Name (XXXXXXXXXX)
```

`security find-identity -v -p codesigning` lists yours.

## Smoke checks

1. `make run` opens Harbor.
2. Sidebar lists GitHub projects found under `~/Projects` and `/Volumes/Lexar/Projects`.
3. Selecting a project lands on Overview with repos, open tasks, recent files, pull requests, notes, and secret names. Header tabs are Overview, Tasks, Notes, Secrets, Files, Git, and AI. The details pane stays closed until a row is selected. File rows show a channel name; the address is in details. The selected sidebar row is Harbor blue. New task opens the Tasks composer. Notes lists notes on the left and edits title and rich-text body on the right, with a format bar, checklists, links, pasted or dropped images, and autosave. Secrets can add a string or a file, then reveal, copy, and delete. A repo row opens that repo. Unmatched is a compact inbox list.
4. Connections shows gh accounts, SSH probes, and empty Grok / Slack / Teams / Jira / Trello / Miro states until you add secrets.
5. Scan Slack desktop cache lists workspaces and named channels already cached by Slack on this Mac.
6. On a project, Load channels can include cached Slack channels. Import files and links uses the token first, then the desktop cache.
7. Mail stays empty until Full Disk Access is granted.
8. Connections → Store shows the current store folder. Choose folder copies the store into an empty folder and opens it. Use default folder returns to ~/Library/Application Support/Harbor.
