#!/usr/bin/env python3
# Checks core/ownership.json: every shared rule has one home in zenterm-core, and no app or the bridge grows its own copy.
# bin/check-rule-ownership runs it, and .claude/hooks/refuse-rule-copy.py uses its functions on one edit.
import difflib
import json
import os
import re
import subprocess
import sys

import repo_files

OWNERSHIP = "core/ownership.json"
LINUX_SOURCES = "apps/linux/crates/zenterm-linux/src"
IOS_SOURCES = "apps/ios/ZenTerm"
BRIDGE_SOURCES = "bridge"
MAC_SOURCES = ("apps/macos/Sources/", "cli/Sources/")
CORE_SOURCES = "core/crates/zenterm-core/src"
CORE_LIB = CORE_SOURCES + "/lib.rs"
READ_SOURCES = (LINUX_SOURCES + "/*.rs", IOS_SOURCES + "/*.swift", BRIDGE_SOURCES + "/*.mjs") + tuple(
    top + "*.swift" for top in MAC_SOURCES
)
STATES = {"pending", "moved"}

# glib and gio are an event loop, files and D-Bus, which rule code uses too. prelude only brings trait methods in.
NON_UI_SEGMENTS = {"glib", "gio", "prelude", "self", "*"}
UI_CRATES = {"gtk", "gtk4", "gdk", "gdk4", "gsk", "gsk4", "pango", "graphene", "cairo", "adw", "libadwaita", "webkit6"}
UI_TYPES = {"GhosttyWidget"}
UI_LIBRARIES = UI_CRATES | {
    "gtk4-sys", "gdk4-sys", "gsk4-sys", "glib", "glib-sys", "gio", "gio-sys", "gobject-sys", "pango-sys",
    "cairo-rs", "cairo-sys-rs", "graphene-rs", "libadwaita-sys", "webkit6-sys", "relm4", "iced", "egui", "eframe",
    "winit", "tao", "wry", "slint", "druid", "fltk", "cocoa", "objc2-app-kit", "zenterm-ghostty",
}

# An import alone never makes a view, and UIKit is only ever imported.
SWIFT_UI = re.compile(
    r"\b(?:(?:[A-Z]\w*)?(?:View|Modifier|Style|Scene|Layout|Shape|Color|Gradient|Font|Image|Animation|Transition|Gesture"
    r"|Effect)|GraphicsContext|CGContext|UI(?!Kit\b)[A-Z]\w+)\b"
)

# An extension does not count: the Mac may extend the type the core exports under the old name.
SWIFT_DECLARATION = r"\b(?:class|struct|enum|protocol|actor|typealias|func|var|let)\s+{name}\b"
RUST_DECLARATION = r"\b(?:fn|struct|enum|trait|type|const|static|union)\s+{name}\b"
JS_DECLARATION = r"\b(?:function|class|const|let|var)\s+{name}\b"


class OwnershipError(Exception):
    pass


LITERAL_OR_COMMENT = re.compile(
    r"//[^\n]*"
    r"|/\*[\s\S]*?\*/"
    r'|"""[\s\S]*?"""'
    r'|\b[bc]?r(#*)"[\s\S]*?"\1'
    r'|"(?:\\[\s\S]|[^"\\])*"'
    r"|'(?:\\[^']{1,10}|[^'\\\n])'"
)


# JavaScript's strings stay: a quote in one of its regexes would open a string that hides the lines after it.
JS_COMMENT = re.compile(r"^[ \t]*(?://[^\n]*|/\*[\s\S]*?\*/)", re.MULTILINE)


def blank_comments_and_strings(text, pattern=LITERAL_OR_COMMENT):
    """Returns text with comments and string and character literals replaced by spaces, keeping every newline."""
    return pattern.sub(lambda found: re.sub(r"[^\n]", " ", found.group(0)), text)


def test_item_end(code, start):
    """Returns where the Rust item that starts at start ends: its `;` or `,`, the `}` closing its body, or the bracket
    that closes what holds it."""
    depth, angle, body = 0, 0, False
    for index in range(start, len(code)):
        char = code[index]
        if not body and char == "<":
            angle += 1
        elif not body and char == ">" and angle and code[index - 1] not in "-=":
            angle -= 1
        elif char in "([{":
            body = body or (char == "{" and depth == 0 and angle == 0)
            depth += 1
        elif char in ")]}":
            depth -= 1
            if depth < 0:
                return index - 1
            if depth == 0 and char == "}" and body:
                return index
        elif char in ";," and depth == 0 and angle == 0:
            return index
    return len(code) - 1


