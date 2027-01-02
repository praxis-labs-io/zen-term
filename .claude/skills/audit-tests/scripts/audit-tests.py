#!/usr/bin/env python3
"""Read-only audit of ZenTerm test diffs, SwiftLint baselines, and CI timings."""

import argparse
from collections import defaultdict
from datetime import datetime, timezone
import json
import os
import re
import subprocess


BOUNDARY_PATTERNS = [
    ("ForTesting", r"\b\w*ForTesting\b"),
    ("Process()", r"\bProcess\s*\("),
    ("MountedTab", r"\bMountedTab\b"),
    ("waitUntil", r"\bwaitUntil\b"),
    ("Thread/Task/usleep", r"\b(Thread\.sleep|usleep|Task\.sleep)\b"),
    ("RunLoop.run", r"RunLoop\.(current|main)\.run"),
    ("asyncAfter", r"\basyncAfter\s*\("),
    ("swiftlint:disable", r"swiftlint:disable"),
    ("NSWindow(", r"\bNSWindow\s*\("),
    ("shown window", r"\b(makeKeyAndOrderFront|orderFront|orderFrontRegardless|orderBack)\s*\("),
    ("layoutSubtreeIfNeeded", r"\blayoutSubtreeIfNeeded\s*\("),
    (".subviews", r"\.subviews\b"),
]

# Match at any depth: an audited range may predate apps/macos and cli, when both folders sat at the root.
SOURCES = ":(glob)**/Sources/**"
TESTS = ":(glob)**/Tests/**"

XCTEST_CASE_RE = re.compile(r"Test Case '-\[([^\s]+) ([^\]]+)\]' passed \(([0-9.]+) seconds\)")
SWIFT_SUITE_RE = re.compile(r"◇ Suite ([^\s]+) started\.")
SWIFT_TEST_RE = re.compile(r"✔ Test ([^\s]+).* passed after ([0-9.]+) seconds\.")
DATE_ONLY_RE = re.compile(r"^\d{4}-\d{2}-\d{2}$")
DOCS_SKIP_MARKER = "; skipping macOS tests."


def run_cmd(args, cwd=None, check=True):
    result = subprocess.run(args, cwd=cwd, capture_output=True, text=True)
    if check and result.returncode != 0:
        raise RuntimeError(f"command failed ({result.returncode}): {' '.join(args)}\n{result.stderr.strip()}")
    return result.stdout


def git_root(path):
    return run_cmd(["git", "rev-parse", "--show-toplevel"], cwd=path).strip()


def git_show_text(repo, ref, rel_path):
    result = subprocess.run(["git", "show", f"{ref}:{rel_path}"], cwd=repo, capture_output=True, text=True)
    return result.stdout if result.returncode == 0 else None


def resolve_since(repo, since, head):
    if not since:
        return run_cmd(["git", "rev-parse", "--short", f"{head}~25"], cwd=repo).strip()
    verified = subprocess.run(
        ["git", "rev-parse", "--verify", "--quiet", f"{since}^{{commit}}"], cwd=repo, capture_output=True, text=True
    )
    if verified.returncode == 0:
        return run_cmd(["git", "rev-parse", "--short", since], cwd=repo).strip()
    before_arg = f"{since}T00:00:00Z" if DATE_ONLY_RE.match(since) else since
    try:
        parsed = datetime.fromisoformat(before_arg.replace("Z", "+00:00"))
    except ValueError as err:
        raise RuntimeError(f"invalid --since '{since}': expected a git commit/ref or ISO date (YYYY-MM-DD)") from err
    if parsed.tzinfo is None:
        parsed = parsed.replace(tzinfo=timezone.utc)
    iso_before = parsed.astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    by_date = run_cmd(["git", "rev-list", "-n", "1", f"--before={iso_before}", head], cwd=repo).strip()
    if by_date:
        return run_cmd(["git", "rev-parse", "--short", by_date], cwd=repo).strip()
    raise RuntimeError(f"no commit found on {head} before '{since}'")


