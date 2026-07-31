#!/usr/bin/env bash
# Install everything the Agent Task workflow depends on, then hand over to install.sh.
# Safe to re-run: brew bundle is idempotent, skills are re-synced, hooks setup is retried.
#
#   ./bootstrap-deps.sh              full run
#   ./bootstrap-deps.sh --skip-brew  skip brew bundle (deps already present)
#   ./bootstrap-deps.sh --skip-skills
#
# Pin the cmux skills revision for the whole team:
#   CMUX_SKILLS_REF=<commit-sha> ./bootstrap-deps.sh

set -euo pipefail

repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
skills_repo="${CMUX_SKILLS_REPO:-https://github.com/manaflow-ai/cmux.git}"
skills_ref="${CMUX_SKILLS_REF:-main}"
claude_skills="${CLAUDE_SKILLS_DIR:-$HOME/.claude/skills}"
codex_skills="${CODEX_SKILLS_DIR:-$HOME/.codex/skills}"
skip_brew=0
skip_skills=0
install_args=()

for arg in "$@"; do
  case "$arg" in
    --skip-brew) skip_brew=1 ;;
    --skip-skills) skip_skills=1 ;;
    --check|--force) install_args+=("$arg") ;;   # forwarded to install.sh
    -h|--help) sed -n '2,10p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) printf 'unknown option: %s\n' "$arg" >&2; exit 2 ;;
  esac
done

ok()   { printf '  \033[32mok\033[0m    %s\n' "$*"; }
warn() { printf '  \033[33mwarn\033[0m  %s\n' "$*"; }
info() { printf '  info  %s\n' "$*"; }
die()  { printf '\033[31mERROR\033[0m %s\n' "$*" >&2; exit 1; }

if [ "${AGENT_TASK_TEST_MODE:-0}" != "1" ] && [ "$(uname -s)" != "Darwin" ]; then
  die "macOS only — the launcher uses osascript dialogs"
fi
[ "${AGENT_TASK_TEST_MODE:-0}" != "1" ] || skip_brew=1

# --------------------------------------------------------------- 1. brew deps
if [ "$skip_brew" = "0" ]; then
  printf '\n== 1/4 brew dependencies ==\n'
  command -v brew >/dev/null 2>&1 || die "Homebrew is required: https://brew.sh"
  brew bundle --file="$repo_dir/Brewfile"
  ok "Brewfile applied"
else
  info "skipping brew bundle"
fi

command -v claude >/dev/null 2>&1 && ok "claude present" \
  || warn "claude CLI missing — install it (https://claude.ai/download); the Claude pane needs it"
command -v codex >/dev/null 2>&1 && ok "codex present — model naming enabled" \
  || info "codex absent — deterministic slug fallback will be used (supported)"

# ------------------------------------------------------------- 2. cmux skills
if [ "$skip_skills" = "0" ]; then
  printf '\n== 2/4 cmux skills ==\n'
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/cmux-skills.XXXXXX")"
  trap 'rm -rf "$tmp"' EXIT
  git clone --quiet --depth 1 --branch "$skills_ref" "$skills_repo" "$tmp/cmux" 2>/dev/null \
    || git clone --quiet "$skills_repo" "$tmp/cmux"
  git -C "$tmp/cmux" checkout --quiet "$skills_ref" 2>/dev/null || true
  resolved="$(git -C "$tmp/cmux" rev-parse HEAD)"

  # bash 3.2 on stock macOS has no mapfile, so collect into a newline-delimited list
  found="$(find "$tmp/cmux/skills" -maxdepth 2 -name SKILL.md -print 2>/dev/null | sort)"
  [ -n "$found" ] || die "no skills found in $skills_repo@$skills_ref (layout changed?)"
  count=0

  for target in "$claude_skills" "$codex_skills"; do
    mkdir -p "$target"
    count=0
    while IFS= read -r manifest; do
      [ -n "$manifest" ] || continue
      skill_dir="$(dirname "$manifest")"
      rm -rf "$target/$(basename "$skill_dir")"
      cp -R "$skill_dir" "$target/"
      count=$((count + 1))
    done <<EOF
$found
EOF
  done
  ok "$count skills -> $claude_skills and $codex_skills"
  info "pin this for the team: CMUX_SKILLS_REF=$resolved"
  rm -rf "$tmp"; trap - EXIT
else
  info "skipping skills sync"
fi

# -------------------------------------------------------------- 3. cmux hooks
printf '\n== 3/4 cmux hooks ==\n'
if command -v cmux >/dev/null 2>&1; then
  if command -v codex >/dev/null 2>&1; then
    cmux hooks setup --agent codex >/dev/null 2>&1 \
      && ok "codex hooks" \
      || warn "cmux hooks setup --agent codex failed — run it from a terminal *inside* cmux"
  else
    info "codex absent — no hooks needed"
  fi
  info "Claude Code hooks are picked up by the cmux wrapper automatically"
else
  warn "cmux CLI not on PATH — open cmux once and enable the CLI, then re-run"
fi

# ------------------------------------------------------------ 4. jira + wire
printf '\n== 4/4 Jira auth ==\n'
if command -v acli >/dev/null 2>&1; then
  if acli jira auth status >/dev/null 2>&1; then
    ok "acli already authenticated"
  else
    warn "not authenticated. Run now (interactive, cannot be automated):"
    printf '        acli jira auth login\n'
  fi
else
  warn "acli missing — Jira lookup will not work"
fi

printf '\n== handing over to install.sh ==\n'
exec "$repo_dir/install.sh" ${install_args[@]+"${install_args[@]}"}
