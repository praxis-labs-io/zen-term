#!/usr/bin/env python3
"""Counts the tests that build a window in two copies of Tests, and fails when the second has more. bin/check-window-tests runs it."""
import re
import sys

from test_sources import sources as read_sources
from test_sources import test_count

BUILDS_WINDOW = re.compile(
    r"\b(NSWindow|NSPanel|HostWindow|WindowController)\(|\bwithBareWindow\b|\bclass \w+: *(NSWindow|NSPanel)\b"
)
CLASS = re.compile(r"\bclass (\w+)(?:: *(\w+))?")


def window_tests(tests_dir):
    """The tests in each file under tests_dir that builds a window, keyed by its path relative to tests_dir."""
    sources = read_sources(tests_dir)
    window_files = {name for name, text in sources.items() if BUILDS_WINDOW.search(text)}
    window_classes = {"WindowTestCase"}
    grew = True
    while grew:
        grew = False
        for name, text in sources.items():
            classes = CLASS.findall(text)
            if name not in window_files and any(parent in window_classes for _, parent in classes if parent):
                window_files.add(name)
                grew = True
            if name in window_files:
                declared = {child for child, _ in classes}
                grew = grew or not declared <= window_classes
                window_classes |= declared
    counts = {name: test_count(sources[name]) for name in window_files}
    return {name: count for name, count in counts.items() if count}


def main(base_dir, branch_dir, base_ref):
    before, now = window_tests(base_dir), window_tests(branch_dir)
    total_before, total_now = sum(before.values()), sum(now.values())
    if total_now == 0:
        print(f"✗ no window test found in {branch_dir}: the patterns in bin/lib/window_tests.py match nothing", file=sys.stderr)
        return 1
    if total_now <= total_before:
        print(f"  {total_now} window tests, {total_before} on the merge base")
        return 0
    print(
        f"✗ {total_now} tests build a window, up from {total_before} on the merge base with {base_ref}."
        " Test the logic below the window, or free another window test first. Files that gained window tests:",
        file=sys.stderr,
    )
    for name in sorted(now):
        if now[name] > before.get(name, 0):
            print(f"    Tests/{name}: {before.get(name, 0)} to {now[name]}", file=sys.stderr)
    return 1


if __name__ == "__main__":
    sys.exit(main(*sys.argv[1:4]))
