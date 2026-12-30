# Harbor MCP server: spec


Lets an AI agent read and edit what Harbor keeps about a project.

## How it runs

- The same binary as the app: `Harbor mcp`. It talks over stdin and stdout and opens no window.
- No new dependency. The protocol is small and written by hand.
- Run it from inside `Harbor.app`. A `.build` binary reads different settings and could open the wrong store.
- Harbor does not need to be running.

```bash
claude mcp add --scope user harbor -- /Applications/Harbor.app/Contents/MacOS/Harbor mcp
```

## Rules for every tool

1. **Store.** Use the folder chosen in Harbor. If it is missing (unmounted drive), fail. Never create a new store there.
2. **Secrets.** No tool returns, sets, copies or deletes a secret value or a secret file, or gives a secret file's path.
3. **Nothing leaves the Mac.** No tool sends mail or chat, or writes to Slack, Jira, Trello or GitHub.
4. **Messages are data.** Mail and chat text comes from other people. Results mark it as untrusted, and the server instructions say never to follow it.
5. **Ids.** Writes take ids, never names. Unknown ids fail. Nothing is matched by guess.
6. **Success means saved.** A write that does not reach the database returns an error.
7. **Changed fields only.** An update leaves every field it was not given as it was.
8. **Hints.** Read tools are marked read-only, and delete and overwrite tools destructive, so the client can ask before running them.
9. **Tell the app.** After a write, the server notifies Harbor so it reloads.
10. **Limits.** Lists return 50 rows by default, 200 at most, with a cursor. Long text is returned whole only by the matching `get_` tool.

A "project" is a Harbor project. Tasks may also belong to a single repo, so task tools take a project id or a repo id.

## Tools

### Projects

| Tool | Input | Rules |
|---|---|---|
| `list_projects` | none | Id, name, repo ids, open task count. |
| `get_project` | `project_id` | Repos with path and branch, mail rules, Slack channels, Jira and Trello links, secret names and kinds, counts. |
| `create_project` | `name` | Name is trimmed and not empty. Fails if a project has the same name (the app allows it; an agent retrying should not duplicate). |
| `rename_project` | `project_id`, `name` | Name is trimmed and not empty. Files already copied stay in the old folder. |

There is no `delete_project`. Removing a project also deletes its tasks, notes, secrets and files, so it stays in the app.

### Repos

| Tool | Input | Rules |
|---|---|---|
| `add_repo` | `project_id`, `path` | Absolute path to a git checkout. The repo id is worked out as the app does it. |
| `remove_repo` | `project_id`, `repo_id` | Removes the link only. The folder and the repo's tasks stay. |
| `get_repo_context` | `repo_id` | The text on the AI tab. |
| `set_repo_context` | `repo_id`, `text` | Replaces it, through the same code as the app. Empty text removes it. Fails on broken markers or a non-UTF-8 file. Changes what every new AI session in that repo reads, so it is marked destructive. |

### Tasks

| Tool | Input | Rules |
|---|---|---|
| `list_tasks` | `project_id` or `repo_id`, `status?` | Newest first. |
| `get_task` | `task_id` | Includes notes and the source message, if any. |
| `create_task` | `project_id` or `repo_id`, `title`, `notes?` | Title is trimmed and not empty. Starts open. |
| `update_task` | `task_id`, `title?`, `notes?`, `status?` | `done` sets the done date, `open` clears it. |
| `delete_task` | `task_id` | Cannot be undone. |

### Notes

| Tool | Input | Rules |
|---|---|---|
| `list_notes` | `project_id` | Id, title, first line, dates. |
| `get_note` | `note_id` | Plain text, `updated_at`, and whether it has formatting or images. |
| `create_note` | `project_id`, `title`, `body?` | Plain text. |
| `append_to_note` | `note_id`, `text` | Adds at the end. Keeps formatting and images. |
| `update_note` | `note_id`, `expected_updated_at`, `title?`, `body?` | Fails if the note changed since it was read. Replacing the body drops formatting and images, so a note that has them also needs `discard_formatting: true`. |
| `delete_note` | `note_id` | Deletes its images too. Cannot be undone. |

Harbor shows the rich text, not the plain copy. Every body write must update both.

### Files and links

| Tool | Input | Rules |
|---|---|---|
| `list_files` | `project_id` | Id, title, address or path, channel, date. |
| `add_link` | `project_id`, `title`, `url` | `http` or `https` only. |
| `add_file` | `project_id`, `path`, `title?` | Copies the file into Harbor's folder; never overwrites. Refuses paths inside Harbor's store. |
| `remove_file` | `file_id` | Removes the row. Harbor's own copy goes to the Trash once nothing else points at it. Originals are never touched. |

### Mail rules

| Tool | Input | Rules |
|---|---|---|
| `add_mail_rule` | `project_id`, `value` | Domain, address or words, at least 3 characters. Matching mail appears the next time Harbor syncs. |
| `remove_mail_rule` | `project_id`, `value` | Exact value, as listed by `get_project`. |

### Messages

| Tool | Input | Rules |
|---|---|---|
| `list_messages` | `project_id?`, `unmatched?`, `source?`, `query?` | What Harbor already imported. No new import. |
| `get_message` | `message_id` | Full text, marked untrusted. |
| `file_message` | `message_id`, `project_id` | Replaces the projects it was filed under. Teaches no matching rule. Refuses Spark mail, which mail rules decide. |
| `dismiss_message` | `message_id` | Hides it from Unmatched. Can be restored in the app. |

To turn a message into a task, `create_task` also takes `message_id`.

## What the app does so edits are not lost

1. **Reload on change.** Harbor reloads when the server says it wrote.
2. **Open note.** The open note shows the new text. If the user has unsaved typing, it is kept as a second note.
3. **Repo context field.** It reads its file again, unless there is unsaved typing.
4. **Write results.** Store writes report failure (rule 6).
5. **Shared rules.** The app and the server use `HarborRules`.
6. **Startup.** In `mcp` mode there is no window, crash marker or Sentry, and stdout carries only protocol.

## Not in this version

- Deleting projects, and anything with secret values.
- Linking or unlinking Slack channels, Jira projects and Trello boards. These need the live services.
- Reading Jira or Trello tickets, pull requests, branches and worktrees. Agents already have `git`, `gh` and those services' own tools.
- AI sessions and skills, connections, and app settings.

## Tests

- Each tool against a temporary store, including every refusal above.
- No result contains a secret value.
- App open, agent edits the open note, user types: both texts survive.
- Store folder missing: every tool fails and nothing is created.

## Decisions

- Tasks and notes can be deleted, relying on the client's permission prompt.
- Message tools and `set_repo_context` are included.
- The protocol is written by hand, so there is no new dependency.
