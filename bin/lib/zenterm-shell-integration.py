#!/usr/bin/env python3
# Copies zen-term's ssh scripts into a staged ghostty resource tree and sources them from its integration.
# Ghostty's own ssh wrapper runs `$GHOSTTY_BIN_DIR/ghostty +ssh`, a binary this app does not ship.

import shutil
import sys
from pathlib import Path

# The anchor is the end of ghostty's ssh block at the v1.4.0 pin. The source line goes after it,
# which is after the user's rc has run.
INSERTIONS = [
    (
        Path("shell-integration/bash/ghostty.bash"),
        "ssh.bash",
        '"$GHOSTTY_BIN_DIR/ghostty" +ssh "${flags[@]}" -- "$@"\n  }\nfi\n',
        """
# zen-term's ssh wrapper. Ghostty's ssh features run a ghostty binary this app does not ship.
if [[ -r "${GHOSTTY_RESOURCES_DIR}/shell-integration/zenterm/ssh.bash" ]]; then
  builtin source "${GHOSTTY_RESOURCES_DIR}/shell-integration/zenterm/ssh.bash"
fi
""",
    ),
    (
        Path("shell-integration/zsh/ghostty-integration"),
        "ssh.zsh",
        '"$GHOSTTY_BIN_DIR/ghostty" +ssh $flags -- "$@"\n      }\n    fi\n',
        """
    # zen-term's ssh wrapper. Ghostty's ssh features run a ghostty binary this app does not ship.
    if [[ -r "${GHOSTTY_RESOURCES_DIR}/shell-integration/zenterm/ssh.zsh" ]]; then
      builtin source "${GHOSTTY_RESOURCES_DIR}/shell-integration/zenterm/ssh.zsh"
    fi
""",
    ),
    (
        Path("shell-integration/fish/vendor_conf.d/ghostty-shell-integration.fish"),
        "ssh.fish",
        '"$GHOSTTY_BIN_DIR/ghostty" +ssh $flags -- $argv\n        end\n    end\n',
        """
    # zen-term's ssh wrapper. Ghostty's ssh features run a ghostty binary this app does not ship.
    if test -r "$GHOSTTY_RESOURCES_DIR/shell-integration/zenterm/ssh.fish"
        source "$GHOSTTY_RESOURCES_DIR/shell-integration/zenterm/ssh.fish"
    end
""",
    ),
]


def install(ghostty: Path, scripts: Path) -> None:
    dest = ghostty / "shell-integration" / "zenterm"
    dest.mkdir(parents=True, exist_ok=True)
    for name in ("ssh.bash", "ssh.zsh", "ssh.fish"):
        src = scripts / name
        if not src.is_file():
            sys.exit(f"zenterm-shell-integration: missing {src}")
        shutil.copyfile(src, dest / name)
    for rel, name, anchor, block in INSERTIONS:
        path = ghostty / rel
        if not path.is_file():
            sys.exit(f"zenterm-shell-integration: missing {path}")
        text = path.read_text()
        needle = f"shell-integration/zenterm/{name}"
        if needle in text:
            continue
        found = text.count(anchor)
        if found != 1:
            sys.exit(f"zenterm-shell-integration: anchor count {found} in {path}")
        path.write_text(text.replace(anchor, anchor + block, 1))


def main() -> None:
    if len(sys.argv) != 3:
        sys.exit("usage: zenterm-shell-integration.py <ghostty-resources> <zenterm-scripts>")
    install(Path(sys.argv[1]), Path(sys.argv[2]))


if __name__ == "__main__":
    main()
