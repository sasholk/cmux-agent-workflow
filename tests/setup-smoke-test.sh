#!/usr/bin/env bash
# Rehearses ./setup.sh end to end against mock binaries, in a throwaway config dir.
# Proves the one-command flow works without touching the real machine, and that a second
# run is idempotent. Runs on Linux too, which is why CI can use it.

set -euo pipefail

repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
root="$(mktemp -d "${TMPDIR:-/tmp}/setup-smoke.XXXXXX")"
trap 'rm -rf "$root"' EXIT

mock_bin="$root/bin"
config_dir="$root/config"
skills_repo="$root/skills-remote"
mkdir -p "$mock_bin" "$config_dir"

pass=0
fail() { printf '\033[31mFAIL\033[0m %s\n' "$1" >&2; exit 1; }
step() { printf '\nTest: %s\n' "$1"; }
good() { printf '  \033[32mok\033[0m %s\n' "$1"; pass=$((pass + 1)); }

# ------------------------------------------------------------------ mock tools
make_mock() {
  local name="$1"; shift
  cat > "$mock_bin/$name" <<MOCK
#!/usr/bin/env bash
printf '%s %s\n' "$name" "\$*" >> "$root/calls.log"
$*
MOCK
  chmod +x "$mock_bin/$name"
}

make_mock cmux 'case "$1" in --version) echo "cmux 0.0.0-mock";; *) exit 0;; esac'
make_mock lazygit 'exit 0'
make_mock claude 'exit 0'
make_mock codex 'exit 0'
make_mock acli 'exit 1'   # not authenticated, exercises the login branch
make_mock brew 'exit 0'

# a local git remote so the skills sync is exercised without network access
mkdir -p "$skills_repo/skills/cmux-mock" "$skills_repo/skills/cmux-other"
printf '# mock skill\n' > "$skills_repo/skills/cmux-mock/SKILL.md"
printf '# mock skill 2\n' > "$skills_repo/skills/cmux-other/SKILL.md"
git -C "$skills_repo" init -q
git -C "$skills_repo" add -A
git -C "$skills_repo" -c user.name=t -c user.email=t@t commit -qm mock

export PATH="$mock_bin:$PATH"
export AGENT_TASK_TEST_MODE=1
export CMUX_CONFIG_DIR="$config_dir"
export CMUX_SKILLS_REPO="$skills_repo"
export CMUX_SKILLS_REF=master
export CLAUDE_SKILLS_DIR="$root/claude-skills"
export CODEX_SKILLS_DIR="$root/codex-skills"

git -C "$skills_repo" branch -m master 2>/dev/null || true

# --------------------------------------------------------------- 1. fresh run
step "setup.sh on a clean machine"
"$repo_dir/setup.sh" > "$root/run1.log" 2>&1 || { cat "$root/run1.log"; fail "setup.sh exited non-zero"; }
grep -q "PASS: agent-task metadata" "$root/run1.log" || { cat "$root/run1.log"; fail "metadata suite did not pass"; }
grep -q "PASS: agent-task launcher" "$root/run1.log" || { cat "$root/run1.log"; fail "launcher suite did not pass"; }
good "completed, both suites passed"

step "scripts landed and are executable"
for f in bin/agent-task-launcher bin/agent-task-metadata schemas/agent-task-metadata.schema.json \
         tests/agent-task-launcher-test.sh tests/agent-task-metadata-test.sh; do
  [ -e "$config_dir/$f" ] || fail "missing $f"
done
[ -x "$config_dir/bin/agent-task-launcher" ] || fail "launcher is not executable"
good "bin, schemas, tests installed"

step "cmux.json wiring points at the installed launcher"
command -v jq >/dev/null 2>&1 || fail "jq is required to run this test"
jq -e '.actions."agent-task".type == "workspaceCommand"' "$config_dir/cmux.json" >/dev/null \
  || fail "agent-task action missing"
