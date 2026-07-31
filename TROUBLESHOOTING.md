# Troubleshooting

Every message below is a literal string from the scripts. Match the user's error text exactly.

## Launcher aborts (dialog titled "Agent Task", bootstrap workspace closes)

The launcher publishes `ERROR` to its state file, shows the dialog, and closes the bootstrap
workspace. Nothing has been mutated unless stated otherwise.

| Message | Cause | Fix |
|---|---|---|
| `Current directory is not inside a Git repository` | ⌘N was pressed from a workspace whose cwd is not in a repo | Open a workspace inside the main checkout first |
| `Unable to locate the main Git checkout` | cwd is inside a worktree, and its `.git` is a file, not a directory | Run from the main checkout, not from another worktree |
| `Main checkout is in detached HEAD state` | No current branch to fork from | `git checkout <branch>` in the main checkout, or set `CMUX_AGENT_TASK_BASE` |
| `Metadata helper is unavailable: …` | `bin/agent-task-metadata` missing or not executable | Re-run `./install.sh` |
| `Unable to resolve Jira task metadata` | The metadata helper exited non-zero — its own error is the real one | Run the helper directly: `~/.config/cmux/bin/agent-task-metadata <KEY>` |
| `Metadata has no branch type` / `no slug` / `no workspace name` | Metadata JSON is malformed | Run the helper directly and inspect its JSON |
| `Unsupported branch type: <x>` | `branchType` outside `feat`/`fix`/`chore`. Blank value means the jq-empty-input bug — check that the metadata helper carries the `[ -n "${json//[[:space:]]/}" ]` guard | Re-run `./install.sh` to get the fixed helper |
| `Task slug may contain only letters, numbers, dots, underscores, and hyphens` | Slug contains spaces or non-ASCII, usually from a Jira summary the model mangled | Set `CMUX_AGENT_TASK_DISABLE_MODEL=1` and retry to use the deterministic slug |
| `Workspace name is empty` | Blank `workspaceName` | Same as above |
| `Existing directory does not match branch <b>: <dir>` | The directory exists but is not a worktree of that branch, or is on a different branch | Inspect with `git worktree list` and `git -C <dir> branch --show-current`, then decide manually. The launcher will not touch it. |
| `Branch already exists without the expected worktree: <b>` | Branch exists, worktree directory does not | Either `git worktree add <dir> <branch>` yourself, or delete the stale branch if it is unwanted |
| `Worktree directory already exists without the expected branch: <dir>` | Directory exists, branch does not | Remove or rename the directory once you are sure it holds nothing |
| Raw `git worktree add` output | Git refused the operation | Read the git message; usually a locked or prunable worktree — `git worktree prune` |
| `Unable to create the cmux workspace` | `cmux new-workspace` failed. The worktree was already created | `cmux config doctor`; the worktree exists, so a retry takes the Open Existing path |

## Metadata helper errors (`Error: …` on stderr)

| Message | Cause | Fix |
|---|---|---|
| `jq is required` | jq not on PATH | `brew install jq` |
| `Metadata schema is missing: …` | `schemas/agent-task-metadata.schema.json` not installed | Re-run `./install.sh` |
| `Enter a Jira task URL or key` | Input contained no `ABC-123` pattern | Paste a real key or a full browse URL |
| `Atlassian CLI is missing. Install acli and run: acli jira auth login` | `acli` not on PATH | `brew tap atlassian-labs/acli && brew install acli` |
| `Jira lookup failed. Run 'acli jira auth status' or 'acli jira auth login'. …` | Not authenticated, no network, or no permission on the issue | Run the suggested commands; the appended acli output is the real cause |
| `Jira response has no key` / `no summary` / `no issue type` | acli returned an unexpected shape | Run `acli jira workitem view <KEY> --fields key,summary,issuetype --json` and compare |
| `Jira response key does not match <KEY>` | acli resolved a different issue than requested | Check the key; possible Jira redirect after a project move |
| `Warning: Luna metadata generation failed; using deterministic fallback.` | **Not an error.** codex missing, unavailable, or produced invalid output | Nothing to do. Silence it permanently with `CMUX_AGENT_TASK_DISABLE_MODEL=1` |

## Installer errors

| Message | Cause | Fix |
|---|---|---|
| `macOS only — the launcher uses osascript dialogs` | Linux or WSL | Unsupported today |
| `<tool> is required (brew install <tool>)` | Missing `git`, `jq` or `python3` | Install it |
| `cmux CLI not found. …` | cmux not installed, or its CLI not enabled | Install the cask, open cmux once, enable the CLI in settings |
| `Homebrew is required: https://brew.sh` | No brew | Install brew, or run `./install.sh` with deps installed another way |
| `no skills found in …@<ref> (layout changed?)` | The upstream cmux repo moved its `skills/` directory | Check the repo layout, then update `bootstrap-deps.sh` |
| `config merge failed` | `cmux.json` is not parseable even as JSONC | Restore the newest `cmux.json.*.bak`, or move the file aside and re-run to get a fresh one |
| `cannot parse …/cmux.json as JSONC: …` | Genuinely broken JSON, usually a hand-edit | Same as above |

## Warnings that are safe to ignore

| Message | Meaning |
|---|---|
| `codex missing — deterministic slug fallback is used instead. Fully supported.` | Working as designed |
| `lazygit missing — Git pane falls back to 'git status' + shell` | Cosmetic |
| `cmux.json is rewritten as plain JSON — any comments you had are only in the backup` | Expected; the backup is beside the file |
| `NOTE ui.newWorkspace.action is '<x>' — left untouched; ⌘N will not open Agent Task` | Your ⌘N binding was preserved; use the cmux UI to launch Agent Task |
| `cmux reload-config failed — restart cmux manually` | Quit and reopen cmux |
| `cmux hooks setup --agent codex failed — run it from a terminal *inside* cmux` | Run it from a cmux terminal surface, not Terminal.app |

## Diagnosis by symptom

**Run pane lists scripts but every one fails.** The worktree has no `.env` and no
`node_modules`. Seed it: copy `.env` from the main checkout and install dependencies.

**Claude pane opens and immediately exits.** `claude` is not on PATH. Check with
`command -v claude`.

**⌘N does not open Agent Task.** Either the installer preserved a pre-existing binding (look
for the `NOTE` line in its output), or cmux has not reloaded. Check
`jq -r '.ui.newWorkspace.action' ~/.config/cmux/cmux.json` — it should print `agent-task`.

**Panes open in the wrong directory.** All three panes inherit the workspace cwd. Verify with
`pwd`, `git branch --show-current`, `git worktree list` in the Run pane.

**Branch names differ from a colleague's.** Expected when one of you has `codex` and the other
does not. Compare `command -v codex` on both machines.

## Collecting information before asking for help

```bash
sw_vers -productVersion
cmux --version; jq --version; git --version
command -v claude codex acli lazygit
~/.config/cmux/tests/agent-task-metadata-test.sh
~/.config/cmux/tests/agent-task-launcher-test.sh
jq -r '.actions."agent-task".type, .ui.newWorkspace.action' ~/.config/cmux/cmux.json
```

To reproduce metadata generation without any dialogs:

```bash
CMUX_AGENT_TASK_DISABLE_MODEL=1 ~/.config/cmux/bin/agent-task-metadata <KEY>
```
