# cmux Agent Task workflow

Turn a Jira task into a ready-to-work environment with one keystroke: an isolated Git
worktree, a dedicated cmux workspace, and Claude, Run and Git panes already sitting in it.

```
⌘N in cmux
  ↓  a dialog asks for a Jira URL or key
  ↓  acli fetches key, summary, issue type
  ↓  codex names the branch (optional — deterministic fallback otherwise)
  ↓  the launcher creates <type>/<KEY-slug> as a new Git worktree
  ↓  cmux opens a workspace rooted in that worktree
     ├── Claude   claude --dangerously-skip-permissions
     ├── Run      package.json scripts / Make targets / Just recipes
     └── Git      lazygit
```

No manual branching, no `cd`, no polluting the main checkout, and no half-finished work
sitting in a dirty tree when the next urgent task arrives.

## Install

```bash
git clone <repo-url> cmux-agent-workflow && cd cmux-agent-workflow && ./setup.sh
```

That is the whole thing. `setup.sh` installs dependencies, syncs cmux skills, sets up hooks,
installs the scripts, wires `cmux.json`, opens the interactive Jira login, and runs the test
suites. It is idempotent — re-run it any time to update or repair.

| Command | Use |
|---|---|
| `./setup.sh` | Full setup or update |
| `./setup.sh --check` | Verify an existing install, write nothing |
| `./setup.sh --force` | Rewrite the `cmux.json` wiring |
| `./setup.sh --skip-brew` | Dependencies installed another way |
| `./setup.sh --skip-skills` | Do not touch `~/.claude/skills` or `~/.codex/skills` |
| `./setup.sh --no-jira` | Skip the interactive Atlassian login |

Then press `⌘N` in cmux and paste a Jira URL or key.

## How it works

### The pieces, and what each is allowed to do

| Component | Responsibility | Explicitly does NOT |
|---|---|---|
| `acli` | Fetch key, summary, issue type from Jira | — |
| `codex` | Pick `branchType`, `slug`, `workspaceName` | Touch Git, run shell, see credentials |
| `bin/agent-task-metadata` | Validate the model output against a JSON schema; fall back to a deterministic name | Mutate anything |
| `bin/agent-task-launcher` | Every Git and cmux operation | Call the model |
| `claude` | Write code inside the finished worktree | Create the worktree |

The important line is between the model and the mutations. The model receives exactly
`{key, summary, issueType}` — no tokens, no repo access, no shell. It returns three strings.
If those strings fail schema validation, they are thrown away and a deterministic name is used
instead. Every branch and worktree operation happens in plain bash that behaves the same way
every time.

### Naming

Branch: `<branchType>/<slug>`, where `branchType` is one of `feat`, `fix`, `chore`.

The slug must match `^[A-Z][A-Z0-9]+-[0-9]+-[A-Za-z0-9][A-Za-z0-9._-]*$`, be at most 80 chars,
and start with the uppercase Jira key. This is enforced twice — by the JSON schema handed to
the model, and again by the launcher before it touches Git.

Without `codex`, the fallback derives everything from Jira: issue types containing `bug` or
`defect` become `fix`; `task`, `story`, `epic`, `feature` become `feat`; anything else is
`chore`. The slug is the key plus the kebab-cased summary, e.g.
`fix/CHW-167-fix-chat-paywall-layout`.

### Where things end up

Worktree: `<parent of the repo>/.worktrees/<slug>`, override with
`CMUX_AGENT_TASK_WORKTREES_DIR`.

Base branch: whatever the main checkout currently has checked out, override with
`CMUX_AGENT_TASK_BASE`. Nothing is hardcoded to `main` or `develop`.

### Running the same task twice

The launcher checks the branch and the directory independently, which gives four cases:

| Branch | Directory | Behaviour |
|---|---|---|
| absent | absent | Creates both |
| present | present, matching | Offers **Open Existing** or **Cancel** |
| present | absent | Aborts — refuses to guess |
| absent | present | Aborts — refuses to overwrite |

