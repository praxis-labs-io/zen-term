#!/usr/bin/env python3
# Claude Code PreToolUse hook on Edit and Write: refuses a new Linux rule file, or growth in a frozen one, as
# bin/check-rule-ownership would. It allows every edit it cannot decide, and CI decides those.
import json
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "bin", "lib"))
import rule_ownership as ownership  # noqa: E402

EDITING_TOOLS = {"Edit", "Write", "MultiEdit"}


def repo_root(path):
    folder = os.path.dirname(path)
    while folder != os.path.dirname(folder):
        if os.path.isfile(os.path.join(folder, ownership.OWNERSHIP)):
            return folder
        folder = os.path.dirname(folder)
    return None


def replaced(text, old, new, every):
    if not old or text.count(old) == 0 or (text.count(old) > 1 and not every):
        return None
    return text.replace(old, new) if every else text.replace(old, new, 1)


def edited_text(tool, change, current):
    if tool == "Write":
        return change.get("content")
    if current is None:
        return None
    edits = change.get("edits") if tool == "MultiEdit" else [change]
    text = current
    for edit in edits or []:
        text = replaced(text, edit.get("old_string"), edit.get("new_string", ""), edit.get("replace_all", False))
        if text is None:
            return None
    return text


def refusal(payload):
    tool, change = payload.get("tool_name"), payload.get("tool_input") or {}
    path = change.get("file_path")
    if tool not in EDITING_TOOLS or not isinstance(path, str) or not path.endswith(".rs"):
        return None
    path = os.path.realpath(os.path.join(payload.get("cwd") or os.getcwd(), path))
    root = repo_root(path)
    if root is None:
        return None
    relative = os.path.relpath(path, os.path.realpath(root))
    if not relative.startswith(ownership.LINUX_SOURCES + "/") or ownership.is_test_file(relative):
        return None
    current = ownership.read(root, relative) if os.path.isfile(path) else None
    after = edited_text(tool, change, current)
    if not isinstance(after, str):
        return None
    data = ownership.load_ownership(root)
    if relative not in ownership.listed_linux_files(data) and not ownership.has_ui_code(after):
        return ownership.unlisted_rule_file_message(relative)
    reasons = ownership.frozen_files(data).get(relative)
    if not reasons or current is None:
        return None
    base = ownership.merge_base(root, os.environ.get("RULE_OWNERSHIP_BASE_REF", "origin/main"))
    previous = ownership.base_text(root, base, relative) if base else None
    if previous is None:
        return None
    before, now = ownership.non_test_line_count(previous), ownership.non_test_line_count(after)
    if now > before and now > ownership.non_test_line_count(current):
        return ownership.growth_message(relative, reasons, before, now)
    return None


def main():
    try:
        message = refusal(json.load(sys.stdin))
    except Exception:
        return 0
    if message:
        print("Refused: " + message, file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
