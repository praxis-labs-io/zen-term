#!/usr/bin/env python3
# Writes the SwiftLint child config holding serverkit_names_in_chrome: every public top-level ServerKit name off the allowlist is denied.
import glob
import json
import re
import sys

CHROME_ALLOWED = {
    "PaneLaunchScript",
    "ShellIntegrationLaunch",
    "MachineFacts",
    "SocketFlavor",
    "ServerIdentity",
    "ServerLabel",
    "TerminalAddress",
}

DECLARATION = re.compile(
    r"^(?:@\w+(?:\([^)]*\))?\s+)*public\s+(?:final\s+|indirect\s+)?"
    r"(?:struct|class|enum|protocol|actor|typealias|func|let|var)\s+(\w+)",
    re.MULTILINE,
)


def public_names(root):
    names = set()
    for path in glob.glob(f"{root}/Sources/ServerKit/**/*.swift", recursive=True):
        with open(path) as source:
            names.update(DECLARATION.findall(source.read()))
    return names


def main(root, out):
    denied = sorted(public_names(root) - CHROME_ALLOWED)
    regex = r"\b(" + "|".join(denied) + r")\b" if denied else "(?!)"
    rule = {
        "name": "ServerKit name in the chrome",
        "included": r"Sources/ZenTerm/.*\.swift",
        "regex": regex,
        "match_kinds": ["identifier", "typeidentifier"],
        "message": "The chrome takes from ServerKit only the pane launch types and a server's names, "
        "listed in bin/lib/serverkit_chrome_rule.py: it reaches the server through TerminalKit.",
        "severity": "error",
    }
    with open(out, "w") as config:
        json.dump({"custom_rules": {"serverkit_names_in_chrome": rule}}, config, indent=2)


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
