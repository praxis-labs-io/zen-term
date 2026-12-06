#!/usr/bin/env python3
# Claude Code PreToolUse hook on Bash: refuses loose kills of ZenTerm and commits that skip hooks.
import json
import re
import shlex
import sys

KILL_COMMANDS = {"pkill", "killall", "kill"}
PATTERN_COMMANDS = {"pkill", "killall", "pgrep", "pidof"}
WRAPPERS = {"env", "command", "builtin", "exec", "nohup", "time", "sudo", "xargs"}
SHELLS = {"bash", "sh", "zsh"}
ANCHORED_BINARY = re.compile(r"\.build/.*/ZenTerm\$$")
COMMIT_OPTIONS_WITH_VALUE = {
    "-m", "-F", "-C", "-c", "-t", "--message", "--file", "--author", "--date",
    "--reuse-message", "--reedit-message", "--template", "--cleanup", "--trailer",
    "--pathspec-from-file", "--fixup", "--squash",
}
COMMIT_SHORT_OPTIONS_WITH_VALUE = set("mFCctSu")
GIT_OPTIONS_WITH_VALUE = {"-C", "-c", "--git-dir", "--work-tree", "--namespace"}

KILL_REFUSAL = (
    "Refused: a kill by pattern on ZenTerm also matches ZenTermTests.xctest and kills test runs in other worktrees.\n"
    "Stop a dev build with `zt-drive.sh quit`, or find it by its exact binary: "
    "pgrep -f '\\.build/.*/ZenTerm$'\n"
    "Check that matched one process, then kill that pid."
)
COMMIT_REFUSAL = (
    "Refused: git commit --no-verify and git commit -n skip the pre-commit hook, which runs bin/lint.\n"
    "Run bin/lint --fix, fix what it still reports, and commit again."
)


def split_commands(command):
    lexer = shlex.shlex(command, posix=True, punctuation_chars=";&|()<>`\n")
    lexer.whitespace = " \t\r"
    lexer.whitespace_split = True
    commands, current = [], []
    for token in lexer:
        if token and all(char in ";&|()`\n" for char in token):
            if current:
                commands.append(current)
            current = []
        elif token and all(char in "<>" for char in token):
            continue
        else:
            current.append(token)
    if current:
        commands.append(current)
    return commands


def strip_prefixes(tokens):
    index = 0
    while index < len(tokens):
        token = tokens[index]
        if re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", token) or token in WRAPPERS:
            index += 1
        else:
            break
    return tokens[index:]


def unanchored_zenterm(tokens):
    return any(
        "zenterm" in token.lower() and not ANCHORED_BINARY.search(token)
        for token in tokens
        if not token.startswith("-")
    )


def skips_commit_hooks(tokens):
    index = 0
    while index < len(tokens) and tokens[index] != "commit":
        index += 2 if tokens[index] in GIT_OPTIONS_WITH_VALUE else 1
    index += 1
    while index < len(tokens):
        token = tokens[index]
        index += 1
        if token == "--":
            return False
        if token in COMMIT_OPTIONS_WITH_VALUE:
            index += 1
        elif token.startswith("--"):
            if len(token) > 4 and "--no-verify".startswith(token):
                return True
        elif token.startswith("-") and len(token) > 1:
            for letter in token[1:]:
                if letter == "n":
                    return True
                if letter in COMMIT_SHORT_OPTIONS_WITH_VALUE:
                    break
    return False


def refusal(command, depth=0):
    segments = [strip_prefixes(tokens) for tokens in split_commands(command)]
    segments = [tokens for tokens in segments if tokens]
    names = [tokens[0].rsplit("/", 1)[-1] for tokens in segments]
    kills = any(name in KILL_COMMANDS for name in names)
    for name, tokens in zip(names, segments):
        if kills and name in PATTERN_COMMANDS and unanchored_zenterm(tokens[1:]):
            return KILL_REFUSAL
        if name == "git" and skips_commit_hooks(tokens[1:]):
            return COMMIT_REFUSAL
        if name in SHELLS and depth < 3 and "-c" in tokens[1:]:
            inner = tokens[tokens.index("-c") + 1 :][:1]
            found = refusal(inner[0], depth + 1) if inner else None
            if found:
                return found
    return None


def main():
    try:
        payload = json.load(sys.stdin)
    except ValueError:
        return 0
    if payload.get("tool_name") != "Bash":
        return 0
    command = (payload.get("tool_input") or {}).get("command")
    if not isinstance(command, str):
        return 0
    try:
        message = refusal(command)
    except ValueError:
        return 0
    if message:
        print(message, file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