def find_unleaked_suites(text):
    """Return descriptions of Swift Testing suites or bare @Test files missing .leakChecked."""
    missing = []
    idx = 0
    found_suite = False
    while True:
        pos = text.find("@Suite", idx)
        if pos == -1:
            break
        after = pos + len("@Suite")
        if after < len(text) and (text[after].isalnum() or text[after] == "_"):
            idx = after
            continue
        found_suite = True
        line_no = text.count("\n", 0, pos) + 1
        if after < len(text) and text[after] == "(":
            depth = 0
            end = after
            while end < len(text):
                ch = text[end]
                if ch == "(":
                    depth += 1
                elif ch == ")":
                    depth -= 1
                    if depth == 0:
                        end += 1
                        break
                end += 1
            args = text[after:end]
            if not re.search(r"\.leakChecked\b", args):
                missing.append(f"line {line_no} ({args.strip()})")
            idx = end
        else:
            missing.append(f"line {line_no} (@Suite without arguments)")
            idx = after
    if not found_suite and re.search(r"(?<![\w`])@Test\b", text):
        missing.append("bare @Test without @Suite(.leakChecked)")
    return missing


def load_baseline_entries(repo, ref):
    out = {}
    files = run_cmd(["git", "ls-tree", "-r", "--name-only", ref, ".swiftlint/baseline"], cwd=repo).strip().splitlines()
    for rel in sorted(p for p in files if p.endswith(".json")):
        raw = git_show_text(repo, ref, rel)
        if raw is None:
            continue
        entries = [(item.get("file", ""), item.get("text", "")) for item in json.loads(raw)]
        out[os.path.basename(rel)] = entries
    return out


