#!/bin/bash
# Claude Code SessionStart hook installed by `zen setup claude`: in a ZenTerm pane on any machine, print what `zen context` says.

[ -n "$HC_TERMINAL_ID" ] || exit 0
command -v zen >/dev/null 2>&1 || exit 0
input=$(cat)
# A zen older than this hook has no --hook-input.
context=$(printf '%s' "$input" | zen context --agent claude --hook-input 2>/dev/null) ||
  context=$(printf '%s' "$input" | zen context --agent claude 2>/dev/null) || exit 0
printf '%s\n' "$context"
exit 0
