#!/bin/bash

set -euo pipefail

cmux_config_dir="${CMUX_CONFIG_DIR:-$HOME/.config/cmux}"
metadata="$cmux_config_dir/bin/agent-task-metadata"
jira_json='{"key":"CHW-167","fields":{"summary":"Fix chat paywall layout","issuetype":{"name":"Bug"}}}'

fail() {
  printf 'FAIL: %s\n' "$1" >&2
  exit 1
}

printf 'Test: parses Jira URL and builds deterministic fallback\n'
result="$(CMUX_AGENT_TASK_JIRA_JSON="$jira_json" CMUX_AGENT_TASK_DISABLE_MODEL=1 "$metadata" 'https://example.atlassian.net/browse/CHW-167')"
jq -e '.key == "CHW-167" and .summary == "Fix chat paywall layout" and .issueType == "Bug" and .branchType == "fix" and .slug == "CHW-167-fix-chat-paywall-layout" and .workspaceName == "CHW-167 · Fix chat paywall layout"' <<<"$result" >/dev/null || fail "unexpected fallback metadata"

printf 'Test: accepts a lowercase bare Jira key\n'
result="$(CMUX_AGENT_TASK_JIRA_JSON="$jira_json" CMUX_AGENT_TASK_DISABLE_MODEL=1 "$metadata" 'chw-167')"
jq -e '.key == "CHW-167"' <<<"$result" >/dev/null || fail "bare key was not normalized"

printf 'Test: accepts valid Luna output\n'
model_json='{"branchType":"feat","slug":"CHW-167-half-year-plan","workspaceName":"CHW-167 · Half-year plan"}'
result="$(CMUX_AGENT_TASK_JIRA_JSON="$jira_json" CMUX_AGENT_TASK_CODEX_OUTPUT="$model_json" "$metadata" CHW-167)"
jq -e '.branchType == "feat" and .slug == "CHW-167-half-year-plan" and .workspaceName == "CHW-167 · Half-year plan"' <<<"$result" >/dev/null || fail "valid model metadata was rejected"

printf 'Test: normalizes Luna workspace separator\n'
model_json='{"branchType":"feat","slug":"CHW-167-half-year-plan","workspaceName":"CHW-167 Half-year plan"}'
result="$(CMUX_AGENT_TASK_JIRA_JSON="$jira_json" CMUX_AGENT_TASK_CODEX_OUTPUT="$model_json" "$metadata" CHW-167)"
jq -e '.workspaceName == "CHW-167 · Half-year plan"' <<<"$result" >/dev/null || fail "workspace name was not normalized"

printf 'Test: rejects invalid Luna output and falls back\n'
invalid_model='{"branchType":"delete","slug":"unsafe","workspaceName":"Unsafe"}'
result="$(CMUX_AGENT_TASK_JIRA_JSON="$jira_json" CMUX_AGENT_TASK_CODEX_OUTPUT="$invalid_model" "$metadata" CHW-167)"
jq -e '.branchType == "fix" and .slug == "CHW-167-fix-chat-paywall-layout"' <<<"$result" >/dev/null || fail "invalid model metadata was accepted"

printf 'Test: rejects empty Luna output and falls back (jq -e exit-code portability)\n'
result="$(CMUX_AGENT_TASK_JIRA_JSON="$jira_json" CMUX_AGENT_TASK_CODEX_OUTPUT='   ' "$metadata" CHW-167)"
jq -e '.branchType == "fix" and .slug == "CHW-167-fix-chat-paywall-layout"' <<<"$result" >/dev/null || fail "empty model metadata was accepted"

printf 'Test: rejects invalid task input\n'
if CMUX_AGENT_TASK_JIRA_JSON="$jira_json" "$metadata" 'not-a-jira-task' >/dev/null 2>&1; then
  fail "invalid Jira input succeeded"
fi

printf 'PASS: agent-task metadata\n'