A directory that exists but is checked out on a different branch also aborts. The launcher
never deletes a worktree, never force-creates a branch, and never overwrites your work. A
collision always ends in a human decision.

### What the installer does to `cmux.json`

`cmux.json` is JSONC — JSON with comments — so `jq` cannot read it and naive comment-stripping
corrupts URLs and paths inside strings. `tools/apply-config.py` strips comments with a real
tokenizer that respects strings and escapes, merges only the keys this project owns, and writes
valid JSON back.

Your settings survive. Appearance, keybindings, sidebar config are all left alone. Two
deliberate exceptions:

- **Comments are lost.** The file is rewritten as plain JSON. A timestamped `.bak` is always
  written first.
- **`ui.newWorkspace.action`** is only claimed if it is unset or already `agent-task`. If you
  have bound ⌘N to something else, the installer keeps your binding and says so — the Agent
  Task action is still reachable from the cmux UI.

### What lands on disk

Into `~/.config/cmux/` (override with `CMUX_CONFIG_DIR`):

| Path | Purpose |
|---|---|
| `bin/agent-task-launcher` | Git and cmux operations; also the entrypoint for each pane |
| `bin/agent-task-metadata` | Jira lookup → `{branchType, slug, workspaceName}` |
| `schemas/agent-task-metadata.schema.json` | Structured-output contract for the model |
| `tests/*.sh` | Self-contained test suites |
| `cmux.json` | Gains the `agent-task` action and the `Agent Task Bootstrap` command |

Plus cmux skills into `~/.claude/skills` and `~/.codex/skills`, and codex hooks when codex is
installed.

### Launcher modes

The same script backs all four panes, which is why they always share one cwd:

| Mode | Does |
|---|---|
| `bootstrap` | Prompt, resolve metadata, create branch and worktree, open the workspace |
| `claude` | `exec claude --dangerously-skip-permissions` |
| `run-current` | List package/Make/Just commands, then `exec $SHELL -l` |
| `git-current` | `exec lazygit`, or `git status` plus a shell if lazygit is missing |

## Requirements

Required: macOS, `cmux`, `git`, `jq`, `python3` (installer only).

Recommended: `claude` (the Claude pane), `acli` (Jira lookup), `lazygit` (the Git pane).

Optional: `codex` — model-generated branch names. Without it the deterministic name is used,
which is fully supported. A missing codex is not a broken install.

macOS only: the Jira prompt and the collision dialogs are `osascript`.

### Manual steps

`setup.sh` runs the Atlassian login for you, but that flow is interactive by nature — you will
have to complete it in the browser. Installing `claude` and `codex` is also left to you; they
are deliberately not in the `Brewfile`.

### What is identical across machines, and what is not

Identical: the scripts, the schema, the tests, the `agent-task` action and command, the naming
contract, all safety behaviour.

Not identical:

- **Branch names** differ between a machine with `codex` and one without.
- **Appearance** — the theme fragment is opt-in.
- **⌘N** — not rebound if you already bound it to something else.
- **Worktree location** — derived from where you keep your repos.
- **`layouts.json`** is deliberately not shipped; it contains absolute paths to local checkouts.

Pin the skills revision so at least those are byte-identical for everyone — `setup.sh` prints
the resolved SHA on every run:

```bash
CMUX_SKILLS_REF=<sha> ./setup.sh
```

### Optional theme

Dark plus a Claude-orange sidebar tint, opt-in:

```bash
python3 tools/apply-config.py ~/.config/cmux/cmux.json cmux.personal.fragment.json --plain
```

## Configuration

