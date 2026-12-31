#!/bin/bash
# Claude Code UserPromptSubmit hook installed by `zen setup claude`: in a ZenTerm pane, add one line when the person types from another machine.

[ -n "$HC_TERMINAL_ID" ] || exit 0
command -v zen >/dev/null 2>&1 || exit 0
line=$(zen context --agent claude --prompt-hook 2>/dev/null) || exit 0
[ -n "$line" ] && printf '%s\n' "$line"
exit 0
