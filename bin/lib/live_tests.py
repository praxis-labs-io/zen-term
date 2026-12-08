#!/usr/bin/env python3
"""Counts the tests that start a zen-server, a live ghostty surface or another process, read from Tests and Sources.
bin/check-live-tests fails a branch that raises a count, and bin/live-tests prints each file's counts."""
import json
import re
import sys
from collections import Counter
from pathlib import Path

from test_sources import Suite, sources
from window_tests import window_tests

KINDS = ("zen-server", "surface", "process")

PROCESS = re.compile(r"\bProcess\s*\(\s*\)")
LAUNCH = re.compile(r"\.(?:run|launch)\s*\(\s*\)")
EXECUTABLE = re.compile(r"executableURL\s*=\s*([^\n]*)")
SERVER_EXECUTABLE = re.compile(r"(?:\w+\.)*(?:endpoint|TestServerRoot)\.executable\b")
# The .testServer trait makes each test's root, and a test reads it as TestServerRoot.current.
SERVER_ROOT = re.compile(r"\bTestServerRoot\s*\(|\bTestServerRoot\.current\b|\bServerIdentity\.current\s*\(")

GHOSTTY_SURFACE = re.compile(r"\bGhosttySurface\s*\(")
FACTORY_SURFACE = re.compile(r"\bTerminalSurfaceFactory\.make\s*\(")
FACTORY_OVERRIDE = re.compile(r"\b(?:makeOverride\s*=|makeSurface\s*:)\s*(\{[^}]*\}?|[^\n,)]*)")
PANE_HOST = re.compile(r"\b(?:WindowController|TabController|PaneCanvasController|ToolFloatController|AppDelegate)\s*\(")
SURFACE_START = re.compile(r"\.(?:start|startExternal|reattach)\s*\(")

STAND_IN_ENDPOINT = re.compile(r"\bServerEndpoint\s*\(\s*executable\s*:\s*([\w.]*)")
STAND_IN_SERVER = re.compile(r"\bTerminalServer\s*\(\s*executable\s*:\s*([\w.]*)")
COPIES_THE_SERVER = re.compile(r"\.copyItem\s*\(\s*at\s*:\s*TestServerRoot\.executable\b")
# A test that answers MachineCommand from a stand-in runs no program through it, as makeOverride starts no surface.
RUNNER_STAND_IN = re.compile(r"\bMachineCommand\.runOverrideForTesting\s*=(?!\s*nil\b)")
# A window test opts out of WindowTestCase's stand-in with this call, and runs real git again.
REAL_RUNNER = re.compile(r"(?<!func )\buseRealGit\s*\(\s*\)")
RUNNER = "MachineCommand"
ENDPOINT_LAUNCH = re.compile(r"\.(?:connect|status|restart|stop|bundledVersion|statusReport)\s*\(")


def launches(text):
    """Which kind a `Process` that text runs itself is: "zen-server" on the server's executable, else "process"."""
    if not (PROCESS.search(text) and LAUNCH.search(text)):
        return None
    executable = EXECUTABLE.search(text)
    return "zen-server" if executable and SERVER_EXECUTABLE.search(executable.group(1)) else "process"


def fakes_surfaces(code):
    for value in FACTORY_OVERRIDE.findall(code):
        value = value.strip()
        if value and not re.match(r"(?:nil|original\w*)\b", value) and "GhosttySurface" not in value:
            return True
    return False


# The surface factory makes a GhosttySurface unless a test points it at a stand-in, and every pane host starts its panes.
def starts_surface(code):
    faked = fakes_surfaces(code)
    live = GHOSTTY_SURFACE.search(code) or (FACTORY_SURFACE.search(code) and not faked)
    return bool((live and SURFACE_START.search(code)) or (PANE_HOST.search(code) and not faked))


def spawning_bodies(app, stood_in=()):
    """The bodies in app that start a process: a `Process` of their own, or a call that binds to another such body.
    A type in stood_in starts none, because the test answers it."""
    bodies = [(owner, span) for (owner, _), spans in app.members.items() for span in spans if owner not in stood_in]
    spawning = {span[:2] for _, span in bodies if launches(text_of(app, span))}
    grew = True
    while grew:
        grew = False
        for owner, span in bodies:
            if span[:2] not in spawning and calls_into(app, app.references(span, text_of(app, span)), spawning, owner):
                spawning.add(span[:2])
                grew = True
    return spawning