| Variable | Default | Effect |
|---|---|---|
| `CMUX_AGENT_TASK_WORKTREES_DIR` | `<parent of repo>/.worktrees` | Where worktrees are created |
| `CMUX_AGENT_TASK_BASE` | current branch of the main checkout | Branch new worktrees fork from |
| `CMUX_AGENT_TASK_DISABLE_MODEL` | `0` | `1` skips codex entirely |
| `CMUX_AGENT_TASK_NONINTERACTIVE` | `0` | `1` suppresses dialogs |
| `CMUX_AGENT_TASK_INPUT` | — | Pre-supply the Jira URL/key instead of prompting |
| `CMUX_AGENT_TASK_JIRA_JSON` | — | Bypass `acli` with a literal Jira payload |
| `CMUX_AGENT_TASK_METADATA_JSON` | — | Bypass metadata generation entirely |
| `CMUX_AGENT_TASK_OPEN_EXISTING` | — | `1`/`0` answers the "worktree exists" dialog |
| `CMUX_AGENT_TASK_NO_EXEC` | `0` | Panes print their cwd instead of exec'ing |
| `CMUX_CONFIG_DIR` | `~/.config/cmux` | Install target |
| `CMUX_SKILLS_REF` | `main` | cmux skills revision |

## Verifying

```bash
./setup.sh --check                 # preflight + both suites, no writes
./tests/setup-smoke-test.sh        # rehearses the whole flow against mock binaries
cmux config doctor
```

`setup-smoke-test.sh` builds a fake `cmux`, `claude`, `acli`, `codex`, `brew` and a local
skills remote, installs into a throwaway directory, and asserts nine properties — including
that a second run changes nothing and that a pre-existing `cmux.json` keeps its settings,
its ⌘N binding, and gets a backup. It needs no network and no real cmux, so it also works in CI.

When something fails, see [TROUBLESHOOTING.md](TROUBLESHOOTING.md) — every error string the
scripts can emit is listed there with its cause and fix.

## Known gaps

- **A fresh worktree has no `.env` and no `node_modules`.** The Run pane lists the scripts but
  they fail until the worktree is seeded. This is per-repo; add a post-create hook if it bites.
- **macOS only.** A Linux port needs a different prompt mechanism than `osascript`.
- **`cmux.json` comments do not survive install.** Backed up, but not preserved.
- **`claude --dangerously-skip-permissions`** is how the Claude pane starts. Deliberate, but
  worth being an explicit team decision rather than a surprise.

## Getting help from Claude

`CLAUDE.md` ships with the repo, so running Claude Code inside the clone gives you guided
install and error diagnosis with no extra setup — and it cannot go stale, because it is
versioned next to the scripts.

`claude-project/` is an optional export for a shared Claude Project, for people who prefer a
chat window. Paste `PROJECT-INSTRUCTIONS.md` into the Project instructions and upload the
generated `01`–`03` files as knowledge. Regenerate after any change — uploaded knowledge is a
snapshot, not a link:

```bash
./tools/build-project-pack.sh
```

Each pack records the commit and per-file sha256 it was built from, so staleness is detectable
instead of silent.

## Repository layout

```
setup.sh                    single entrypoint
bootstrap-deps.sh           brew, cmux skills, hooks
install.sh                  file install, cmux.json wiring, tests
Brewfile                    git, jq, lazygit, acli, cmux
bin/                        the two scripts that do the real work
schemas/                    model output contract
tests/                      two unit suites + the setup smoke test
tools/apply-config.py       JSONC-safe config merge
tools/build-project-pack.sh regenerates claude-project/
cmux.fragment.json          the wiring that gets merged in
cmux.personal.fragment.json optional theme
CLAUDE.md                   instructions for Claude Code in this repo
TROUBLESHOOTING.md          every error string, cause, fix
```

## Notes for maintainers

Target bash 3.2 — that is what stock macOS ships as `/bin/bash`. No `mapfile`, no
`declare -A`, no `${var^^}`.

`agent-task-metadata` rejects blank model output explicitly, because `jq -e` exits 0 on empty
stdin in jq 1.6. Without that guard a blank `branchType` reaches the launcher and the run dies
with `Unsupported branch type:`. There is a regression test; keep it.

`AGENT_TASK_TEST_MODE=1` relaxes the macOS check and skips brew. It exists for
`tests/setup-smoke-test.sh` and should not be used for anything else.
