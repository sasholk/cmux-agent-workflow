#!/bin/bash

set -euo pipefail

cmux_config_dir="${CMUX_CONFIG_DIR:-$HOME/.config/cmux}"
launcher="$cmux_config_dir/bin/agent-task-launcher"
config="$cmux_config_dir/cmux.json"
test_root="$(mktemp -d)"
trap 'rm -rf "$test_root"' EXIT
metadata_json='{"key":"CHW-999","summary":"Launcher test","issueType":"Task","branchType":"feat","slug":"CHW-999-launcher-test","workspaceName":"CHW-999 · Launcher test"}'

repo="$test_root/project"
mock_bin="$test_root/bin"
cmux_log="$test_root/cmux.log"
claude_log="$test_root/claude.log"
mkdir -p "$repo"
mkdir -p "$mock_bin"
git -C "$repo" init -q
git -C "$repo" checkout -q -b develop
git -C "$repo" -c user.name=Test -c user.email=test@example.com commit --allow-empty -qm init

export TMPDIR="$test_root/state"
export CMUX_TEST_LOG="$cmux_log"
export CLAUDE_TEST_LOG="$claude_log"
mkdir -p "$TMPDIR"

cat > "$mock_bin/cmux" <<'MOCK'
#!/bin/bash
{
  printf 'CALL\n'
  for argument in "$@"; do
    printf 'ARG=%s\n' "$argument"
  done
} >> "$CMUX_TEST_LOG"
MOCK
chmod +x "$mock_bin/cmux"

cat > "$mock_bin/claude" <<'MOCK'
#!/bin/bash
for argument in "$@"; do
  printf 'ARG=%s\n' "$argument"
done > "$CLAUDE_TEST_LOG"
MOCK
chmod +x "$mock_bin/claude"
export PATH="$mock_bin:$PATH"

fail() {
  printf 'FAIL: %s\n' "$1" >&2
  exit 1
}

assert_file_contains() {
  local file="$1"
  local expected="$2"
  grep -Fq "$expected" "$file" || fail "$file does not contain: $expected"
}

printf 'Test: creates a dedicated worktree and a separate cmux workspace\n'
output="$({
  cd "$repo"
  CMUX_WORKSPACE_ID=test-create \
  CMUX_AGENT_TASK_NONINTERACTIVE=1 \
  CMUX_AGENT_TASK_INPUT='https://example.atlassian.net/browse/CHW-999' \
  CMUX_AGENT_TASK_METADATA_JSON="$metadata_json" \
  CMUX_AGENT_TASK_NO_EXEC=1 \
    "$launcher" bootstrap
})"

physical_test_root="$(cd "$test_root" && pwd -P)"
worktree="$physical_test_root/.worktrees/CHW-999-launcher-test"
test -d "$worktree" || fail "worktree was not created"
test "$(git -C "$worktree" branch --show-current)" = "feat/CHW-999-launcher-test" || fail "unexpected branch"
assert_file_contains "$cmux_log" "ARG=new-workspace"
assert_file_contains "$cmux_log" "ARG=--cwd"
assert_file_contains "$cmux_log" "ARG=$worktree"
assert_file_contains "$cmux_log" '"name":"Claude"'
assert_file_contains "$cmux_log" 'agent-task-launcher claude'
assert_file_contains "$cmux_log" "ARG=close-workspace"
assert_file_contains "$cmux_log" "ARG=test-create"

printf 'Test: opens an exact existing branch and worktree when confirmed\n'
: > "$cmux_log"
if ! {
  cd "$repo"
  CMUX_WORKSPACE_ID=test-reopen \
  CMUX_AGENT_TASK_NONINTERACTIVE=1 \
  CMUX_AGENT_TASK_INPUT=CHW-999 \
  CMUX_AGENT_TASK_METADATA_JSON="$metadata_json" \
  CMUX_AGENT_TASK_OPEN_EXISTING=1 \
  CMUX_AGENT_TASK_NO_EXEC=1 \
    "$launcher" bootstrap
}; then
  fail "exact existing worktree was not reopened"
fi
assert_file_contains "$cmux_log" "ARG=new-workspace"
assert_file_contains "$cmux_log" "ARG=$worktree"
assert_file_contains "$cmux_log" "ARG=close-workspace"
assert_file_contains "$cmux_log" "ARG=test-reopen"

