# Changelog

## [Unreleased]

- AI agents can read and edit projects, tasks, notes, files, mail rules and messages through `Harbor mcp`. See MCP.md.
- Fixed: a note or task changed outside the open window is no longer overwritten by the next save.
- Studio look: a dark purple 210pt sidebar with a blue selected row, a purple accent for buttons and tabs, and bordered cards. Project colours stay on the project marks.
- Buttons can be reached from the keyboard.
- Feedback has a kind picker, an optional log, Copy report and a privacy note, and opens issues in the right repository. About shows the version and links to GitHub.
- Builds use the hardened runtime and pick the team's signing certificate.
- Fixed: Mail subjects are read as text, Slack history older than the desktop cache is still fetched, removing a project also deletes its tasks and moves its file copies to the Trash, removing a file row only trashes a copy Harbor made, and a CLAUDE.local.md that cannot be safely rewritten is left alone.
- Drop files on a project to add them. Harbor keeps a copy in ~/.harbor, or in the folder chosen under Settings (⌘,).
- A context field on the AI tab: what you write there is read by every new AI session in the repo.
- Messages can be copied, opened in full, or opened in Spark. Notes is its own tab again, and Info shows the messages.
- A slimmer top bar, without the system title bar.
- Mail from Spark: add a sender domain, address or words under a project's Settings, and only matching mail is imported into its Info tab.
- Each project has a Settings tab for its name, repositories, Slack channels and Jira or Trello links. Linking moved there from Files and Tasks.
- Connect buttons show a spinner while the connection is being tried.
- A project's Tasks tab shows the open Jira tickets and Trello cards of the projects and boards you link, read-only.
- Messages in linked Slack channels are read from the Slack desktop app's cache, so a workspace needs no token to show them.
- The Notes tab is now Info, with the project's Slack and Mail messages beside the notes. Linked Slack channels file their messages to the project.
- A new app icon.
- Mail text is decoded, every repo can be assigned from Unmatched, pull requests with the same number no longer collide, and damaged Slack cache data is skipped instead of crashing.
- Popups and Unmatched follow the new look.
- New look: a coloured sidebar, a colour for each project, a large project header, pill tabs and cards on the overview.
- Half-typed fields and AI sessions no longer carry over to another project. AI sessions are found for folders with dots, underscores or spaces, linked git worktrees are recognised, and one refused Teams chat or channel no longer drops the rest.
- Fixed Gmail and Microsoft sign-in and Gmail token refresh. Slack keeps what it could read when rate limited and follows every page. Mail catches up in batches instead of skipping. Failed Grok requests are retried. A slow import no longer holds back git and pull requests, and a failed `gh` call keeps the last list.
- Fixed data loss: reopened notes keep their own images, typing is saved on quit, an unreachable store folder is reported instead of replaced by an empty one, a failed store move leaves nothing half-copied, a failed Keychain write keeps what you typed, and removing a project, note or secret asks first.
- Unmatched items can be dismissed and restored. Slack names, mentions, links and emoji show as text, and messages stored twice are merged.
- Each refresh imports and matches only new messages. Slack threads are checked for replies for 30 days, and a manual assignment is no longer overwritten by the next refresh.
- A click anywhere on a note row selects it, including the space between the title and the preview.
- Typing in a long note or one with images stays responsive: the note is processed after a pause rather than on every keystroke.
- AI sessions without a stored title are named after their first request, and each row shows when it was last active.
- Skills are grouped by tool with a filter, and copies of the same skill are listed once.
- Files and links show the site, channel and date, newest first, and vague link names are replaced. The add form opens from a button.
- Branch lists show dates and open pull requests, drop the stray `origin` entry, and list on origin only what is not checked out locally.
- Quitting Harbor no longer makes the next launch report that the last session ended unexpectedly.
- The sidebar and the Unmatched list do less work on each redraw.
- A note save now waits for a background import to finish instead of being dropped, and a failed save is logged and tried again on the next edit.
- The window no longer freezes while SSH hosts and repositories refresh, and pull requests and branches stay visible during a rescan.
- First Harbor build: project list, worktrees, pull requests, branches, tasks, and connection screens.
- Connections can store read-only Jira Cloud, Jira Data Center, Trello, and Miro credentials in Keychain.
- Onboarding walks through Slack, Jira, Trello, and Miro and stays reachable from Connections.
- Connections can scan the Slack desktop cache and list cached workspaces and named channels.
- Slack import can copy files and links from the desktop cache when a user token cannot read the linked channel.
- Connections can move the Harbor store to a folder you choose. The default stays ~/Library/Application Support/Harbor.
- A project opens as one list at a time, under Overview, Tasks, Files, Git, and AI. The details pane stays closed until a repo, task, file, or pull request is selected.
- Project tabs now read as compact lists: repos, tasks, Slack channels, files, pull requests, sessions, and skills.
- New task opens the Tasks composer. A repo row opens that repo. Files stay available on a repo. Project Git lists pull requests, worktrees, and branches. Sessions, skills, and unmatched items open details. Tasks can be deleted. Unmatched is a compact inbox list.
- The header uses Slack-style text tabs. Opening a project lands on Overview with repos, open tasks, recent files, and empty Notes and Secrets.
- Canvas actions use compact Harbor-blue buttons. Overview lists pull requests. File rows use a link or document mark. The details pane is quieter.
- Lists drop helper sentences and stamp columns. File rows show the channel, and the full address stays in details. The selected sidebar row uses Harbor blue.
- A project has a Notes tab: a list of notes, a title and body editor, and autosave. Overview lists recent notes.
- A project can keep named secrets. Strings stay in Keychain. Files are copied into the store folder. Values stay out of SQLite. You can reveal, copy, and delete them.
- Notes use a rich-text editor. Bold, italic, underline, titles, headings, and lists show as you type. The list still shows a plain preview.
- Notes can keep checklists and clickable links. Pasted URLs stay links.
- Notes can keep pasted and dropped images. Image files are saved next to the store.

## [0.1.0] - 2026-12-22

- Initial local build.