def audit_git(repo, since, head):
    commits = run_cmd(["git", "log", "--oneline", f"{since}..{head}"], cwd=repo).strip().splitlines()
    since_raw = run_cmd(["git", "show", "-s", "--format=%cI", since], cwd=repo).strip()
    since_iso = datetime.fromisoformat(since_raw).astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    head_short = run_cmd(["git", "rev-parse", "--short", head], cwd=repo).strip()

    print(f"=== Scope: {since}..{head_short} ({len(commits)} commits since {since_iso}) ===")
    for line in commits[:15]:
        print(f"  {line}")
    if len(commits) > 15:
        print(f"  ... and {len(commits) - 15} more")

    renames = {}
    for row in run_cmd(["git", "diff", "--name-status", "-M", f"{since}..{head}"], cwd=repo).strip().splitlines():
        parts = row.split("\t")
        if parts and parts[0].startswith("R") and len(parts) == 3:
            renames[parts[1]] = parts[2]

    print("\n=== SwiftLint baseline entry diff (since -> head) ===")
    base_bl = load_baseline_entries(repo, since)
    head_bl = load_baseline_entries(repo, head)
    any_bl_change = False
    for name in sorted(set(base_bl) | set(head_bl)):
        old_list = [(renames.get(f, f), t) for f, t in base_bl.get(name, [])]
        new_list = list(head_bl.get(name, []))
        old_counts = defaultdict(int)
        new_counts = defaultdict(int)
        for item in old_list:
            old_counts[item] += 1
        for item in new_list:
            new_counts[item] += 1
        added_entries = []
        removed_entries = []
        for item in sorted(set(old_counts) | set(new_counts)):
            diff = new_counts[item] - old_counts[item]
            if diff > 0:
                added_entries.extend([item] * diff)
            elif diff < 0:
                removed_entries.extend([item] * (-diff))
        if added_entries or removed_entries:
            any_bl_change = True
            print(f"  {name}: +{len(added_entries)} added, -{len(removed_entries)} removed (now {len(new_list)})")
            for fpath, text in added_entries[:10]:
                print(f"    + NEW EXEMPTION {fpath}: {text.strip()[:90]}")
    if not any_bl_change:
        print("  none")

    total_bl = sum(len(v) for v in head_bl.values())
    print(f"Total SwiftLint baseline entries at {head_short}: {total_bl}")

    for rel in ["bin/integration-test-counts.txt", "bin/oversized-types.txt"]:
        diff = run_cmd(["git", "diff", f"{since}..{head}", "--", rel], cwd=repo).strip()
        if diff:
            print(f"\n=== Diff: {rel} ===")
            print(diff)

    counts_raw = git_show_text(repo, head, "bin/integration-test-counts.txt")
    if counts_raw is not None:
        rows = [l.strip() for l in counts_raw.splitlines() if l.strip() and not l.startswith("#")]
        declared = sum(int(row.split()[0]) for row in rows)
        print(f"Integration count file at {head_short}: {declared} declared tests across {len(rows)} files")

    touched = run_cmd(["git", "diff", "--name-status", f"{since}..{head}", "--", TESTS], cwd=repo).strip().splitlines()
    added = []
    changed_swift = []
    deleted = []
    for row in touched:
        parts = row.split("\t")
        status = parts[0]
        rel = parts[-1]
        if status == "A":
            added.append(rel)
            if rel.endswith(".swift"):
                changed_swift.append(rel)
        elif status == "D":
            deleted.append(rel)
        elif rel.endswith(".swift"):
            changed_swift.append(rel)

    print(f"\n=== Test files changed: {len(touched)} touched, {len(added)} added, {len(deleted)} deleted ===")
    new_suite_names = set()
    for rel in added:
        text = git_show_text(repo, head, rel)
        if text is None:
            continue
        is_xctest = "XCTestCase" in text or "WindowTestCase" in text
        tests = len(re.findall(r"@Test\b|func test", text))
        missing = find_unleaked_suites(text) if rel.endswith(".swift") else []
        flag = f" [MISSING .leakChecked: {', '.join(missing)}]" if missing else ""
        print(f"  + {rel} ({len(text.splitlines())}L, ~{tests} tests, xctest={is_xctest}){flag}")
        if rel.endswith(".swift") and "Tests/IntegrationTests/" not in rel:
            new_suite_names.add(os.path.splitext(os.path.basename(rel))[0])

    modified_missing = []
    for rel in changed_swift:
        if rel in added:
            continue
        text = git_show_text(repo, head, rel)
        if text is None:
            continue
        missing = find_unleaked_suites(text)
        if missing:
            modified_missing.append((rel, missing))
    if modified_missing:
        print("\n=== Modified test files missing @Suite(.leakChecked) ===")
        for rel, missing in modified_missing:
            print(f"  {rel}: {', '.join(missing)}")

    print("\n=== Boundary pattern scan on added lines (Unit tests and Sources ForTesting) ===")
    unit_only_patterns = {"Process()", "MountedTab", "waitUntil", "NSWindow(", "layoutSubtreeIfNeeded", ".subviews"}
    diff_text = run_cmd(["git", "diff", "-U0", f"{since}..{head}", "--", SOURCES, TESTS], cwd=repo)
    unit_hits = {name: [] for name, _ in BOUNDARY_PATTERNS}
    integration_counts = defaultdict(int)
    cur_file = ""
    for line in diff_text.splitlines():
        if line.startswith("+++ b/"):
            cur_file = line[6:]
        elif line.startswith("+") and not line.startswith("+++"):
            body = line[1:]
            is_source = "Sources/" in cur_file
            is_integration = "Tests/IntegrationTests/" in cur_file
            for name, pat in BOUNDARY_PATTERNS:
                if is_source and name != "ForTesting":
                    continue
                if re.search(pat, body):
                    if is_integration and name in unit_only_patterns:
                        integration_counts[name] += 1
                    else:
                        unit_hits[name].append((cur_file, body.strip()[:115]))

    any_hit = False
    for name, _ in BOUNDARY_PATTERNS:
        items = unit_hits[name]
        if items:
            any_hit = True
            print(f"  [{name}] ({len(items)} added lines):")
            for path, snippet in items[:15]:
                print(f"    {path}: {snippet}")
            if len(items) > 15:
                print(f"    ... +{len(items) - 15} more")
    if not any_hit:
        print("  none")
    if integration_counts:
        summary = ", ".join(f"{k}={v}" for k, v in sorted(integration_counts.items()))
        print(f"  (IntegrationTests allowed counts: {summary})")

    return since_iso, new_suite_names


def parse_job_log(log_text, target_step):
    suite_totals = defaultdict(float)
    suite_counts = defaultdict(int)
    tests = []
    cur_suite = ""
    summaries = []
    is_docs_skip = DOCS_SKIP_MARKER in log_text
    for line in log_text.splitlines():
        parts = line.split("\t", 2)
        if len(parts) == 3:
            step = parts[1].strip()
            if step not in (target_step, "UNKNOWN STEP"):
                continue
            body = parts[2].strip()
        else:
            body = line.strip()
        if any(
            marker in body
            for marker in ("timed tests, longest", "summed test durations", "exceeds the", "tests over the ", "over the ")
        ) and ("limit" in body or "timed tests, longest" in body):
            summaries.append(body)
        match = XCTEST_CASE_RE.search(body)
        if match:
            suite, test_name, dur = match.group(1), match.group(2), float(match.group(3))
            suite_totals[suite] += dur
            suite_counts[suite] += 1
            tests.append((dur, f"{suite}.{test_name}"))
            continue
        match = SWIFT_SUITE_RE.search(body)
        if match:
            cur_suite = match.group(1)
            continue
        if "Test run with " in body:
            continue
        match = SWIFT_TEST_RE.search(body)
        if match:
            test_name, dur = match.group(1), float(match.group(2))
            suite = cur_suite or "SwiftTesting"
            suite_totals[suite] += dur
            suite_counts[suite] += 1
            tests.append((dur, f"{suite}.{test_name}"))
    return summaries, suite_totals, suite_counts, tests, is_docs_skip


