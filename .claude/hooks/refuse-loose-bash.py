#!/usr/bin/env python3
# Claude Code PreToolUse hook on Bash: refuses loose kills of ZenTerm, commits that skip hooks, a third rerun of a CI
# run with no ticket, pushes to a branch whose open pull request has auto-merge on, and Swift builds with no --jobs.
import json
import os
import re
import shlex
import subprocess
import sys

KILL_COMMANDS = {"pkill", "killall", "kill"}
PATTERN_COMMANDS = {"pkill", "killall", "pgrep", "pidof"}
WRAPPER_VALUE_OPTIONS = {
    "env": {"-u", "-C", "-S", "-P"},
    "sudo": {"-u", "-g", "-C", "-h", "-p", "-r", "-t", "-U", "-D", "-R"},
    "xargs": {"-I", "-n", "-P", "-L", "-s", "-d", "-E", "-a"},
    "command": set(), "builtin": set(), "exec": set(), "nohup": set(), "time": set(),
}
CONTROL_KEYWORDS = {"if", "then", "else", "elif", "do", "while", "until", "!", "{", "}", "fi", "done", "esac"}
SHELLS = {"bash", "sh", "zsh"}
ANCHORED_BINARY = re.compile(r"[^|]*\.build/[^|]*/ZenTerm\$")
LOOSE_PATTERN = re.compile(r"zenterm|zen-term|xctest|products/debug", re.IGNORECASE)
SHELL_COMMAND_FLAGS = re.compile(r"^-[A-Za-z]*c[A-Za-z]*$")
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
    "Refused: git commit --no-verify, git commit -n and -c core.hooksPath skip the pre-commit hook, which runs bin/lint.\n"
    "Run bin/lint --fix, fix what it still reports, and commit again."
)
RERUN_REFUSAL = (
    "Refused: this CI run was already rerun twice, or its attempt count could not be read. Send the failing test and "
    "its log line to your parent, who files a ticket, and skip the test with .disabled(\"ZEN-n: <line>\") in this PR.\n"
    "A rerun for a failure that already has a ticket names it: ZEN_FLAKE=ZEN-n gh run rerun <id> --failed"
)
MAX_ATTEMPTS = 3
GH_RERUN_OPTIONS_WITH_VALUE = {"-R", "--repo", "-j", "--job"}
PUSH_REFUSAL = (
    "Refused: this branch's pull request has auto-merge on, so the push would merge commits nobody read.\n"
    "Turn it off with gh pr merge --disable-auto, push, and tell your parent the PR needs reading again."
)
FLAKE_TICKET = re.compile(r"ZEN_FLAKE=ZEN-\d+")
JOBS_REFUSAL = (
    "Refused: a Swift build without --jobs starts one compiler per core, and several agents build on this Mac at once.\n"
    "Pass --jobs \"${SWIFT_BUILD_JOBS:-4}\", as bin/run and bin/red-proof do."
)
SWIFT_BUILDING_VERBS = {"build", "test", "run"}
SWIFT_NON_BUILDING_FLAGS = {"--help", "-h", "--version", "--skip-build"}
JOBS_FLAG = re.compile(r"^(-j\d*|--jobs(=.*)?)$")
GIT_PUSH_OPTIONS_WITH_VALUE = {"-C", "-c", "--git-dir", "--work-tree", "--namespace"}


def rerun_allowed(tokens, cwd):
    run, repo, index = None, [], 0
    while index < len(tokens):
        token = tokens[index]
        if token in GH_RERUN_OPTIONS_WITH_VALUE and index + 1 < len(tokens):
            if token in {"-R", "--repo"}:
                repo = ["--repo", tokens[index + 1]]
            index += 2
            continue
        if token.startswith("--repo="):
            repo = ["--repo", token.split("=", 1)[1]]
        elif not token.startswith("-") and run is None:
            run = token
        index += 1
    if run is None:
        return False
    try:
        result = subprocess.run(
            ["gh", "run", "view", run, *repo, "--json", "attempt", "--jq", ".attempt"],
            cwd=cwd, capture_output=True, text=True, timeout=10,
        )
    except (OSError, subprocess.TimeoutExpired):
        return False
    return result.returncode == 0 and result.stdout.strip().isdigit() and int(result.stdout) < MAX_ATTEMPTS


def auto_merge_on(cwd, branch):
    try:
        result = subprocess.run(
            ["gh", "pr", "view", *([branch] if branch else []), "--json", "state,autoMergeRequest", "--jq",
             '.state == "OPEN" and .autoMergeRequest != null'],
            cwd=cwd, capture_output=True, text=True, timeout=10,
        )
    except (OSError, subprocess.TimeoutExpired):
        return False
    return result.returncode == 0 and result.stdout.strip() == "true"


def git_subcommand(tokens, cwd):
    index = 0
    while index < len(tokens) and tokens[index].startswith("-"):
        if tokens[index] == "-C" and index + 1 < len(tokens):
            cwd = os.path.join(cwd or ".", os.path.expanduser(tokens[index + 1]))
        index += 2 if tokens[index] in GIT_PUSH_OPTIONS_WITH_VALUE else 1
    return (tokens[index] if index < len(tokens) else None), tokens[index + 1 :], cwd


def push_destinations(arguments):
    positional = [token for token in arguments if not token.startswith("-")]
    destinations = []
    for refspec in positional[1:]:
        destination = refspec.lstrip("+").split(":")[-1].removeprefix("refs/heads/")
        destinations.append(None if destination in ("", "HEAD") else destination)
    return destinations or [None]


def quote_state_after(text, state):
    index = 0
    while index < len(text):
        char = text[index]
        if state != "'" and char == "\\":
            index += 1
        elif state is None and char in "'\"":
            state = char
        elif state == char:
            state = None
        index += 1
    return state


