#!/usr/bin/env bash
# The single entrypoint. Installs everything, wires cmux, authenticates Jira, verifies.
#
#   ./setup.sh                  full setup
#   ./setup.sh --check          verify an existing install, write nothing
#   ./setup.sh --skip-brew      dependencies already installed another way
#   ./setup.sh --skip-skills    do not sync cmux skills
#   ./setup.sh --no-jira        skip the interactive Jira login
#   ./setup.sh --force          rewrite the cmux.json wiring even if present
#
# Safe to re-run. Every step is idempotent; nothing is deleted or overwritten without a backup.
#
# AGENT_TASK_TEST_MODE=1 is used by tests/setup-smoke-test.sh only: it relaxes the macOS
# check and skips brew so the whole flow can be rehearsed against mock binaries.

set -euo pipefail

repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
test_mode="${AGENT_TASK_TEST_MODE:-0}"
check_only=0
no_jira=0
deps_args=()
install_args=()

for arg in "$@"; do
  case "$arg" in
    --check)       check_only=1; install_args+=(--check) ;;
    --skip-brew)   deps_args+=(--skip-brew) ;;
    --skip-skills) deps_args+=(--skip-skills) ;;
    --no-jira)     no_jira=1 ;;
    --force)       install_args+=(--force) ;;
    -h|--help)     sed -n '2,12p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) printf 'unknown option: %s\n' "$arg" >&2; exit 2 ;;
  esac
done

bold() { printf '\n\033[1m%s\033[0m\n' "$*"; }
ok()   { printf '  \033[32mok\033[0m    %s\n' "$*"; }
warn() { printf '  \033[33mwarn\033[0m  %s\n' "$*"; }
die()  { printf '\n\033[31mSETUP FAILED\033[0m %s\n' "$*" >&2; exit 1; }

if [ "$test_mode" != "1" ] && [ "$(uname -s)" != "Darwin" ]; then
  die "macOS only — the Jira prompt and collision dialogs use osascript."
fi

bold "cmux Agent Task — setup"
printf '  repo   %s\n' "$repo_dir"
printf '  target %s\n' "${CMUX_CONFIG_DIR:-$HOME/.config/cmux}"

# ------------------------------------------------------------------ verify only
if [ "$check_only" = "1" ]; then
  "$repo_dir/install.sh" --check
  bold "check complete"
  exit 0
fi

# ------------------------------------------------------- dependencies + wiring
# bootstrap-deps.sh ends by exec'ing install.sh, so this single call covers
# brew, cmux skills, hooks, file install, cmux.json merge, and both test suites.
"$repo_dir/bootstrap-deps.sh" "${deps_args[@]}" "${install_args[@]+"${install_args[@]}"}"

# ---------------------------------------------------------------- Jira login
bold "Jira authentication"
if [ "$no_jira" = "1" ]; then
  warn "skipped (--no-jira). Run 'acli jira auth login' before the first task."
elif ! command -v acli >/dev/null 2>&1; then
  warn "acli is not installed — Jira lookup will not work."
elif acli jira auth status >/dev/null 2>&1; then
  ok "already authenticated"
else
  printf '  Opening the interactive Atlassian login. This is the only manual step.\n\n'
  if [ "$test_mode" = "1" ]; then
    ok "test mode — login skipped"
  elif acli jira auth login; then
    ok "authenticated"
  else
    warn "login did not complete. Re-run: acli jira auth login"
  fi
fi

bold "done"
cat <<'NEXT'
  Press ⌘N in cmux and paste a Jira URL or key.

  Re-run ./setup.sh any time to update or repair — it is idempotent.
  ./setup.sh --check verifies an install without writing anything.
  Something broke? See TROUBLESHOOTING.md, or ask Claude Code inside this repo.
NEXT