def test_line_mask(code):
    """Marks each line of comment-free Rust code that belongs to a #[cfg(test)] or #[test] item."""
    mask = [False] * (code.count("\n") + 1)
    for found in re.finditer(r"#\[(?:cfg\(test\)|test)\]", code):
        end = test_item_end(code, found.end())
        for line in range(code.count("\n", 0, found.start()), code.count("\n", 0, end) + 1):
            mask[line] = True
    return mask


def non_test_code(text):
    """Returns the comment-free Rust code outside test items."""
    code = blank_comments_and_strings(text)
    mask = test_line_mask(code)
    lines = code.split("\n")
    if lines and lines[-1] == "" and text.endswith("\n"):
        lines, mask = lines[:-1], mask[: len(lines) - 1]
    return "\n".join(line for line, test in zip(lines, mask) if not test)


def code_in(path, text):
    """Returns a source file's code without its comments and Rust test items, and without its strings except JavaScript's."""
    if path.endswith(".rs"):
        return non_test_code(text)
    return blank_comments_and_strings(text, JS_COMMENT if path.endswith(".mjs") else LITERAL_OR_COMMENT)


def non_test_line_count(path, text):
    return sum(1 for line in code_in(path, text).split("\n") if line.strip())


def is_test_file(path):
    name = os.path.basename(path)
    return name == "tests.rs" or name.endswith(("_tests.rs", ".test.mjs")) or "/tests/" in "/" + path


def use_leaves(tree, prefix=()):
    tree = tree.strip()
    if not tree:
        return []
    depth, start, parts = 0, 0, []
    for index, char in enumerate(tree):
        if char == "{":
            depth += 1
        elif char == "}":
            depth -= 1
        elif char == "," and depth == 0:
            parts.append(tree[start:index])
            start = index + 1
    parts.append(tree[start:])
    if len(parts) > 1:
        return [leaf for part in parts for leaf in use_leaves(part, prefix)]
    brace = tree.find("{")
    if brace >= 0:
        head = [segment for segment in tree[:brace].split("::") if segment.strip()]
        return use_leaves(tree[brace + 1 : tree.rfind("}")], prefix + tuple(s.strip() for s in head))
    alias = None
    if " as " in tree:
        tree, alias = (piece.strip() for piece in tree.split(" as ", 1))
    path = prefix + tuple(segment.strip() for segment in tree.split("::"))
    return [(path, alias)]


def ui_names(code):
    """Returns the toolkit crate roots and toolkit item names a file's use declarations bring in."""
    roots, items = set(UI_CRATES), set()
    for statement in re.finditer(r"\buse\s+([^;]+);", code):
        for path, alias in use_leaves(statement.group(1)):
            path = tuple(segment for segment in path if segment not in ("crate", "::"))
            if not path or path[0] not in UI_CRATES:
                continue
            if any(segment in NON_UI_SEGMENTS for segment in path[1:]) and path[-1] != "self":
                continue
            if len(path) > 1 and path[1] in NON_UI_SEGMENTS:
                continue
            name = alias or (path[-2] if path[-1] == "self" else path[-1])
            (roots if len(path) == 1 or path[-1] == "self" else items).add(name)
            if len(path) > 1 and path[-1] != "self" and path[1] in ("gdk", "gsk", "pango", "graphene"):
                roots.add(path[1])
    return roots, items


def ui_references(text):
    """Counts the places a file's non-test code outside use declarations names a widget toolkit item.

    A use declaration counts for nothing, so an import alone never makes a file a view. glib, gio and prelude names
    do not count, because rule code reaches for them too.
    """
    code = non_test_code(text)
    roots, items = ui_names(code)
    body = re.sub(r"\buse\s+[^;]+;", " ", code)
    count = 0
    for root in roots:
        for found in re.finditer(r"(?<![\w:])" + re.escape(root) + r"::(\w+)", body):
            count += found.group(1) not in NON_UI_SEGMENTS
    for name in items | UI_TYPES:
        count += len(re.findall(r"(?<![\w:])" + re.escape(name) + r"\b", body))
    return count


def has_ui_code(path, text):
    """Returns whether a Linux or iPhone file's code names something the app draws with."""
    if path.endswith(".swift"):
        return SWIFT_UI.search(code_in(path, text)) is not None
    return ui_references(text) > 0


def load_ownership(root):
    path = os.path.join(root, OWNERSHIP)
    try:
        with open(path, encoding="utf-8") as handle:
            data = json.load(handle)
    except (OSError, ValueError) as error:
        raise OwnershipError("{} cannot be read: {}".format(OWNERSHIP, error))
    for key in ("rows", "platform", "mixed"):
        if key not in data:
            raise OwnershipError("{} has no {}".format(OWNERSHIP, key))
    return data


