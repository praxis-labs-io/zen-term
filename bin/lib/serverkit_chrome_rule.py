#!/usr/bin/env python3
# Writes the SwiftLint child config holding serverkit_names_in_chrome: every public file-scope ServerKit type off the allowlist is denied.
import glob
import json
import os
import re
import sys

from repo_files import require

SERVER_KIT = "cli/Sources/ServerKit"
CHROME = "apps/macos/Sources/ZenTerm"

# ConfigFolder is where the config file is, which zen needs too: it reaches no server.
CHROME_ALLOWED = {
    "ConfigFolder",
    "PaneLaunchScript",
    "ShellIntegrationLaunch",
    "MachineFacts",
    "SocketFlavor",
    "ServerIdentity",
    "ServerLabel",
    "TerminalAddress",
}

TYPE_DECLARATION = re.compile(
    r"(?:@\w+(?:\([^)]*\))?\s+)*(?:\w+\s+)*?(?:public|open)\s+(?:\w+\s+)*?"
    r"(?:struct|class|enum|protocol|actor|typealias)\s+(\w+)"
)
STRING_OR_COMMENT = re.compile(r'"(?:\\.|[^"\\])*"|//.*')


# Only types: a free function's name such as decode would also ban the chrome's own members of that name.
def public_type_names(root):
    names = set()
    for path in glob.glob(f"{root}/{SERVER_KIT}/**/*.swift", recursive=True):
        depth = 0
        with open(path) as source:
            for line in source:
                if depth == 0 and (declared := TYPE_DECLARATION.match(line.strip())):
                    names.add(declared.group(1))
                code = STRING_OR_COMMENT.sub("", line)
                depth += code.count("{") - code.count("}")
    return names


def main(root, out):
    require(root, "bin/lib/serverkit_chrome_rule.py", [f"{SERVER_KIT}/*.swift", f"{CHROME}/*.swift"])
    denied = sorted(public_type_names(root) - CHROME_ALLOWED)
    if not denied:
        sys.exit(f"✗ bin/lib/serverkit_chrome_rule.py found no public type in {SERVER_KIT} to keep out of the chrome.")
    rule = {
        "name": "ServerKit name in the chrome",
        "included": CHROME + r"/.*\.swift",
        "regex": r"\b(" + "|".join(denied) + r")\b",
        "match_kinds": ["identifier", "typeidentifier"],
        "message": "The chrome takes from ServerKit only the pane launch types and a server's names, "
        "listed in bin/lib/serverkit_chrome_rule.py: it reaches the server through TerminalKit.",
        "severity": "error",
    }
    staged = f"{out}.{os.getpid()}"
    with open(staged, "w") as config:
        json.dump({"custom_rules": {"serverkit_names_in_chrome": rule}}, config, indent=2)
    os.replace(staged, out)


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
