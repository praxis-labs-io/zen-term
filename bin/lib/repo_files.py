#!/usr/bin/env python3
# Fails when a path that a check reads matches no file, so a renamed or empty folder does not pass as one with nothing wrong.
# Usage: bin/lib/repo_files.py <the check that reads them> <path or glob> ...
import fnmatch
import os
import subprocess
import sys


def repo_files(root):
    """Returns the files on disk that git tracks or would add, as paths from root."""
    listed = subprocess.run(
        ["git", "-C", root, "ls-files", "-z", "--cached", "--others", "--exclude-standard"],
        capture_output=True, text=True, check=True,
    ).stdout
    return sorted({path for path in listed.split("\0") if path and os.path.lexists(os.path.join(root, path))})


def matches(path, pattern):
    """Returns whether pattern is path, a folder that holds it, or a glob for it. A * also matches a slash."""
    return path == pattern or path.startswith(pattern.rstrip("/") + "/") or fnmatch.fnmatchcase(path, pattern)


def missing(files, reader, patterns):
    """Returns one message for each pattern that matches none of files. reader is the script that names them."""
    return [
        "{0} reads {1}, which matches no file. If it was renamed or moved, update {0}.".format(reader, pattern)
        for pattern in patterns
        if not any(matches(path, pattern) for path in files)
    ]


def require(root, reader, patterns):
    """Exits with a message for each pattern that matches no file under root."""
    problems = missing(repo_files(root), reader, patterns)
    if problems:
        sys.exit("\n".join("✗ " + problem for problem in problems))


if __name__ == "__main__":
    require(os.getcwd(), sys.argv[1], sys.argv[2:])