def frozen_files(data):
    """Maps each file that may not grow to why: the tickets it waits on, the rules it copies, or that it mixes views and
    rules."""
    frozen = {}
    for row in data["rows"]:
        if row.get("state") == "pending":
            for path in row.get("linux", {}):
                ticket = row.get("ticket") or "a ticket not yet written"
                frozen.setdefault(path, []).append(
                    "waits on {} to move its rules into core module {}".format(ticket, row.get("core"))
                )
            for path in {**row.get("bridge", {}), **row.get("ios", {})}:
                frozen.setdefault(path, []).append(
                    "copies a rule of core module {} ({})".format(row.get("core"), row.get("rule"))
                )
    for path, reason in data["mixed"].items():
        frozen.setdefault(path, []).append("mixes views and rules: " + reason)
    return frozen


def listed_files(data):
    """Returns the app files that may hold no UI code: platform code, mixed files and files waiting on a move."""
    listed = set(data["platform"]) | set(data["mixed"])
    for row in data["rows"]:
        if row.get("state") == "pending":
            listed |= set(row.get("linux", {})) | set(row.get("ios", {}))
    return listed


def read(root, path):
    with open(os.path.join(root, path), encoding="utf-8", errors="replace") as handle:
        return handle.read()


def git(root, *arguments):
    result = subprocess.run(["git", "-C", root, *arguments], capture_output=True, text=True)
    return result.stdout if result.returncode == 0 else None


def merge_base(root, base_ref):
    found = git(root, "merge-base", "HEAD", base_ref)
    return found.strip() if found else None


def base_text(root, base, path):
    return git(root, "show", "{}:{}".format(base, path))


RENAME_SIMILARITY = 0.5


def renames_since(root, base):
    """Maps each tracked file renamed since the merge base to the name it had there."""
    listed = (git(root, "diff", "-M", "--name-status", "--diff-filter=R", base) or "").splitlines()
    return {now: before for _, before, now in (line.split("\t") for line in listed)}


def renamed_from(root, base, path):
    """Returns the merge-base name of a file renamed since then, staged by git mv or only moved on disk."""
    renamed = renames_since(root, base)
    if path in renamed:
        return renamed[path]
    if not os.path.isfile(os.path.join(root, path)):
        return None
    now = read(root, path).splitlines()
    best, best_ratio = None, RENAME_SIMILARITY
    for gone in (git(root, "diff", "--name-only", "--diff-filter=D", base) or "").splitlines():
        if os.path.splitext(gone)[1] != os.path.splitext(path)[1]:
            continue
        ratio = difflib.SequenceMatcher(None, (base_text(root, base, gone) or "").splitlines(), now).ratio()
        if ratio >= best_ratio:
            best, best_ratio = gone, ratio
    return best


def base_lines(root, base, path):
    """Counts a file's non-test lines on the merge base, under the name it had there: 0 for a file new since then."""
    previous = base_text(root, base, path)
    if previous is None:
        old = renamed_from(root, base, path)
        previous = base_text(root, base, old) if old else None
    return non_test_line_count(path, previous) if previous is not None else 0


def changed_since(root, base):
    """Returns the files added or renamed since the merge base, committed or not."""
    added = git(root, "diff", "-M", "--name-only", "--diff-filter=AR", base) or ""
    untracked = git(root, "ls-files", "--others", "--exclude-standard") or ""
    return set(added.splitlines()) | set(untracked.splitlines())


def is_under(path, top):
    return path.startswith(top + "/")


def unlisted_rule_file_message(path):
    if is_under(path, IOS_SOURCES):
        return (
            "{path} holds no UI code and is not in {own}. The bridge decides and the iPhone app draws, so a rule belongs "
            "in {bridge}/, where the next phone app has it too. Code that only the phone needs, such as the keychain or "
            "the shape of what the bridge sends, goes under platform with its reason."
        ).format(path=path, own=OWNERSHIP, bridge=BRIDGE_SOURCES)
    return (
        "{path} holds no UI code and is not in {own}. A shared rule belongs in zenterm-core ({core}), ported from "
        "the Mac's Swift, and the Linux view calls it: look for the rule's row in {own} first. Code that only Linux "
        "needs, such as a socket or a D-Bus call, goes under platform with its reason."
    ).format(path=path, own=OWNERSHIP, core=CORE_SOURCES)


