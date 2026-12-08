"""Reads the Swift files under Tests for the gate's test counts: their code without comments or string text, and their tests."""
import re
from pathlib import Path

SWIFT_TESTING = re.compile(r"@Test\b")
DECLARATION_WORD = re.compile(r"\s*(@?\w+)")
FUNC_NAME = re.compile(r"\s+(\w+)")


def sources(tests_dir):
    """Every Swift file under tests_dir, keyed by its path relative to it."""
    return {
        str(path.relative_to(tests_dir)): path.read_text(encoding="utf-8") for path in Path(tests_dir).rglob("*.swift")
    }


def test_count(text):
    """The XCTest methods and Swift Testing functions declared in text."""
    return len(test_declarations(code_only(text)))


def test_declarations(code):
    """Where each test's `func` is in code, and its name: a `func test…()` or a function marked `@Test`."""
    found = {match.start(): match.group(1) for match in TEST_FUNC.finditer(code)}
    for match in SWIFT_TESTING.finditer(code):
        found.update(marked_function(code, match.end()))
    return sorted(found.items())


def marked_function(code, start):
    """The `func` the attribute ending at start marks, past its arguments, other attributes and modifiers, as {offset: name}."""
    position = closing_paren(code, start)
    while True:
        word = DECLARATION_WORD.match(code, position)
        if not word:
            return {}
        if word.group(1) == "func":
            name = FUNC_NAME.match(code, word.end())
            return {word.start(1): name.group(1)} if name else {}
        if not (word.group(1).startswith("@") or word.group(1).islower()):
            return {}
        position = closing_paren(code, word.end()) if word.group(1).startswith("@") else word.end()


def closing_paren(code, start):
    """The index just past the argument list that opens at start, if one does, else start."""
    index = start
    while index < len(code) and code[index] in " \t":
        index += 1
    if index >= len(code) or code[index] != "(":
        return start
    depth = 0
    for position in range(index, len(code)):
        depth += {"(": 1, ")": -1}.get(code[position], 0)
        if depth == 0:
            return position + 1
    return len(code)


def code_only(text):
    """text with every comment and the text of every string literal blanked, keeping interpolated code and line breaks."""
    out = []
    i, n = 0, len(text)
    stack = [("code", None)]
    while i < n:
        frame = stack[-1]
        c = text[i]
        if frame[0] == "code":
            if text.startswith("//", i):
                end = text.find("\n", i)
                end = n if end < 0 else end
                out.append(" " * (end - i))
                i = end
                continue
            if text.startswith("/*", i):
                level, j = 1, i + 2
                while j < n and level:
                    if text.startswith("/*", j):
                        level, j = level + 1, j + 2
                    elif text.startswith("*/", j):
                        level, j = level - 1, j + 2
                    else:
                        j += 1
                out.append(blank(text[i:j]))
                i = j
                continue
            hashes = 0
            while i + hashes < n and text[i + hashes] == "#":
                hashes += 1
            if i + hashes < n and text[i + hashes] == '"':
                multiline = text.startswith('"""', i + hashes)
                opener = hashes + (3 if multiline else 1)
                out.append(text[i : i + opener])
                i += opener
                stack.append(("string", hashes, multiline))
                continue
            parens = frame[1]
            if parens is not None and c in "()":
                parens += 1 if c == "(" else -1
                stack[-1] = ("code", parens)
                if parens == 0:
                    stack.pop()
            out.append(c)
            i += 1
            continue
        _, hashes, multiline = frame
        closer = ('"""' if multiline else '"') + "#" * hashes
        escape = "\\" + "#" * hashes
        if text.startswith(closer, i):
            out.append(closer)
            i += len(closer)
            stack.pop()
            continue
        if text.startswith(escape + "(", i):
            out.append(" " * len(escape) + "(")
            i += len(escape) + 1
            stack.append(("code", 1))
            continue
        if text.startswith(escape, i) and i + len(escape) < n:
            out.append(blank(text[i : i + len(escape) + 1]))
            i += len(escape) + 1
            continue
        out.append("\n" if c == "\n" else " ")
        i += 1
    return "".join(out)


def blank(text):
    return "".join("\n" if c == "\n" else " " for c in text)


TYPE = re.compile(r"\b(class|struct|enum|extension|actor|protocol)\s+(\w+(?:\.\w+)*)\s*(?:<[^{]*?>)?\s*(?::\s*([^{]*?))?\s*(?:where\s[^{]*)?\{")
MEMBER = re.compile(
    r"\b(?:func\s+(\w+)|(init)\b\s*[?!]?\s*[(<]|(deinit)\b|var\s+(\w+)\s*:[^={\n]*\{|subscript\b)"
)