def calls_into(app, references, spawning, owner=None):
    """Whether references call a body in spawning: by its type's name, or bare or through self inside owner."""
    for receiver, name, call, label in references:
        if not call or receiver == "?":
            continue
        if receiver in (None, "self", "Self"):
            if owner is None:
                continue
            receiver = owner
        elif receiver not in app.parents:
            continue
        if any(span[:2] in spawning for span in app.spans((receiver, name), label)):
            return True
    return False


def text_of(suite, span):
    return suite.code[span[0]][span[1] : span[2] + 1]


def classify(suite, app):
    """Each test's kinds, keyed by (file, type, test)."""
    spawning = {False: spawning_bodies(app), True: spawning_bodies(app, {RUNNER})}
    by_body, found = {False: {}, True: {}}, {}
    for file, owner, test in suite.tests:
        reached = suite.reach(file, owner, test)
        code = "\n".join(text for _, _, text in reached)
        stood_in = bool(RUNNER_STAND_IN.search(code)) and not REAL_RUNNER.search(code)
        kinds = set()
        for context, body, text in reached:
            if body not in by_body[stood_in]:
                by_body[stood_in][body] = body_kinds(suite, app, spawning[stood_in], context, body, text)
            kinds |= by_body[stood_in][body]
        if starts_surface(code):
            kinds.add("surface")
        if not kinds & {"zen-server", "process"} and launches(code):
            kinds.add(launches(code))
        if "stand-in" in kinds:
            kinds.discard("stand-in")
            if ENDPOINT_LAUNCH.search(code) or (STAND_IN_SERVER.search(code) and SURFACE_START.search(code)):
                kinds.add("process")
        found[(file, owner, test)] = kinds
    return found


# A ServerKit client on an executable other than the server or a copy of it launches that executable, a plain process.
def body_kinds(suite, app, spawning, context, body, text):
    kinds = set()
    launched = launches(text)
    if launched:
        kinds.add(launched)
    if SERVER_ROOT.search(text):
        kinds.add("zen-server")
    if calls_into(app, suite.references(body, text), spawning):
        kinds.add("process")
    copies_the_server = COPIES_THE_SERVER.search(text)
    if context != "TestServerRoot" and not copies_the_server and any(not SERVER_EXECUTABLE.match(e) for e in stand_ins(text)):
        kinds.add("stand-in")
    return kinds


def stand_ins(text):
    """The executable each ServerKit client in text is built on."""
    return [match.group(1) for pattern in (STAND_IN_ENDPOINT, STAND_IN_SERVER) for match in pattern.finditer(text)]


def counts(tests_dir, sources_dir):
    """Each kind's tests per file under tests_dir, keyed by kind, then by the file's path relative to tests_dir."""
    found = {kind: Counter() for kind in KINDS}
    for (file, _, _), kinds in classify(Suite(sources(tests_dir)), Suite(sources(sources_dir))).items():
        for kind in kinds:
            found[kind][file] += 1
    return found


FAILURE = (
    "✗ {kind} tests: {now}, up from {before} on the merge base with {base_ref}. A test that starts a live process is slow"
    " and flakes under load, so it is for the seam itself: test the logic below the process instead, or free another"
    " {kind} test first. Files that gained {kind} tests:"
)


def gate(base_tests, base_sources, branch_tests, branch_sources, base_ref):
    before, now = counts(base_tests, base_sources), counts(branch_tests, branch_sources)
    status = 0
    for kind in KINDS:
        total_before, total_now = sum(before[kind].values()), sum(now[kind].values())
        if total_now == 0:
            print(f"✗ no {kind} test found in {branch_tests}: the patterns in bin/lib/live_tests.py match nothing", file=sys.stderr)
            status = 1
        elif total_now <= total_before:
            print(f"  {total_now} {kind} tests, {total_before} on the merge base")
        else:
            print(FAILURE.format(kind=kind, now=total_now, before=total_before, base_ref=base_ref), file=sys.stderr)
            for file in sorted(now[kind]):
                if now[kind][file] > before[kind].get(file, 0):
                    print(f"    Tests/{file}: {before[kind].get(file, 0)} to {now[kind][file]}", file=sys.stderr)
            status = 1
    return status