def growth_message(path, reasons, before, now):
    if is_under(path, BRIDGE_SOURCES):
        moves = "what copies no shared rule into another file"
    elif is_under(path, IOS_SOURCES):
        moves = "a view into a view file or a rule into {}/".format(BRIDGE_SOURCES)
    else:
        moves = "a view into a view file or a rule into zenterm-core ({})".format(CORE_SOURCES)
    return (
        "{path} grew from {before} lines of non-test code on its merge base to {now}, and it may not grow: it {why}. Move code "
        "out of it first, {moves}, then make the change."
    ).format(path=path, before=before, now=now, why="; it ".join(reasons), moves=moves)


def declared(name, code, pattern):
    return re.search(pattern.format(name=re.escape(name)), code) is not None


def source_files(root, top, extension):
    found = []
    for folder, _, files in os.walk(os.path.join(root, top)):
        found += [os.path.relpath(os.path.join(folder, f), root) for f in files if f.endswith(extension)]
    return sorted(found)


def core_modules(root):
    code = non_test_code(read(root, CORE_LIB))
    return set(re.findall(r"^\s*(?:pub(?:\([^)]*\))?\s+)?mod\s+(\w+)\s*;", code, re.MULTILINE))


def dependency_names(toml_text):
    names, table = [], None
    for raw in toml_text.split("\n"):
        line = raw.split("#", 1)[0].strip()
        header = re.match(r"^\[+([^\]]+)\]+$", line)
        if header:
            table = header.group(1).replace('"', "").replace("'", "")
            dotted = re.match(r"^(?:.*\.)?(?:dependencies|dev-dependencies|build-dependencies)\.([\w-]+)$", table)
            if dotted:
                names.append(dotted.group(1))
            continue
        if table is None or not re.search(r"(?:^|\.)(?:dependencies|dev-dependencies|build-dependencies)$", table):
            renamed = re.match(r'^package\s*=\s*"([\w-]+)"', line)
            if renamed and table and re.search(r"dependencies\.[\w-]+$", table):
                names.append(renamed.group(1))
            continue
        key = re.match(r"^([\w-]+)\s*=", line)
        if key:
            names.append(key.group(1))
            renamed = re.search(r'\bpackage\s*=\s*"([\w-]+)"', line)
            if renamed:
                names.append(renamed.group(1))
    return names


def check_core_dependencies(root):
    problems = []
    manifests = ["core/Cargo.toml"] + sorted(
        os.path.join("core/crates", crate, "Cargo.toml") for crate in os.listdir(os.path.join(root, "core/crates"))
        if os.path.isfile(os.path.join(root, "core/crates", crate, "Cargo.toml"))
    )
    for manifest in manifests:
        if not os.path.isfile(os.path.join(root, manifest)):
            continue
        for name in dependency_names(read(root, manifest)):
            if name in UI_LIBRARIES:
                problems.append(
                    "{} depends on {}, a UI library. zenterm-core holds rules only: each app draws its own views, "
                    "so the dependency goes in the app's crate.".format(manifest, name)
                )
    lock = os.path.join(root, "core/Cargo.lock")
    if os.path.isfile(lock):
        for name in sorted(set(re.findall(r'^name = "([\w-]+)"', read(root, "core/Cargo.lock"), re.MULTILINE))):
            if name in UI_LIBRARIES:
                problems.append(
                    "core/Cargo.lock holds {}, a UI library, so a core crate depends on it through another crate. "
                    "zenterm-core holds rules only: drop the crate that brings it in.".format(name)
                )
    return problems


SIDES = (
    ("mac", SWIFT_DECLARATION, MAC_SOURCES, ".swift"),
    ("linux", RUST_DECLARATION, LINUX_SOURCES + "/", ".rs"),
    ("ios", SWIFT_DECLARATION, IOS_SOURCES + "/", ".swift"),
    ("bridge", JS_DECLARATION, BRIDGE_SOURCES + "/", ".mjs"),
)


class Sources:
    """Reads source files once, with comments, strings and Rust test items blanked."""

    def __init__(self, root, base):
        self.root, self.base, self.raw, self.blanked = root, base, {}, {}
        self.new = sorted(changed_since(root, base))
        self.renamed = renames_since(root, base)

    def text(self, path):
        if path not in self.raw:
            self.raw[path] = read(self.root, path)
        return self.raw[path]

    def code(self, path):
        if path not in self.blanked:
            self.blanked[path] = code_in(path, self.text(path))
        return self.blanked[path]

    def only_moved(self, path, name, pattern, listed):
        """Returns whether a renamed file already declared name on the merge base, and was not the row's listed file."""
        before = self.renamed.get(path)
        if before is None or before == listed:
            return False
        return declared(name, code_in(before, base_text(self.root, self.base, before) or ""), pattern)

    def declaring(self, name, pattern, path, top, extension):
        """Returns the files that declare name: path, and any file under top where it is new since the merge base."""
        candidates = [path] + [f for f in self.new if f.startswith(top) and f.endswith(extension) and f != path]
        return [
            f for f in candidates
            if os.path.isfile(os.path.join(self.root, f)) and not is_test_file(f)
            and name in self.text(f) and declared(name, self.code(f), pattern)
            and (f == path or not self.only_moved(f, name, pattern, path))
        ]