def strip_heredoc_bodies(command, quoted_only=False):
    kept, delimiters, state = [], [], None
    for line in command.split("\n"):
        if delimiters:
            if line.strip() == delimiters[0]:
                delimiters.pop(0)
            continue
        kept.append(line)
        position = 0
        for opener in re.finditer(r"(?<!<)<<-?\s*(['\"]?)([A-Za-z_][A-Za-z0-9_]*)['\"]?", line):
            literal = bool(opener.group(1))
            unquoted = quote_state_after(line[position : opener.start()], state) is None
            if (literal and quoted_only) or (unquoted and not quoted_only):
                delimiters.append(opener.group(2))
            state = quote_state_after(line[position : opener.start()], state)
            position = opener.start()
        state = quote_state_after(line[position:], state)
    return "\n".join(kept)


def without_single_quoted_text(command):
    kept, state, index = [], None, 0
    while index < len(command):
        char = command[index]
        if state == "'":
            state = None if char == "'" else state
        elif char == "\\" and command[index + 1 : index + 2] in {"$", "`", '"', "'", "\\"}:
            index += 1
        elif char == "'" and state is None:
            state = "'"
        else:
            if char == '"':
                state = None if state == '"' else '"'
            kept.append(char)
        index += 1
    return "".join(kept)


def split_commands(command):
    command = strip_heredoc_bodies(command)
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
        if re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", token) or token in CONTROL_KEYWORDS:
            index += 1
        elif token in WRAPPER_VALUE_OPTIONS:
            valued = WRAPPER_VALUE_OPTIONS[token]
            index += 1
            while index < len(tokens) and tokens[index].startswith("-"):
                index += 2 if tokens[index] in valued else 1
        else:
            break
    return tokens[index:]


def unanchored_zenterm(tokens):
    return any(
        LOOSE_PATTERN.search(token) and not ANCHORED_BINARY.fullmatch(token)
        for token in tokens
        if not token.startswith("-")
    )


def skips_commit_hooks(tokens):
    index = 0
    hooks_path_overridden = False
    while index < len(tokens) and tokens[index].startswith("-"):
        if tokens[index] == "-c" and index + 1 < len(tokens):
            hooks_path_overridden |= tokens[index + 1].lower().startswith("core.hookspath")
        index += 2 if tokens[index] in GIT_OPTIONS_WITH_VALUE else 1
    if index >= len(tokens) or tokens[index] != "commit":
        return False
    if hooks_path_overridden:
        return True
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
            for position, letter in enumerate(token[1:], start=1):
                if letter == "n":
                    return True
                if letter in COMMIT_SHORT_OPTIONS_WITH_VALUE:
                    index += position == len(token) - 1
                    break
    return False


def builds_without_jobs(tokens):
    if len(tokens) < 2 or tokens[1] not in SWIFT_BUILDING_VERBS:
        return False
    return not any(JOBS_FLAG.match(token) or token in SWIFT_NON_BUILDING_FLAGS for token in tokens[2:])


def substitutions(token):
    return re.findall(r"\$\(([^()]*)\)", token) + re.findall(r"`([^`]*)`", token)


def collect_segments(command, depth=0):
    collected = []
    if depth < 3:
        for inner in substitutions(without_single_quoted_text(strip_heredoc_bodies(command, quoted_only=True))):
            collected.extend(collect_segments(inner, depth + 1))
    for raw in split_commands(command):
        tokens = strip_prefixes(raw)
        if not tokens:
            continue
        collected.append((tokens, raw, depth))
        if depth >= 3:
            continue
        name = tokens[0].rsplit("/", 1)[-1]
        if name in SHELLS:
            for position, token in enumerate(tokens[1:-1], start=1):
                if SHELL_COMMAND_FLAGS.match(token):
                    collected.extend(collect_segments(tokens[position + 1], depth + 1))
        elif name == "eval":
            collected.extend(collect_segments(" ".join(tokens[1:]), depth + 1))
        elif name == "zen" and "--" in tokens:
            wrapped = tokens[tokens.index("--") + 1 :]
            inner = wrapped[0] if len(wrapped) == 1 else shlex.join(wrapped)
            collected.extend(collect_segments(inner, depth + 1))
    return collected


def refusal(command, cwd=None):
    segments = collect_segments(command)
    names = [tokens[0].rsplit("/", 1)[-1] for tokens, _, _ in segments]
    kills = any(name in KILL_COMMANDS for name in names)
    for name, (tokens, raw, depth) in zip(names, segments):
        if name == "cd" and len(tokens) > 1 and depth == 0:
            cwd = os.path.join(cwd or ".", os.path.expanduser(tokens[1]))
        if kills and name in PATTERN_COMMANDS and unanchored_zenterm(tokens[1:]):
            return KILL_REFUSAL
        if name == "swift" and builds_without_jobs(tokens):
            return JOBS_REFUSAL
        if name == "git" and skips_commit_hooks(tokens[1:]):
            return COMMIT_REFUSAL
        if name == "gh" and tokens[1:3] == ["run", "rerun"]:
            ticketed = any(FLAKE_TICKET.fullmatch(token) for token in raw[: len(raw) - len(tokens)])
            if not ticketed and not rerun_allowed(tokens[3:], cwd):
                return RERUN_REFUSAL
        if name == "git":
            subcommand, arguments, git_cwd = git_subcommand(tokens[1:], cwd)
            if subcommand == "push" and any(auto_merge_on(git_cwd, branch) for branch in push_destinations(arguments)):
                return PUSH_REFUSAL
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
        message = refusal(command, payload.get("cwd"))
    except ValueError:
        return 0
    if message:
        print(message, file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