def fetch_workflow_runs(repo_slug, since_iso, branch=None, max_pages=10):
    collected = []
    truncated = False
    for page in range(1, max_pages + 1):
        query = f"per_page=100&page={page}"
        if branch:
            query += f"&branch={branch}"
        raw = run_cmd(["gh", "api", f"repos/{repo_slug}/actions/workflows/ci.yml/runs?{query}"])
        batch = json.loads(raw).get("workflow_runs", [])
        if not batch:
            break
        reached_cutoff = False
        for run in batch:
            if run["created_at"] < since_iso:
                reached_cutoff = True
                break
            collected.append(run)
        if reached_cutoff or len(batch) < 100:
            break
        if page == max_pages:
            truncated = True
    return collected, truncated


def fetch_job_log(repo_slug, run_id, job_name):
    raw = run_cmd(["gh", "run", "view", str(run_id), "--repo", repo_slug, "--json", "jobs"])
    for job in json.loads(raw)["jobs"]:
        if job["name"] == job_name and job["status"] == "completed":
            jid = job["databaseId"]
            log = run_cmd(["gh", "run", "view", str(run_id), "--repo", repo_slug, "--job", str(jid), "--log"])
            return jid, job["conclusion"], log
    return None, None, None


def print_integration_median(repo, repo_slug):
    script = os.path.join(repo, "bin/check-integration-test-median")
    result = subprocess.run([script, "--repo", repo_slug], capture_output=True, text=True)
    print("\n=== Integration Tests median on main ===")
    print((result.stdout + result.stderr).rstrip())