def report(found, windows, title):
    """Prints each kind's files grouped by test target, with each file's count and whether it also builds a window."""
    print(title)
    for kind in KINDS:
        print(f"\n## {kind}: {sum(found[kind].values())} tests in {len(found[kind])} files")
        for target in sorted({file.split("/")[0] for file in found[kind]}):
            files = {file: n for file, n in found[kind].items() if file.split("/")[0] == target}
            print(f"\n### {target}: {sum(files.values())} tests\n")
            print("| File | Tests | Builds a window |")
            print("| --- | ---: | --- |")
            for file, n in sorted(files.items(), key=lambda item: (-item[1], item[0])):
                print(f"| {file.split('/', 1)[1]} | {n} | {'yes' if file in windows else 'no'} |")


def swift_testing_windows(events):
    """Each Swift Testing test's (start, end, fileID, name) from a serial run's event stream."""
    located, started, windows = {}, {}, []
    for line in Path(events).read_text(encoding="utf-8").splitlines():
        record = json.loads(line)
        payload = record["payload"]
        if record["kind"] == "test" and payload["kind"] == "function":
            located[payload["id"]] = (payload["sourceLocation"]["fileID"], payload["name"])
        elif record["kind"] == "event" and payload["kind"] in ("testStarted", "testEnded"):
            test_id, moment = payload.get("testID"), payload["instant"]["since1970"]
            if payload["kind"] == "testStarted":
                started[test_id] = moment
            elif test_id in located and test_id in started:
                windows.append((started.pop(test_id), moment, *located[test_id]))
    return windows


# A test's class name, or a Swift Testing fileID, that two files share cannot say which file ran.
def unambiguous(pairs):
    found = {}
    for key, file in pairs:
        found[key] = file if found.get(key, file) == file else None
    return found


def recorded(log, events, tests_dir):
    """Each kind's tests per file from a LiveTestRecorder log, and the launches that came after their test ended."""
    suite = Suite(sources(tests_dir))
    by_class = unambiguous(((owner, test), file) for file, owner, test in suite.tests)
    by_file_id = unambiguous((f"{Path(file).parts[0]}/{Path(file).name}", file) for file, _, _ in suite.tests)
    windows = swift_testing_windows(events)
    tests = {kind: {} for kind in KINDS}
    after = Counter()
    for line in Path(log).read_text(encoding="utf-8", errors="replace").splitlines():
        fields = line.split("\t")
        if len(fields) < 4:
            continue
        kind, moment, source, name, detail = fields[0], float(fields[1]), fields[2], fields[3], fields[4:]
        if kind == "process" and detail and Path(detail[0]).name == "zenterm-server":
            kind = "zen-server"
        file = None
        if source == "xctest":
            match = re.match(r"-\[(?:(\w+)\.)?(\w+) (\w+)\]", name)
            file = match and by_class.get((match.group(2), match.group(3)))
            if match and match.group(1) and file and not file.startswith(match.group(1) + "/"):
                file = None
        else:
            window = next((w for w in windows if w[0] <= moment <= w[1]), None)
            if window:
                file, name = by_file_id.get(window[2]), window[3]
            elif source == "after":
                after[(name, " ".join(detail[:4]))] += 1
        if file:
            tests[kind].setdefault(file, set()).add(name)
    return {kind: Counter({f: len(names) for f, names in files.items()}) for kind, files in tests.items()}, after


def main(arguments):
    mode = arguments[0]
    if mode == "gate":
        return gate(*arguments[1:6])
    tests_dir = arguments[1]
    windows = set(window_tests(tests_dir))
    if mode == "report":
        report(counts(tests_dir, arguments[2]), windows, "# Tests that start a live process, read from the code")
        return 0
    found, after = recorded(arguments[2], arguments[3], tests_dir)
    report(found, windows, "# Tests that started a live process in this run")
    print(f"\n## Launches after their test ended: {sum(after.values())}\n")
    for (test, command), n in sorted(after.items()):
        print(f"- {test}: {command} ({n})")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
