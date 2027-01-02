#!/usr/bin/env python3
# Claude Code PreToolUse hook on Edit and Write: refuses a new Linux or iPhone rule file, or growth in a frozen one, as
# bin/check-rule-ownership would. It allows every edit it cannot decide, and CI decides those.
import json
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "bin", "lib"))
import rule_ownership as ownership  # noqa: E402

EDITING_TOOLS = {"Edit", "Write", "MultiEdit"}
CHECKED = {".rs": ownership.LINUX_SOURCES, ".swift": ownership.IOS_SOURCES, ".mjs": ownership.BRIDGE_SOURCES}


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
    sources = CHECKED.get(os.path.splitext(path)[1]) if isinstance(path, str) else None
    if tool not in EDITING_TOOLS or sources is None:
        return None
    path = os.path.realpath(os.path.join(payload.get("cwd") or os.getcwd(), path))
    root = repo_root(path)
    if root is None:
        return None
    relative = os.path.relpath(path, os.path.realpath(root))
    if not ownership.is_under(relative, sources) or ownership.is_test_file(relative):
        return None
    current = ownership.read(root, relative) if os.path.isfile(path) else None
    after = edited_text(tool, change, current)
    if not isinstance(after, str):
        return None
    data = ownership.load_ownership(root)
    draws = sources != ownership.BRIDGE_SOURCES
    if draws and relative not in ownership.listed_files(data) and not ownership.has_ui_code(relative, after):
        return ownership.unlisted_rule_file_message(relative)
    reasons = ownership.frozen_files(data).get(relative)
    if not reasons:
        return None
    base = ownership.merge_base(root, os.environ.get("RULE_OWNERSHIP_BASE_REF", "origin/main"))
    if base is None:
        return None
    before, now = ownership.base_lines(root, base, relative), ownership.non_test_line_count(relative, after)
    if now > before and (current is None or now > ownership.non_test_line_count(relative, current)):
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