def braces(code):
    """The index of the closing brace for each opening brace in code."""
    pairs, open_at = {}, []
    for index, c in enumerate(code):
        if c == "{":
            open_at.append(index)
        elif c == "}" and open_at:
            pairs[open_at.pop()] = index
    return pairs


def body_after(code, start, pairs):
    """The span of the body that opens after the declaration head at start, or None for a declaration without one."""
    depth = 0
    for index in range(start, len(code)):
        c = code[index]
        if c in "([":
            depth += 1
        elif c in ")]":
            depth -= 1
        elif depth == 0 and c == "{":
            return (index, pairs.get(index, len(code) - 1))
        elif depth == 0 and c == "}":
            return None
        elif depth == 0 and c == "\n":
            rest = code[index:].lstrip()
            if not rest.startswith(CONTINUATIONS) and not code[start:index].rstrip().endswith((",", "->", ":")):
                return None
    return None


CONTINUATIONS = ("{", "->", "throws", "async", "rethrows", "where", ",", ")")


LIFECYCLE = {"setUp", "setUpWithError", "tearDown", "tearDownWithError", "init", "deinit"}
IDENTIFIER = re.compile(r"(\.)?\b([A-Za-z_]\w*)\b(\s*[({])?")
TEST_FUNC = re.compile(r"\bfunc\s+(test\w*)\s*\(\s*\)")


class Suite:
    """Every type, member and test declared in a set of Swift files, read from their code alone."""

    def __init__(self, texts):
        self.code = {name: code_only(text) for name, text in texts.items()}
        self.parents = {}
        self.members = {}
        self.type_level = {}
        self.tests = []
        self.declared = set()
        self.functions = set()
        self.labels = {}
        self._references = {}
        for name, code in self.code.items():
            self._read(name, code)
        self.external_types = {t for t in self.parents if t not in self.declared}

    def _read(self, file, code):
        pairs = braces(code)
        scopes = []
        for match in TYPE.finditer(code):
            opening = match.end() - 1
            type_name = match.group(2).split(".")[-1]
            parents = [p.strip().split("<")[0].split(".")[-1] for p in (match.group(3) or "").split(",") if p.strip()]
            self.parents.setdefault(type_name, set()).update(parents)
            if match.group(1) != "extension":
                self.declared.add(type_name)
            scopes.append((opening, pairs.get(opening, len(code) - 1), type_name))
        bodies = []
        for match in MEMBER.finditer(code):
            if any(start < match.start() < end for start, end, _ in bodies):
                continue
            body = body_after(code, match.end() - 1 if code[match.end() - 1] in "(<{" else match.end(), pairs)
            if body is None:
                continue
            member = next(g for g in match.groups() if g) if any(match.groups()) else "subscript"
            owner = self._owner(scopes, match.start())
            bodies.append((match.start(), body[1], owner))
            self.members.setdefault((owner, member), []).append((file, body[0], body[1]))
            if match.group(1) or match.group(2):
                self.functions.add((owner, member))
                self.labels[(file, body[0])] = first_label(code[match.start() : body[0]])
        for opening, closing, type_name in scopes:
            inner = [
                (s, e) for s, e, _ in bodies if opening < s < closing
            ] + [(s, e) for s, e, _ in scopes if opening < s < closing]
            level, cursor = [], opening + 1
            for s, e in sorted(inner):
                if s < cursor:
                    continue
                level.append(code[cursor:s])
                cursor = e + 1
            level.append(code[cursor:closing])
            self.type_level.setdefault(type_name, []).append(without_statics("".join(level)))
        for position, name in test_declarations(code):
            self.tests.append((file, self._owner(scopes, position), name))

    @staticmethod
    def _owner(scopes, position):
        inside = [(start, name) for start, end, name in scopes if start < position < end]
        return max(inside)[1] if inside else None

    def ancestors(self, type_name):
        """type_name and every type it inherits from or conforms to that these files declare."""
        seen, queue = [], [type_name]
        while queue:
            current = queue.pop()
            if current in seen or current is None:
                continue
            seen.append(current)
            queue.extend(self.parents.get(current, ()))
        return seen

    def reach(self, file, owner, test):
        """The code a test runs from these files, as (declaring type, body id, code): the test's body, its class's setup and
        stored properties, and every helper it names."""
        hierarchy = set(self.ancestors(owner)) if owner else set()
        spans, texts, seen_types = set(), [], set()
        queue = [((owner, test), None)] + [((t, name), None) for t in hierarchy for name in LIFECYCLE]
        for type_name in hierarchy:
            self._see(type_name, seen_types, texts)
        cursor = 0
        while queue or cursor < len(texts):
            while queue:
                key, label = queue.pop()
                for span in self.spans(key, label):
                    if span not in spans:
                        spans.add(span)
                        texts.append((key[0], span, self.code[span[0]][span[1] : span[2] + 1]))
            fresh, cursor = texts[cursor:], len(texts)
            for context, body, text in fresh:
                scope = set(self.ancestors(context)) if context else set()
                for reference in self.references(body, text):
                    queue += self._resolve(reference, scope, seen_types, texts)
        return texts

    def references(self, body, text):
        """Each distinct (receiver, name, whether called, first argument label) in text, read once per body."""
        if body not in self._references:
            found = set()
            for match in REFERENCE.finditer(text):
                dot, name, opened, _, closure = match.groups()
                receiver = None
                if dot:
                    before = RECEIVER.search(text, max(0, match.start() - 80), match.start())
                    receiver = before.group(1) if before else "?"
                label = call_label(match) if opened is not None else None
                found.add((receiver, name, opened is not None or closure is not None, label))
            self._references[body] = sorted(found, key=str)
        return self._references[body]

    def _see(self, type_name, seen_types, texts):
        for ancestor in self.ancestors(type_name):
            if ancestor not in seen_types:
                seen_types.add(ancestor)
                for index, text in enumerate(self.type_level.get(ancestor, [])):
                    texts.append((ancestor, ("type", ancestor, index), text))

    def spans(self, key, label):
        """The bodies declared for key whose first argument label a call with label can bind, or all of them for None."""
        found = self.members.get(key, [])
        if label is None or key not in self.functions:
            return found
        return [span for span in found if binds(self.labels.get((span[0], span[1])), label)]

    def _resolve(self, reference, hierarchy, seen_types, texts):
        receiver, name, call, label = reference
        if receiver is None:
            owners = hierarchy | {None}
            if name in self.parents:
                if name in seen_types:
                    return []
                self._see(name, seen_types, texts)
                return [((t, "init"), label) for t in self.ancestors(name)]
        elif receiver in ("self", "Self", "super"):
            owners = hierarchy
        elif receiver in self.parents:
            owners = set(self.ancestors(receiver))
        else:
            owners = hierarchy | seen_types | self.external_types
        keys = [((t, name), label) for t in owners if (t, name) in self.members]
        return keys if call else [(key, label) for key, label in keys if key not in self.functions]