printf 'Test: cancels reopening an existing worktree without mutation\n'
: > "$cmux_log"
if ! {
  cd "$repo"
  CMUX_WORKSPACE_ID=test-reopen-cancel \
  CMUX_AGENT_TASK_NONINTERACTIVE=1 \
  CMUX_AGENT_TASK_INPUT=CHW-999 \
  CMUX_AGENT_TASK_METADATA_JSON="$metadata_json" \
  CMUX_AGENT_TASK_OPEN_EXISTING=0 \
  CMUX_AGENT_TASK_NO_EXEC=1 \
    "$launcher" bootstrap
}; then
  fail "reopen cancellation returned an error"
fi
if grep -Fq "ARG=new-workspace" "$cmux_log"; then
  fail "reopen cancellation created a workspace"
fi
assert_file_contains "$cmux_log" "ARG=close-workspace"
assert_file_contains "$cmux_log" "ARG=test-reopen-cancel"

printf 'Test: rejects an unsafe branch-only collision and closes bootstrap\n'
unsafe_metadata='{"key":"CHW-998","summary":"Unsafe collision","issueType":"Task","branchType":"feat","slug":"CHW-998-unsafe-collision","workspaceName":"CHW-998 · Unsafe collision"}'
git -C "$repo" branch feat/CHW-998-unsafe-collision
: > "$cmux_log"
if {
  cd "$repo"
  CMUX_WORKSPACE_ID=test-unsafe-collision \
  CMUX_AGENT_TASK_NONINTERACTIVE=1 \
  CMUX_AGENT_TASK_INPUT=CHW-998 \
  CMUX_AGENT_TASK_METADATA_JSON="$unsafe_metadata" \
  CMUX_AGENT_TASK_NO_EXEC=1 \
    "$launcher" bootstrap
}; then
  fail "unsafe collision unexpectedly succeeded"
fi
assert_file_contains "$TMPDIR/cmux-worktree-test-unsafe-collision.state" "ERROR"
assert_file_contains "$cmux_log" "ARG=close-workspace"
assert_file_contains "$cmux_log" "ARG=test-unsafe-collision"

printf 'Test: final panes use their workspace cwd and Claude\n'
agent_output="$({
  cd "$worktree"
  CMUX_AGENT_TASK_NO_EXEC=1 "$launcher" claude
})"
run_output="$({
  cd "$worktree"
  CMUX_AGENT_TASK_NO_EXEC=1 "$launcher" run-current
})"
git_output="$({
  cd "$worktree"
  CMUX_AGENT_TASK_NO_EXEC=1 "$launcher" git-current
})"
printf '%s\n' "$agent_output" | grep -Fq "AGENT_CWD=$worktree" || fail "Claude pane used the wrong cwd"
printf '%s\n' "$agent_output" | grep -Fq "AGENT=claude" || fail "Claude was not selected"
printf '%s\n' "$run_output" | grep -Fq "RUN_CWD=$worktree" || fail "Run pane used the wrong cwd"
printf '%s\n' "$git_output" | grep -Fq "GIT_CWD=$worktree" || fail "Git pane used the wrong cwd"

printf 'Test: Claude starts with permission bypass\n'
: > "$claude_log"
(
  cd "$worktree"
  "$launcher" claude
)
assert_file_contains "$claude_log" "ARG=--dangerously-skip-permissions"

printf 'Test: cancellation does not create a branch or worktree\n'
if ! {
  cd "$repo"
  CMUX_WORKSPACE_ID=test-cancel \
  CMUX_AGENT_TASK_NONINTERACTIVE=1 \
  CMUX_AGENT_TASK_CANCEL=1 \
  CMUX_AGENT_TASK_NO_EXEC=1 \
    "$launcher" bootstrap
}; then
  fail "cancellation returned an error"
fi
git -C "$repo" show-ref --verify --quiet refs/heads/feat/CHW-998-cancel-test && fail "cancellation created a branch"
test ! -e "$physical_test_root/.worktrees/CHW-998-cancel-test" || fail "cancellation created a worktree"
assert_file_contains "$TMPDIR/cmux-worktree-test-cancel.state" "ERROR"

printf 'Test: cmux plus action launches a bootstrap workspace command\n'
grep -Fq '"type": "workspaceCommand"' "$config" || fail "agent-task is not a workspaceCommand"
grep -Fq '"commandName": "Agent Task Bootstrap"' "$config" || fail "bootstrap command is not wired"

printf 'PASS: agent-task launcher\n'