def audit_ci(repo, repo_slug, since_iso, ci_runs, baseline_run, new_suite_names):
    in_window, truncated = fetch_workflow_runs(repo_slug, since_iso)
    flagged = [r for r in in_window if r.get("conclusion") == "failure" or r.get("run_attempt", 1) > 1]
    trunc_note = " (reached 10-page cap)" if truncated else ""

    print(f"\n=== CI runs since {since_iso}: {len(in_window)} total{trunc_note}, {len(flagged)} failed or retried ===")
    for run in flagged:
        rid = run["id"]
        att = run.get("run_attempt", 1)
        conc = run.get("conclusion") or run.get("status")
        ev = run.get("event", "")
        br = run.get("head_branch", "")
        title = (run.get("display_title") or "")[:70]
        print(f"  {rid} att={att} {conc} {ev} {br} | {title}")

    main_runs, _ = fetch_workflow_runs(repo_slug, since_iso, branch="main")
    main_completed = [
        r for r in main_runs if r.get("status") == "completed" and r.get("conclusion") in ("success", "failure")
    ]
    timing_pool = main_completed if main_completed else [
        r for r in in_window if r.get("status") == "completed" and r.get("conclusion") in ("success", "failure")
    ]
    pool_label = "main" if main_completed else "all branches (no completed main runs in window)"
    completed = timing_pool[:ci_runs]
    print(f"\n=== Recent {len(completed)} completed CI runs on {pool_label} (Unit and Integration budgets) ===")
    latest_unit = None
    latest_int = None
    earliest_unit = None
    for run in completed:
        rid = run["id"]
        conc = run.get("conclusion")
        title = (run.get("display_title") or "")[:58]
        print(f"  Run {rid} ({conc}) {title}")
        for tier in ("Unit Tests", "Integration Tests"):
            _, jconc, log = fetch_job_log(repo_slug, rid, tier)
            if not log:
                continue
            summaries, totals, counts, tests, is_docs_skip = parse_job_log(log, tier)
            if summaries:
                for line in summaries:
                    print(f"    {tier} ({jconc}): {line}")
            elif jconc == "success" and is_docs_skip:
                print(f"    {tier} ({jconc}): skipped (docs-only)")
            elif tests:
                print(f"    {tier} ({jconc}): {len(tests)} parsed tests (no summary line)")
            else:
                print(f"    {tier} ({jconc}): no test timings (failed or stopped before tests)")
            if tier == "Unit Tests" and jconc == "success" and tests:
                if latest_unit is None:
                    latest_unit = (rid, totals, counts, tests)
                earliest_unit = (rid, totals, counts, tests)
            if tier == "Integration Tests" and jconc == "success" and tests and latest_int is None:
                latest_int = (rid, totals, counts, tests)

    print_integration_median(repo, repo_slug)

    if baseline_run:
        _, b_conc, b_log = fetch_job_log(repo_slug, baseline_run, "Unit Tests")
        if b_log and b_conc == "success":
            _, b_totals, b_counts, b_tests, _ = parse_job_log(b_log, "Unit Tests")
            if b_tests:
                earliest_unit = (baseline_run, b_totals, b_counts, b_tests)
            else:
                print(
                    f"\nWARNING: requested --baseline-run {baseline_run} had no usable Unit Tests timings; omitting suite delta."
                )
                earliest_unit = None
        else:
            status_desc = b_conc or "not completed"
            print(
                f"\nWARNING: requested --baseline-run {baseline_run} Unit Tests job was {status_desc}; omitting suite delta."
            )
            earliest_unit = None

    if latest_unit:
        rid, totals, counts, _ = latest_unit
        print(f"\n=== Top 15 slowest Unit suites (run {rid}) ===")
        for suite, dur in sorted(totals.items(), key=lambda kv: -kv[1])[:15]:
            print(f"  {dur:6.3f}s ({counts[suite]:3d}t)  {suite}")

        if new_suite_names:
            matched = []
            for suite, dur in totals.items():
                short = suite.split(".")[-1]
                if short in new_suite_names:
                    matched.append((dur, counts[suite], suite))
            total_new = sum(d for d, _, _ in matched)
            total_tests = sum(c for _, c, _ in matched)
            print(f"\n=== Newly added unit suites on run {rid}: {total_new:.3f}s ({total_tests} tests) ===")
            for dur, cnt, suite in sorted(matched, key=lambda x: -x[0]):
                print(f"  {dur:6.3f}s ({cnt:2d}t)  {suite}")

        if earliest_unit and str(earliest_unit[0]) != str(rid):
            brid, b_totals, b_counts, _ = earliest_unit
            print(f"\n=== Biggest Unit suite deltas (run {rid} minus run {brid}) ===")
            all_suites = set(totals) | set(b_totals)
            deltas = [(totals.get(s, 0.0) - b_totals.get(s, 0.0), s) for s in all_suites]
            for delta, suite in sorted(deltas, key=lambda kv: -kv[0])[:12]:
                b_val = b_totals.get(suite, 0.0)
                c_val = totals.get(suite, 0.0)
                b_cnt = b_counts.get(suite, 0)
                c_cnt = counts.get(suite, 0)
                print(f"  {delta:+6.3f}s  ({b_val:5.3f}s -> {c_val:5.3f}s, {b_cnt}->{c_cnt}t)  {suite}")

    if latest_int:
        rid, totals, counts, _ = latest_int
        print(f"\n=== Top 10 slowest Integration suites (run {rid}) ===")
        for suite, dur in sorted(totals.items(), key=lambda kv: -kv[1])[:10]:
            print(f"  {dur:6.3f}s ({counts[suite]:2d}t)  {suite}")


def main():
    parser = argparse.ArgumentParser(description="Audit ZenTerm test hygiene, baselines, and CI timings.")
    parser.add_argument("--repo", default=".", help="Path inside the git repository.")
    parser.add_argument("--since", default=None, help="Base commit, ref, or date (e.g. 2026-12-24) before --head.")
    parser.add_argument("--head", default="origin/main", help="Target ref (default: origin/main).")
    parser.add_argument(
        "--ci",
        action=argparse.BooleanOptionalAction,
        default=False,
        help="Also query GitHub Actions CI runs via gh (pass --no-ci for local git-only audit).",
    )
    parser.add_argument("--ci-repo", default="praxis-labs-io/zen-term", help="GitHub owner/repo slug.")
    parser.add_argument("--ci-runs", type=int, default=6, help="Completed CI runs to summarize (default: 6).")
    parser.add_argument("--baseline-run", default=None, help="Specific earlier CI run ID for suite deltas.")
    args = parser.parse_args()

    repo = git_root(args.repo)
    since = resolve_since(repo, args.since, args.head)
    since_iso, new_suite_names = audit_git(repo, since, args.head)
    if args.ci:
        audit_ci(repo, args.ci_repo, since_iso, args.ci_runs, args.baseline_run, new_suite_names)


if __name__ == "__main__":
    main()