jq -e '.ui.newWorkspace.action == "agent-task"' "$config_dir/cmux.json" >/dev/null \
  || fail "newWorkspace action not claimed"
wired="$(jq -r '.commands[] | select(.name == "Agent Task Bootstrap")
  | .workspace.layout.pane.surfaces[0].command' "$config_dir/cmux.json")"
[ "$wired" = "$config_dir/bin/agent-task-launcher bootstrap" ] \
  || fail "launcher path is wrong: $wired"
good "wired to $wired"

step "cmux skills synced to both destinations"
[ -f "$root/claude-skills/cmux-mock/SKILL.md" ] || fail "claude skills not synced"
[ -f "$root/codex-skills/cmux-other/SKILL.md" ] || fail "codex skills not synced"
grep -q "pin this for the team: CMUX_SKILLS_REF=[0-9a-f]\{40\}" "$root/run1.log" \
  || fail "resolved skills SHA was not reported"
good "2 skills in both trees, SHA reported for pinning"

step "interactive Jira login is reached when acli is unauthenticated"
grep -q "Jira authentication" "$root/run1.log" || fail "Jira step missing"
grep -q "only manual step" "$root/run1.log" || fail "login branch not taken"
good "login branch entered"

# ------------------------------------------------------------- 2. second run
step "second run is idempotent"
cp "$config_dir/cmux.json" "$root/before.json"
"$repo_dir/setup.sh" > "$root/run2.log" 2>&1 || { cat "$root/run2.log"; fail "re-run exited non-zero"; }
grep -q "already wired — cmux.json untouched" "$root/run2.log" || fail "config was rewritten on re-run"
diff -q "$root/before.json" "$config_dir/cmux.json" >/dev/null || fail "cmux.json changed on re-run"
good "config untouched, no duplicate commands"
[ "$(jq '[.commands[] | select(.name == "Agent Task Bootstrap")] | length' "$config_dir/cmux.json")" = "1" ] \
  || fail "duplicate Agent Task Bootstrap command"
good "exactly one bootstrap command"

# ------------------------------------------------------------------ 3. --check
step "--check verifies without writing"
cp "$config_dir/cmux.json" "$root/before-check.json"
"$repo_dir/setup.sh" --check > "$root/run3.log" 2>&1 || { cat "$root/run3.log"; fail "--check exited non-zero"; }
diff -q "$root/before-check.json" "$config_dir/cmux.json" >/dev/null || fail "--check modified cmux.json"
grep -q "PASS: agent-task launcher" "$root/run3.log" || fail "--check did not run the suites"
good "no writes, suites ran"

# ----------------------------------------------------- 4. user settings kept
step "pre-existing user settings survive installation"
fresh="$root/config2"; mkdir -p "$fresh"
cat > "$fresh/cmux.json" <<'JSONC'
{
  // a comment, because cmux.json is JSONC
  "app": { "appearance": "light" },
  "keybindings": { "cmd+t": "newTab" },
  "ui": { "newWorkspace": { "action": "my-own-action" } }
}
JSONC
CMUX_CONFIG_DIR="$fresh" "$repo_dir/setup.sh" --skip-skills > "$root/run4.log" 2>&1 \
  || { cat "$root/run4.log"; fail "install on an existing config failed" ; }
jq -e '.app.appearance == "light" and .keybindings."cmd+t" == "newTab"' "$fresh/cmux.json" >/dev/null \
  || fail "user settings were lost"
jq -e '.ui.newWorkspace.action == "my-own-action"' "$fresh/cmux.json" >/dev/null \
  || fail "existing ⌘N binding was overwritten"
grep -q "left untouched" "$root/run4.log" \
  || fail "the preserved binding was not reported"
ls "$fresh"/cmux.json.*.bak >/dev/null 2>&1 || fail "no timestamped backup was made"
good "settings kept, binding preserved, backup written"

printf '\n\033[32mPASS: setup smoke test\033[0m (%s checks)\n' "$pass"
