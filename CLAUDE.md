# CLAUDE.md

This repo installs the cmux Agent Task workflow: one Jira task becomes an isolated Git
worktree plus a dedicated cmux workspace with Claude, Run and Git panes.

Read `README.md` for the architecture and `TROUBLESHOOTING.md` before diagnosing any failure —
every error string the scripts can emit is listed there with its cause and fix. Quote the real
line from `bin/` rather than guessing at behaviour.

## Helping someone install

One command: `./setup.sh`. It chains `bootstrap-deps.sh` (brew, skills, hooks) into
`install.sh` (files, cmux.json wiring, tests) and finishes with the Jira login. Idempotent, so
re-running is the correct way to update or recover. `./setup.sh --check` validates without
writing. The sub-scripts remain individually runnable for narrow cases.

`acli jira auth login` is interactive and cannot be automated — always a manual step.

`codex` is optional. Without it the deterministic slug is used, which is fully supported. A
missing codex is not a broken install.

macOS only: the prompts are `osascript`. There is no Linux or WSL path today; do not invent one.

## Rules when changing this repo

- Target bash 3.2 — stock macOS `/bin/bash`. No `mapfile`, no `declare -A`, no `${var^^}`.
  There is a comment marking the one place this already bit us.
- Never hardcode `/Users/<name>` or `$HOME` into `bin/`. The scripts locate themselves with
  `$(dirname "$0")` and must keep working from any install prefix.
- `cmux.json` is JSONC. Never parse it with `jq` and never hand-edit the wiring. Go through
  `tools/apply-config.py`, which strips comments with a real tokenizer.
- `agent-task-metadata` must reject blank model output explicitly — `jq -e` exits 0 on empty
  stdin in jq 1.6. Removing that guard sends a blank `branchType` to the launcher. There is a
  regression test; keep it.
- Keep the launcher deterministic. The model picks names only; it never runs Git or shell.
- Never add code that deletes a worktree or force-creates a branch. Collisions must stop and
  ask the human.
- Do not commit `layouts.json` or `cmux.json` from a real machine — absolute local paths.

## After changing anything

```bash
bash -n bin/* setup.sh install.sh bootstrap-deps.sh
./tests/setup-smoke-test.sh     # rehearses the full flow against mocks; run this always
./tools/build-project-pack.sh   # refresh the Claude Project export
```

The smoke test must print `PASS: setup smoke test`. It needs no network and no real cmux, and
it is the fastest way to catch a regression in the install path. `AGENT_TASK_TEST_MODE=1`
exists for it alone — relaxes the macOS check and skips brew. Do not use it elsewhere.
