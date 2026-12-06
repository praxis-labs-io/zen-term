#!/usr/bin/env python3
# Expands the per-rule baselines in .swiftlint/baseline into SwiftLint's format for bin/lint, and prunes or re-paths their entries. It never adds one.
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


def identity(violation):
    where = violation["violation"]["location"]
    return (violation["violation"]["ruleIdentifier"], where["file"], violation["text"], where.get("character"))


# SwiftLint also matches on a rule's name and reason, so those come from the run's own violations; line holds the entry's position.
def expand(current_path, out, root, targets):
    targets = [relative(target, root) for target in targets]
    exact, by_rule = {}, {}
    for violation in load(current_path):
        exact[identity(violation)] = violation["violation"]
        by_rule.setdefault(violation["violation"]["ruleIdentifier"], violation["violation"])
    unmatched = {"ruleName": "", "reason": "", "ruleDescription": "", "severity": "error"}
    expanded = []
    for rule, path in rule_paths():
        for position, entry in enumerate(load(path), start=1):
            if not any(covers(target, entry["file"]) for target in targets):
                continue
            character = entry.get("character")
            found = exact.get((rule, entry["file"], entry["text"], character)) or by_rule.get(rule) or unmatched
            violation = dict(found, ruleIdentifier=rule, location={"file": entry["file"], "line": position})
            if character is not None:
                violation["location"]["character"] = character
            expanded.append({"text": entry["text"], "violation": violation})
    with open(out, "w", encoding="utf-8") as handle:
        json.dump(expanded, handle)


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
    if command == "expand":
        expand(arguments[0], arguments[1], arguments[2], arguments[3:])
    elif command == "report":
        report(*arguments)
    elif command == "prune":
        prune(arguments[0], arguments[1:])
    elif command == "move":
        move(*arguments)
    else:
        sys.exit(f"unknown command: {command}")


main()
