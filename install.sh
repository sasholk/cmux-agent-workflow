#!/usr/bin/env bash
# Install the cmux Agent Task workflow. Safe to re-run.
#
#   ./install.sh              install / update
#   ./install.sh --check      preflight + tests only, no writes
#   ./install.sh --force      rewrite cmux.json wiring even if present
#
# Override target with CMUX_CONFIG_DIR (used by CI and by --check).

set -euo pipefail

repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
config_dir="${CMUX_CONFIG_DIR:-$HOME/.config/cmux}"
config="$config_dir/cmux.json"
launcher="$config_dir/bin/agent-task-launcher"
check_only=0
force=0

for arg in "$@"; do
  case "$arg" in
    --check) check_only=1 ;;
    --force) force=1 ;;
    -h|--help) sed -n '2,9p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) printf 'unknown option: %s\n' "$arg" >&2; exit 2 ;;
  esac
done

ok()   { printf '  \033[32mok\033[0m    %s\n' "$*"; }
warn() { printf '  \033[33mwarn\033[0m  %s\n' "$*"; }
info() { printf '  info  %s\n' "$*"; }
die()  { printf '\033[31mERROR\033[0m %s\n' "$*" >&2; exit 1; }

printf '\n== preflight ==\n'

if [ "${AGENT_TASK_TEST_MODE:-0}" != "1" ] && [ "$(uname -s)" != "Darwin" ]; then
  die "macOS only — the launcher uses osascript dialogs for the Jira prompt"
fi

for tool in git jq python3; do
  command -v "$tool" >/dev/null 2>&1 || die "$tool is required (brew install $tool)"
done
ok "git, jq, python3"

if command -v cmux >/dev/null 2>&1; then
  ok "cmux $(cmux --version 2>/dev/null | head -n1)"
else
  die "cmux CLI not found. Install cmux (brew install --cask cmux), open it once, then enable the CLI from cmux settings."
fi

command -v lazygit >/dev/null 2>&1 && ok "lazygit" \
  || warn "lazygit missing — Git pane falls back to 'git status' + shell (brew install lazygit)"

command -v claude >/dev/null 2>&1 && ok "claude" \
  || warn "claude CLI missing — the Claude pane will fail (see claude.ai/download)"

command -v acli >/dev/null 2>&1 && ok "acli" \
  || warn "acli missing — Jira lookup unavailable. Install the Atlassian CLI, then: acli jira auth login"

command -v codex >/dev/null 2>&1 && ok "codex (model naming enabled)" \
  || info "codex missing — deterministic slug fallback is used instead. Fully supported."

if [ "$check_only" = "0" ]; then
  printf '\n== install files -> %s ==\n' "$config_dir"
  mkdir -p "$config_dir"/{bin,schemas,tests}
  install -m 755 "$repo_dir/bin/agent-task-launcher"  "$config_dir/bin/agent-task-launcher"
  install -m 755 "$repo_dir/bin/agent-task-metadata"  "$config_dir/bin/agent-task-metadata"
  install -m 644 "$repo_dir/schemas/agent-task-metadata.schema.json" "$config_dir/schemas/agent-task-metadata.schema.json"
  install -m 755 "$repo_dir/tests/agent-task-launcher-test.sh" "$config_dir/tests/agent-task-launcher-test.sh"
  install -m 755 "$repo_dir/tests/agent-task-metadata-test.sh" "$config_dir/tests/agent-task-metadata-test.sh"
  ok "bin, schemas, tests"

  printf '\n== wire cmux.json ==\n'
  if [ -f "$config" ]; then
    backup="$config.$(date +%Y%m%d-%H%M%S).bak"
    cp "$config" "$backup"
    ok "backup $(basename "$backup")"
    warn "cmux.json is rewritten as plain JSON — any comments you had are only in the backup"
  else
    info "no cmux.json yet — creating a minimal one"
  fi

  set +e
  merge_args=("$config" "$repo_dir/cmux.fragment.json" "$launcher")
  [ "$force" = "1" ] && merge_args+=(--force)
  python3 "$repo_dir/tools/apply-config.py" "${merge_args[@]}"
  merge_status=$?
  set -e
  case "$merge_status" in
    0) ok "agent-task wired to $launcher" ;;
    3) ok "already wired — cmux.json untouched" ;;
    *) die "config merge failed" ;;
  esac

  command -v cmux >/dev/null 2>&1 && cmux reload-config >/dev/null 2>&1 \
    && ok "cmux reload-config" || warn "cmux reload-config failed — restart cmux manually"
fi

printf '\n== syntax + tests ==\n'
bash -n "$config_dir/bin/agent-task-launcher"
bash -n "$config_dir/bin/agent-task-metadata"
ok "bash -n"

if [ -f "$config" ]; then
  CMUX_CONFIG_DIR="$config_dir" "$config_dir/tests/agent-task-metadata-test.sh"
  CMUX_CONFIG_DIR="$config_dir" "$config_dir/tests/agent-task-launcher-test.sh"
else
  warn "no cmux.json — skipping launcher test (it asserts the wiring)"
  CMUX_CONFIG_DIR="$config_dir" "$config_dir/tests/agent-task-metadata-test.sh"
fi

cat <<'NEXT'

== next ==
  1. acli jira auth login          (once, interactive — cannot be automated)
  2. cmux config doctor            (optional sanity check)
  3. In cmux press ⌘N, paste a Jira URL or key.

Optional env overrides (export in your shell profile):
  CMUX_AGENT_TASK_WORKTREES_DIR   worktree root      (default: <parent of repo>/.worktrees)
  CMUX_AGENT_TASK_BASE            base branch        (default: current branch of main checkout)
  CMUX_AGENT_TASK_DISABLE_MODEL=1 skip codex naming, always use the deterministic slug
NEXT