def check_side(sources, ticket, module, state, path, names, pattern, top, extension):
    exists = os.path.isfile(os.path.join(sources.root, path))
    if state == "pending" and not exists:
        return ["{} lists {}, which does not exist. If it was renamed or moved, update the row in {}."
                .format(ticket, path, OWNERSHIP)]
    if not names:
        return ["{} lists {} with no declaration, so its move could not be checked. Name the types and functions in it "
                "that must be gone once the rule moves.".format(ticket, path)]
    problems = []
    for name in names:
        holders = sources.declaring(name, pattern, path, top, extension)
        if state == "moved":
            problems += [
                "{} is moved to zenterm-core module {}, but {} still declares {}. Delete the old copy and call the "
                "core's rule; a caller that stays keeps another name.".format(ticket, module, holder, name)
                for holder in holders
            ]
        elif path not in holders:
            problems.append("{} names {} in {}, which no longer declares it. If it was renamed or moved, update the "
                            "row in {}.".format(ticket, name, path, OWNERSHIP))
    return problems


def check_rows(root, data, base):
    problems = []
    modules = core_modules(root)
    seen_modules = set()
    sources = Sources(root, base)
    for row in data["rows"]:
        ticket, state, module = row.get("ticket") or "the unticketed row", row.get("state"), row.get("core") or ""
        if state not in STATES:
            problems.append("{}: state is {!r}, and it must be pending or moved".format(ticket, state))
            continue
        seen_modules.add(module.split("::")[0])
        if state == "moved" and module.split("::")[0] not in modules:
            problems.append("{} is moved to core module {}, which {} does not declare".format(ticket, module, CORE_LIB))
        for side, pattern, top, extension in SIDES:
            for path, names in row.get(side, {}).items():
                problems += check_side(sources, ticket, module, state, path, names, pattern, top, extension)
    for module in sorted(modules - seen_modules):
        problems.append(
            "zenterm-core module {} has no row in {}: add one naming the ticket, the Mac and Linux code it replaces, "
            "and its state".format(module, OWNERSHIP)
        )
    for path in sorted(set(data["platform"]) | set(data["mixed"])):
        if not os.path.isfile(os.path.join(root, path)):
            problems.append(
                "{} lists {}, which does not exist. If it was renamed or moved, update {}.".format(OWNERSHIP, path, OWNERSHIP)
            )
    for path, reason in sorted(data["platform"].items()):
        if not str(reason).strip():
            problems.append("{} lists {} under platform with no reason".format(OWNERSHIP, path))
    return problems


def check_app_files(root, data, base):
    problems = []
    listed = listed_files(data)
    for path in source_files(root, LINUX_SOURCES, ".rs") + source_files(root, IOS_SOURCES, ".swift"):
        if is_test_file(path) or path in listed:
            continue
        if not has_ui_code(path, read(root, path)):
            problems.append(unlisted_rule_file_message(path))
    for path, reasons in sorted(frozen_files(data).items()):
        if not os.path.isfile(os.path.join(root, path)):
            continue
        before, now = base_lines(root, base, path), non_test_line_count(path, read(root, path))
        if now > before:
            problems.append(growth_message(path, reasons, before, now))
    return problems


def check(root, base_ref):
    """Returns every ownership problem in the tree at root, compared with its merge base with base_ref."""
    base = merge_base(root, base_ref)
    if base is None:
        return ["no merge base with {}: fetch it (git fetch origin main), and in CI check out with fetch-depth: 0"
                .format(base_ref)]
    try:
        data = load_ownership(root)
    except OwnershipError as error:
        return [str(error)]
    missing = repo_files.missing(repo_files.repo_files(root), "bin/lib/rule_ownership.py", READ_SOURCES)
    return missing + check_rows(root, data, base) + check_app_files(root, data, base) + check_core_dependencies(root)


def main(arguments):
    root = os.path.realpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
    if arguments[:1] == ["--root"] and len(arguments) > 1:
        root = os.path.realpath(arguments[1])
    base_ref = os.environ.get("RULE_OWNERSHIP_BASE_REF", "origin/main")
    problems = check(root, base_ref)
    for problem in problems:
        print("✗ " + problem, file=sys.stderr)
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
