#!/usr/bin/env python3
# Compares a SwiftLint run with the per-rule baselines in .swiftlint/baseline for bin/lint, and prunes or re-paths their entries. It never adds one.
import glob
import json
import os
import sys

BASELINES = ".swiftlint/baseline"


def rule_path(rule):
    return os.path.join(BASELINES, rule + ".json")


def rule_paths():
    for path in sorted(glob.glob(rule_path("*"))):
        yield os.path.basename(path)[: -len(".json")], path


def load(path):
    with open(path, encoding="utf-8") as handle:
        return json.load(handle)


def save(path, entries):
    if not entries:
        os.remove(path)
        return
    entries.sort(key=lambda entry: (entry["file"], entry["text"], entry.get("character", 0)))
    lines = [json.dumps(entry, ensure_ascii=False, separators=(",", ":")) for entry in entries]
    with open(path, "w", encoding="utf-8") as handle:
        handle.write("[\n" + ",\n".join(lines) + "\n]\n")


def relative(path, root):
    return os.path.relpath(os.path.abspath(path), root)


def covers(target, file):
    return target == "." or file == target or file.startswith(target + "/")


def key(rule, file, text, character):
    return (rule, file, text, character)


# Matches violations to entries by count per (rule, file, text, character), so repeats are paired one to one. Writes new_path (violations beyond their entries) and stale_path (entries beyond their violations, by position).
def compare(current_path, new_path, stale_path, root, targets):
    targets = [relative(target, root) for target in targets]
    prefix = root.rstrip("/") + "/"
    violations = {}
    for item in load(current_path):
        violation = item["violation"]
        where = violation["location"]
        file = where["file"][len(prefix) :] if where["file"].startswith(prefix) else where["file"]
        found = {"file": file, "line": where.get("line"), "character": where.get("character"), "reason": violation["reason"], "rule_id": violation["ruleIdentifier"]}
        violations.setdefault(key(found["rule_id"], file, item["text"], found["character"]), []).append(found)
    unmatched = []
    for rule, path in rule_paths():
        for position, entry in enumerate(load(path), start=1):
            if not any(covers(target, entry["file"]) for target in targets):
                continue
            remaining = violations.get(key(rule, entry["file"], entry["text"], entry.get("character")))
            if remaining:
                remaining.pop(0)
            else:
                unmatched.append({"rule_id": rule, "line": position})
    new = [found for group in violations.values() for found in group]
    new.sort(key=lambda found: (found["file"], found["line"] or 0, found["character"] or 0))
    for path, items in ((new_path, new), (stale_path, unmatched)):
        with open(path, "w", encoding="utf-8") as handle:
            json.dump(items, handle)


def stale_positions(stale_path):
    stale = {}
    for violation in load(stale_path):
        stale.setdefault(violation["rule_id"], set()).add(violation["line"])
    return stale


def report(new_path, stale_path, root):
    failed = False
    prefix = root.rstrip("/") + "/"
    for violation in load(new_path):
        file = violation["file"][len(prefix) :] if violation["file"].startswith(prefix) else violation["file"]
        place = ":".join(str(part) for part in (file, violation["line"], violation.get("character")) if part is not None)
        print(f"{place}: error: {violation['reason']} ({violation['rule_id']})", file=sys.stderr)
        failed = True
    stale = stale_positions(stale_path)
    for rule, positions in sorted(stale.items()):
        entries = load(rule_path(rule))
        for position in sorted(positions):
            entry = entries[position - 1]
            print(f"{entry['file']}: fixed, but still in {rule_path(rule)}: {entry['text']}", file=sys.stderr)
    if stale:
        print(f"✗ stale baseline entries: run `bin/lint --prune {' '.join(sorted(stale))}`", file=sys.stderr)
        failed = True
    sys.exit(1 if failed else 0)


def prune(stale_path, rules):
    stale = stale_positions(stale_path)
    for rule in rules:
        path = rule_path(rule)
        if not os.path.exists(path):
            sys.exit(f"✗ no baseline for {rule}: {path} does not exist")
        entries = load(path)
        kept = [entry for position, entry in enumerate(entries, start=1) if position not in stale.get(rule, set())]
        save(path, kept)
        state = "deleted, the rule holds with no exceptions" if not kept else f"{len(kept)} left"
        print(f"✓ {rule}: pruned {len(entries) - len(kept)} ({state})")


def move(root, old, new):
    old, new = relative(old, root), relative(new, root)
    os.chdir(root)
    moved = 0
    for _, path in rule_paths():
        entries = load(path)
        changed = 0
        for entry in entries:
            if covers(old, entry["file"]):
                entry["file"] = new + entry["file"][len(old) :]
                changed += 1
        if changed:
            save(path, entries)
            moved += changed
    print(f"✓ moved {moved} baseline entries from {old} to {new}")


def main():
    command, arguments = sys.argv[1], sys.argv[2:]
    if command == "compare":
        compare(arguments[0], arguments[1], arguments[2], arguments[3], arguments[4:])
    elif command == "report":
        report(*arguments)
    elif command == "prune":
        prune(arguments[0], arguments[1:])
    elif command == "move":
        move(*arguments)
    else:
        sys.exit(f"unknown command: {command}")


main()
