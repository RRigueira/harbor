# Harbor

Mac app that tracks GitHub projects locally and on origin. The sidebar is the project list. Selecting a project shows tasks, worktrees, pull requests, recent branches, and matched mail or chat.

Reads, never sends. AI agents can edit what Harbor keeps through [its MCP server](MCP.md). SSH keys stay in `~/.ssh`. GitHub tokens stay with `gh`.

## Run

```bash
make run
```

Download from [GitHub Releases](https://github.com/RRigueira/harbor/releases). Crashes and errors go to Sentry only when a DSN is set; the full log stays in `~/Library/Logs/Harbor/`.

See [LOCAL.md](LOCAL.md), [PUBLISH.md](PUBLISH.md), [CONTRIBUTING.md](CONTRIBUTING.md) and [STRUCTURE.md](STRUCTURE.md).

[Buy me a coffee](https://buymeacoffee.com/ruirigueira)