REFERENCE = re.compile(r"(\.)?\b([A-Za-z_]\w*)\b(?:\s*(\()\s*(?:(\w+)\s*:)?|\s*(\{))?")
RECEIVER = re.compile(r"(\w+)[?!]?\s*$")


def without_statics(code):
    """code without its static stored properties, whose initializers run once per process, not once per test."""
    pairs = braces(code)
    out, cursor = [], 0
    for match in STATIC_PROPERTY.finditer(code):
        if match.start() < cursor:
            continue
        end = code.find("\n", match.end())
        end = len(code) if end < 0 else end
        brace = code.find("{", match.end(), end)
        if brace >= 0 and brace in pairs:
            closing = code.find("\n", pairs[brace])
            end = len(code) if closing < 0 else closing
        out.append(code[cursor : match.start()])
        cursor = end
    out.append(code[cursor:])
    return "".join(out)


STATIC_PROPERTY = re.compile(r"\bstatic\s+(?:let|var)\b")


def first_label(signature):
    """Each parameter's argument label in a function signature, with whether it has a default, up to the first without one."""
    params = signature[signature.find("(") + 1 :] if "(" in signature else ""
    found = []
    for param in split_top_level(params):
        first = re.match(r"\s*(\w+)(?:\s+\w+)?\s*:(.*)", param, re.S)
        if not first:
            break
        found.append((first.group(1), "=" in first.group(2)))
        if not found[-1][1]:
            break
    return found


def split_top_level(params):
    depth, current, parts = 0, [], []
    for c in params:
        if c in "([{<":
            depth += 1
        elif c in ")]}>":
            if depth == 0:
                break
            depth -= 1
        if c == "," and depth == 0:
            parts.append("".join(current))
            current = []
        else:
            current.append(c)
    parts.append("".join(current))
    return [p for p in parts if p.strip()]


def call_label(match):
    text = match.string[match.end(3) :]
    if match.group(4):
        return match.group(4)
    return "" if text.lstrip().startswith(")") else "_"


def binds(declared, label):
    """Whether a call whose first argument has label can bind to parameters declared, skipping leading defaulted ones."""
    if declared is None:
        return True
    for name, defaulted in declared:
        if name == label:
            return True
        if not defaulted:
            return False
    return label == ""
