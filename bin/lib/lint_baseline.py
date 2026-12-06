#!/usr/bin/env python3
# Reads and rewrites the per-rule SwiftLint baselines in .swiftlint/baseline for bin/lint. It only ever removes or re-paths entries.
import glob
import json
import os
import sys

BASELINES = ".swiftlint/baseline"


def rule_path(rule):
    return os.path.join(BASELINES, rule + ".json")


def load(path):
    with open(path, encoding="utf-8") as handle:
        return json.load(handle)


def location(entry):
    return entry["violation"]["location"]


def position(entry):
    where = location(entry)
    return (where["file"], where["line"], where.get("character", 0))


def save(path, entries):
    if not entries:
        os.remove(path)
        return
    entries.sort(key=position)
    with open(path, "w", encoding="utf-8") as handle:
        json.dump(entries, handle, indent=1, sort_keys=True, ensure_ascii=False)
        handle.write("\n")


def committed():
    entries = []
    for path in sorted(glob.glob(rule_path("*"))):
        rule = os.path.basename(path)[: -len(".json")]
        for entry in load(path):
            found = entry["violation"]["ruleIdentifier"]
            if found != rule:
                sys.exit(f"✗ {path} holds a {found} entry: a baseline file holds its own rule only")
            entries.append(entry)
    return entries


def relative(path, root):
    return os.path.relpath(os.path.abspath(path), root)


def covers(target, file):
    return target == "." or file == target or file.startswith(target + "/")


def merge(out, root, targets):
    targets = [relative(target, root) for target in targets]
    entries = [entry for entry in committed() if any(covers(target, location(entry)["file"]) for target in targets)]
    with open(out, "w", encoding="utf-8") as handle:
        json.dump(entries, handle)


def stale_entries(report, root):
    prefix = root.rstrip("/") + "/"
    for violation in load(report):
        file = violation["file"]
        if file.startswith(prefix):
            file = file[len(prefix) :]
        yield violation["rule_id"], (file, violation["line"], violation.get("character") or 0)


def stale(report, root):
    rules = set()
    for rule, (file, line, _) in stale_entries(report, root):
        print(f"{file}:{line}: fixed, but still in {rule_path(rule)}", file=sys.stderr)
        rules.add(rule)
    if rules:
        print(f"✗ stale baseline entries: run `bin/lint --prune {' '.join(sorted(rules))}`", file=sys.stderr)
        sys.exit(1)


def prune(report, root, rules):
    gone = {}
    for rule, where in stale_entries(report, root):
        gone.setdefault(rule, set()).add(where)
    for rule in rules:
        path = rule_path(rule)
        if not os.path.exists(path):
            sys.exit(f"✗ no baseline for {rule}: {path} does not exist")
        entries = load(path)
        kept = [entry for entry in entries if position(entry) not in gone.get(rule, set())]
        save(path, kept)
        state = "deleted, the rule holds with no exceptions" if not kept else f"{len(kept)} left"
        print(f"✓ {rule}: pruned {len(entries) - len(kept)} ({state})")


def move(root, old, new):
    old, new = relative(old, root), relative(new, root)
    os.chdir(root)
    moved = 0
    for path in sorted(glob.glob(rule_path("*"))):
        entries = load(path)
        changed = 0
        for entry in entries:
            file = location(entry)["file"]
            if covers(old, file):
                location(entry)["file"] = new + file[len(old) :]
                changed += 1
        if changed:
            save(path, entries)
            moved += changed
    print(f"✓ moved {moved} baseline entries from {old} to {new}")


def main():
    command, arguments = sys.argv[1], sys.argv[2:]
    if command == "merge":
        merge(arguments[0], arguments[1], arguments[2:])
    elif command == "stale":
        stale(*arguments)
    elif command == "prune":
        prune(arguments[0], arguments[1], arguments[2:])
    elif command == "move":
        move(*arguments)
    else:
        sys.exit(f"unknown command: {command}")


main()
