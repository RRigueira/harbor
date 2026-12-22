# Local Harbor

## Requirements

- macOS 14+
- Xcode command-line tools (`swift`)
- `git`
- `gh` for pull requests
- Optional: Full Disk Access for Mail, Grok API key, Slack user token, Teams Entra consent

## Commands

```bash
make run
make app
swift build
make clean
```

## Smoke checks

1. `make run` opens Harbor.
2. Sidebar lists GitHub projects found under `~/Projects` and `/Volumes/Lexar/Projects`.
3. Selecting a project shows Tasks, Worktrees, Pull requests, and Recent branches.
4. Connections shows gh accounts, SSH probes, and empty Grok / Slack / Teams states until you add secrets.
5. Mail stays empty until Full Disk Access is granted.
