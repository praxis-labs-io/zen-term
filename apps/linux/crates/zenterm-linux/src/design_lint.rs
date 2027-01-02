// The design-system and copy rules `.swiftlint.yml` and `bin/lint` hold the Mac chrome to, checked over this crate's sources.

use std::path::{Path, PathBuf};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Rule {
    LiteralColor,
    StyleOutsideCss,
    LiteralPixels,
    LiteralMotion,
    SystemIcon,
    EmDash,
    EnDash,
    HypeWord,
    AreYouSure,
    HardcodedShortcut,
}

impl Rule {
    fn why(self) -> &'static str {
        match self {
            Self::LiteralColor => {
                "resolve colors from ChromeTheme: a literal ignores a bring-your-own theme and washes out on a light one"
            }
            Self::StyleOutsideCss => {
                "style through chrome/css.rs, which draws every rule from ChromeTheme and zenterm_core::tokens"
            }
            Self::LiteralPixels => {
                "take sizes, radii, type and shadows from zenterm_core::tokens and ChromeTheme"
            }
            Self::LiteralMotion => {
                "take durations and curves from zenterm_core::tokens::motion, whose values the Mac shares"
            }
            Self::SystemIcon => {
                "draw chrome icons from the bundled zen- set: a system icon follows the desktop theme, not ZenTerm's"
            }
            Self::EmDash => {
                "no em dashes in any string, logs included: use a colon, a comma or a period"
            }
            Self::EnDash => {
                "an en dash is for a range, never a pause: use a colon, a comma or a period"
            }
            Self::HypeWord => "say what it does: copy carries no hype words",
            Self::AreYouSure => {
                "a confirmation states the consequence and never asks whether the person is sure"
            }
            Self::HardcodedShortcut => {
                "read the shortcut from the keymap: a literal is wrong after a rebind"
            }
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
struct Violation {
    rule: Rule,
    file: String,
    line: usize,
    text: String,
}

const STRING: char = '\u{1}';

struct Lexed {
    code: Vec<(char, usize)>,
    strings: Vec<(String, usize)>,
}

fn is_ident(c: char) -> bool {
    c.is_alphanumeric() || c == '_'
}

fn lex(source: &str) -> Lexed {
    let chars: Vec<char> = source.chars().collect();
    let mut lexed = Lexed {
        code: Vec::new(),
        strings: Vec::new(),
    };
    let (mut at, mut line) = (0, 1);
    let take = |at: &mut usize, line: &mut usize| {
        if chars[*at] == '\n' {
            *line += 1;
        }
        *at += 1;
        chars[*at - 1]
    };
    while at < chars.len() {
        let c = chars[at];
        let next = chars.get(at + 1).copied();
        let before = at.checked_sub(1).map(|b| chars[b]);
        if c == '/' && next == Some('/') {
            while at < chars.len() && chars[at] != '\n' {
                at += 1;
            }
        } else if c == '/' && next == Some('*') {
            let mut depth = 0;
            loop {
                if chars[at] == '/' && chars.get(at + 1) == Some(&'*') {
                    depth += 1;
                    take(&mut at, &mut line);
                } else if chars[at] == '*' && chars.get(at + 1) == Some(&'/') {
                    depth -= 1;
                    take(&mut at, &mut line);
                }
                take(&mut at, &mut line);
                if depth == 0 {
                    break;
                }
            }
        } else if let Some(hashes) = raw_string_start(&chars, at) {
            let start = line;
            at += hashes.0;
            let close: Vec<char> = std::iter::once('"')
                .chain(std::iter::repeat_n('#', hashes.1))
                .collect();
            let mut text = String::new();
            while !chars[at..].starts_with(&close) {
                text.push(take(&mut at, &mut line));
            }
            at += close.len();
            lexed.strings.push((text, start));
            lexed.code.push((STRING, start));
        } else if c == '"' {
            let start = line;
            at += 1;
            let mut text = String::new();
            while chars[at] != '"' {
                if chars[at] == '\\' {
                    text.push(take(&mut at, &mut line));
                }
                text.push(take(&mut at, &mut line));
            }
            at += 1;
            lexed.strings.push((text, start));
            lexed.code.push((STRING, start));
        } else if c == '\'' && !before.is_some_and(is_ident) {
            let literal = match (next, chars.get(at + 2)) {
                (Some('\\'), _) => chars[at + 2..]
                    .iter()
                    .position(|&c| c == '\'')
                    .map(|p| p + 3),
                (Some(_), Some('\'')) => Some(3),
                _ => None,
            };
            match literal {
                Some(length) => {
                    at += length;
                    lexed.code.push(('0', line));
                }
                None => {
                    lexed.code.push((c, line));
                    at += 1;
                }
            }
        } else {
            lexed.code.push((c, line));
            take(&mut at, &mut line);
        }
    }
    lexed
}

fn raw_string_start(chars: &[char], at: usize) -> Option<(usize, usize)> {
    if at > 0 && is_ident(chars[at - 1]) {
        return None;
    }
    let mut cursor = at;
    if chars.get(cursor) == Some(&'b') {
        cursor += 1;
    }
    if chars.get(cursor) != Some(&'r') {
        return None;
    }
    cursor += 1;
    let hashes = chars[cursor..].iter().take_while(|&&c| c == '#').count();
    (chars.get(cursor + hashes) == Some(&'"')).then_some((cursor + hashes + 1 - at, hashes))
}

/// What a file leaves once its test items are cut: code with each string at a marker, and the strings with their lines.
struct Shipped {
    code: String,
    lines: Vec<usize>,
    strings: Vec<(String, usize)>,
    test_modules: Vec<String>,
}

fn attribute_at(code: &[(char, usize)], at: usize) -> Option<usize> {
    let text: String = code[at..code.len().min(at + 16)]
        .iter()
        .map(|&(c, _)| c)
        .collect();
    ["#[cfg(test)]", "#[test]"]
        .into_iter()
        .find(|attribute| text.starts_with(attribute))
        .map(str::len)
}

fn shipped(source: &str) -> Shipped {
    let lexed = lex(source);
    let code = &lexed.code;
    let mut shipped = Shipped {
        code: String::new(),
        lines: Vec::new(),
        strings: Vec::new(),
        test_modules: Vec::new(),
    };
    let mut string = 0;
    let mut at = 0;
    while at < code.len() {
        if let Some(length) = attribute_at(code, at) {
            at += length;
            let (mut depth, mut opened) = (0, false);
            let mut item = String::new();
            let mut path = None;
            while at < code.len() {
                let c = code[at].0;
                at += 1;
                match c {
                    STRING => {
                        path.get_or_insert(lexed.strings[string].0.clone());
                        string += 1;
                    }
                    '{' => {
                        depth += 1;
                        opened = true;
                    }
                    '}' => depth -= 1,
                    _ => {}
                }
                item.push(c);
                if (opened && depth == 0) || (!opened && c == ';') {
                    break;
                }
            }
            if !opened {
                let declared = item.split_whitespace().collect::<Vec<_>>();
                if let Some(at) = declared.iter().position(|&word| word == "mod") {
                    let name = declared[at + 1].trim_end_matches(';').to_string();
                    shipped
                        .test_modules
                        .push(path.unwrap_or(format!("{name}.rs")));
                }
            }
            continue;
        }
        let (c, line) = code[at];
        if c == STRING {
            shipped.strings.push(lexed.strings[string].clone());
            string += 1;
        }
        shipped.code.push(c);
        shipped.lines.push(line);
        at += 1;
    }
    shipped
}

fn words(text: &str) -> Vec<(usize, String)> {
    let mut words = Vec::new();
    let mut start = None;
    for (at, c) in text.char_indices().chain([(text.len(), ' ')]) {
        match (is_ident(c), start) {
            (true, None) => start = Some(at),
            (false, Some(from)) => {
                words.push((from, text[from..at].to_lowercase()));
                start = None;
            }
            _ => {}
        }
    }
    words
}

fn has_literal_color(text: &str) -> bool {
    let hex = text.match_indices('#').any(|(at, _)| {
        let digits = text[at + 1..]
            .chars()
            .take_while(char::is_ascii_hexdigit)
            .count();
        let after = text[at + 1 + digits..].chars().next();
        matches!(digits, 3 | 4 | 6 | 8) && !after.is_some_and(is_ident)
    });
    let lowered = text.to_lowercase();
    hex || ["rgb(", "rgba(", "hsl(", "hsla("]
        .iter()
        .any(|f| lowered.contains(f))
}

fn has_pixel_literal(text: &str) -> bool {
    let bytes = text.as_bytes();
    text.match_indices("px").any(|(at, _)| {
        let digits = bytes[..at]
            .iter()
            .rev()
            .take_while(|b| b.is_ascii_digit() || **b == b'.')
            .count();
        let before = at.checked_sub(digits + 1).map(|b| bytes[b] as char);
        let after = bytes.get(at + 2).map(|&b| b as char);
        digits > 0
            && !before.is_some_and(|c| is_ident(c) || c == '}')
            && !after.is_some_and(is_ident)
    })
}

const CSS_PROPERTIES: [&str; 16] = [
    "background",
    "color",
    "font-size",
    "font-weight",
    "border",
    "border-radius",
    "padding",
    "margin",
    "box-shadow",
    "min-height",
    "min-width",
    "outline",
    "-gtk-icon-size",
    "transition",
    "animation",
    "opacity",
];

fn has_css_declaration(text: &str) -> bool {
    CSS_PROPERTIES.iter().any(|property| {
        text.match_indices(&format!("{property}:")).any(|(at, _)| {
            let before = text[..at].chars().next_back();
            !before.is_some_and(|c| is_ident(c) || c == '-') && text[at..].contains(';')
        })
    })
}

fn has_time_literal(text: &str) -> bool {
    let bytes = text.as_bytes();
    (0..bytes.len()).any(|at| {
        let starts = bytes[at].is_ascii_digit() && (at == 0 || !is_ident(bytes[at - 1] as char));
        if !starts {
            return false;
        }
        let digits = bytes[at..]
            .iter()
            .take_while(|b| b.is_ascii_digit() || **b == b'.')
            .count();
        let unit = &text[at + digits..];
        let length = if unit.starts_with("ms") {
            2
        } else {
            usize::from(unit.starts_with('s'))
        };
        length > 0 && !unit[length..].chars().next().is_some_and(is_ident)
    })
}

fn has_literal_motion(text: &str) -> bool {
    let lowered = text.to_lowercase();
    let curve = lowered.match_indices("cubic-bezier(").any(|(at, _)| {
        lowered[at + "cubic-bezier(".len()..]
            .trim_start()
            .starts_with(|c: char| c.is_ascii_digit() || c == '.')
    });
    let timed = ["transition", "animation"]
        .iter()
        .any(|property| lowered.contains(property))
        && has_time_literal(&lowered);
    curve || timed
}

fn has_shortcut(text: &str) -> bool {
    let glyph = text.char_indices().any(|(at, c)| {
        "⌘⇧⌥⌃".contains(c)
            && text[at + c.len_utf8()..]
                .chars()
                .next()
                .is_some_and(|next| !next.is_whitespace() && !"⌘⇧⌥⌃\")".contains(next))
    });
    let lowered = text.to_lowercase();
    let spelled = words(&lowered).iter().any(|(at, word)| {
        ["ctrl", "control", "alt", "shift", "super", "cmd", "meta"].contains(&word.as_str())
            && lowered[at + word.len()..]
                .strip_prefix('+')
                .is_some_and(|rest| rest.starts_with(|c: char| c.is_alphanumeric()))
    });
    glyph || spelled
}

fn has_hype_word(text: &str) -> bool {
    let words: Vec<String> = words(text).into_iter().map(|(_, w)| w).collect();
    words
        .iter()
        .any(|w| ["seamless", "seamlessly", "powerful", "beautiful"].contains(&w.as_str()))
        || words.windows(2).any(|pair| pair == ["just", "works"])
}

fn asks_are_you_sure(text: &str) -> bool {
    let words: Vec<String> = words(text).into_iter().map(|(_, w)| w).collect();
    words.windows(3).any(|w| w == ["are", "you", "sure"])
}

fn has_pause_en_dash(text: &str) -> bool {
    let chars: Vec<char> = text.chars().collect();
    chars.iter().enumerate().any(|(at, &c)| {
        c == '–'
            && (at == 0
                || at + 1 == chars.len()
                || chars[at - 1].is_whitespace()
                || chars[at + 1].is_whitespace())
    })
}

fn string_rules(text: &str) -> Vec<Rule> {
    [
        (Rule::LiteralColor, has_literal_color(text)),
        (Rule::StyleOutsideCss, has_css_declaration(text)),
        (Rule::LiteralPixels, has_pixel_literal(text)),
        (Rule::LiteralMotion, has_literal_motion(text)),
        (
            Rule::SystemIcon,
            text.ends_with("-symbolic") && !text.starts_with("zen-"),
        ),
        (Rule::EmDash, text.contains('—')),
        (Rule::EnDash, has_pause_en_dash(text)),
        (Rule::HypeWord, has_hype_word(text)),
        (Rule::AreYouSure, asks_are_you_sure(text)),
        (Rule::HardcodedShortcut, has_shortcut(text)),
    ]
    .into_iter()
    .filter_map(|(rule, broken)| broken.then_some(rule))
    .collect()
}

const CODE_PATTERNS: [(&str, Rule); 11] = [
    ("RGBA::new", Rule::LiteralColor),
    ("RGBA::parse", Rule::LiteralColor),
    ("Rgb::new(", Rule::LiteralColor),
    ("Rgb::from_hex(", Rule::LiteralColor),
    ("CssProvider", Rule::StyleOutsideCss),
    ("style_context_add_provider", Rule::StyleOutsideCss),
    ("load_from_string(", Rule::StyleOutsideCss),
    ("load_from_data(", Rule::StyleOutsideCss),
    ("load_from_bytes(", Rule::StyleOutsideCss),
    ("transition_duration(", Rule::LiteralMotion),
    ("icon_name(", Rule::SystemIcon),
];

fn code_rules(shipped: &Shipped) -> Vec<(Rule, usize, String)> {
    let mut found = Vec::new();
    let code = &shipped.code;
    let string_after = |end: usize| {
        let rest = code[end..].trim_start();
        let rest = rest.strip_prefix("Some(").unwrap_or(rest).trim_start();
        let rest = rest.strip_prefix('&').unwrap_or(rest);
        rest.starts_with(STRING).then(|| {
            let index = code[..code.len() - rest.len()].matches(STRING).count();
            shipped.strings[index].0.clone()
        })
    };
    for (pattern, rule) in CODE_PATTERNS {
        for (at, _) in code.match_indices(pattern) {
            let char_at = code[..at].chars().count();
            let line = shipped.lines[char_at];
            let end = at + pattern.len();
            let broken = match rule {
                Rule::LiteralMotion => code[end..]
                    .trim_start()
                    .starts_with(|c: char| c.is_ascii_digit()),
                Rule::SystemIcon => string_after(end).is_some_and(|name| !name.starts_with("zen-")),
                _ => true,
            };
            if broken {
                found.push((rule, line, pattern.to_string()));
            }
        }
    }
    found
}

// Why each file may break a rule: the stylesheet is the one place CSS is built, notifications name the desktop's own icon, and brand colors are a program's own.
const ALLOWED: [(&str, Rule); 3] = [
    ("chrome/css.rs", Rule::StyleOutsideCss),
    ("chrome/notify.rs", Rule::SystemIcon),
    ("chrome/brand.rs", Rule::LiteralColor),
];

fn scan(file: &str, source: &str) -> (Vec<Violation>, Vec<String>) {
    let shipped = shipped(source);
    let allowed = |rule| ALLOWED.contains(&(file, rule));
    let mut violations: Vec<Violation> = shipped
        .strings
        .iter()
        .flat_map(|(text, line)| {
            text.split('\n')
                .enumerate()
                .flat_map(move |(offset, piece)| {
                    string_rules(piece).into_iter().map(move |rule| Violation {
                        rule,
                        file: file.to_string(),
                        line: line + offset,
                        text: piece.to_string(),
                    })
                })
        })
        .collect();
    violations.extend(
        code_rules(&shipped)
            .into_iter()
            .map(|(rule, line, text)| Violation {
                rule,
                file: file.to_string(),
                line,
                text,
            }),
    );
    violations.retain(|v| !allowed(v.rule));
    (violations, shipped.test_modules)
}

pub fn sources(root: &Path) -> Vec<PathBuf> {
    let mut files = Vec::new();
    let mut folders = vec![root.to_path_buf()];
    while let Some(folder) = folders.pop() {
        for entry in std::fs::read_dir(folder).unwrap() {
            let path = entry.unwrap().path();
            if path.is_dir() {
                folders.push(path);
            } else if path.extension().is_some_and(|e| e == "rs") {
                files.push(path);
            }
        }
    }
    files.sort();
    files
}

fn scan_tree(root: &Path) -> (Vec<Violation>, usize) {
    let files = sources(root);
    let mut test_only = Vec::new();
    let mut scanned = Vec::new();
    for path in &files {
        let (violations, modules) = scan(
            &path.strip_prefix(root).unwrap().to_string_lossy(),
            &std::fs::read_to_string(path).unwrap(),
        );
        let folder = path.parent().unwrap();
        let module_folder = path.with_extension("");
        for module in modules {
            let beside = folder.join(&module);
            test_only.push(
                if path.ends_with("mod.rs") || path.ends_with("main.rs") || beside.exists() {
                    beside
                } else {
                    module_folder.join(&module)
                },
            );
        }
        scanned.push((path.clone(), violations));
    }
    let mut count = 0;
    let violations = scanned
        .into_iter()
        .filter(|(path, _)| !test_only.contains(path))
        .flat_map(|(_, violations)| {
            count += 1;
            violations
        })
        .collect();
    (violations, count)
}

fn rules_and_lines(source: &str) -> Vec<(Rule, usize)> {
    scan("chrome/css.rs", source)
        .0
        .into_iter()
        .map(|v| (v.rule, v.line))
        .collect()
}

fn rules_in(file: &str, source: &str) -> Vec<Rule> {
    scan(file, source).0.into_iter().map(|v| v.rule).collect()
}

#[test]
fn the_crate_breaks_no_design_or_copy_rule() {
    let root = Path::new(env!("CARGO_MANIFEST_DIR")).join("src");
    let (violations, scanned) = scan_tree(&root);
    assert!(scanned > 20, "scanned {scanned} files");
    let report: Vec<String> = violations
        .iter()
        .map(|v| {
            format!(
                "{}:{} {:?} `{}`: {}",
                v.file,
                v.line,
                v.rule,
                v.text,
                v.rule.why()
            )
        })
        .collect();
    assert!(report.is_empty(), "\n{}", report.join("\n"));
}

#[test]
fn test_items_and_test_modules_are_skipped() {
    let source = "fn a() { let s = \"#ffffff\"; }\n#[cfg(test)]\nmod tests;\n#[cfg(test)]\n#[path = \"sync_tests.rs\"]\nmod more;\n#[test]\nfn t() { let s = \"#000000 {\"; }\nfn b() { let c = '\"'; let d = \"rgb(1, 2, 3)\"; }\n";
    let (violations, modules) = scan("x.rs", source);
    assert_eq!(modules, ["tests.rs", "sync_tests.rs"]);
    let lines: Vec<(Rule, usize)> = violations.iter().map(|v| (v.rule, v.line)).collect();
    assert_eq!(lines, [(Rule::LiteralColor, 1), (Rule::LiteralColor, 9)]);
    let sheet = rules_and_lines(
        "fn s() -> String { format!(r#\"\n.a {{color:{ink};}}\n.b {{font-size:13px;}}\n\"#) }",
    );
    assert_eq!(sheet, [(Rule::LiteralPixels, 3)]);
    let raw =
        "fn c() -> &'static str { r#\"a \"quoted\" #abc\"# }\n/* \"#123456\" */ // \"#654321\"\n";
    assert_eq!(rules_in("x.rs", raw), [Rule::LiteralColor]);
}

#[test]
fn a_literal_color_is_caught_in_strings_and_constructors() {
    for offender in [
        "let c = \"#1f2738\";",
        "let c = \"#fff\";",
        "let c = \"background:rgba(0, 0, 0, 0.5)\";",
        "let c = gdk::RGBA::new(0.1, 0.2, 0.3, 1.0);",
        "let c = Rgb::new(1, 2, 3);",
        "let c = Rgb::from_hex(text);",
    ] {
        assert!(
            rules_in("chrome/window.rs", offender).contains(&Rule::LiteralColor),
            "{offender}"
        );
    }
    assert!(rules_in("chrome/brand.rs", "let c = \"#d97757\";").is_empty());
    assert!(
        rules_in(
            "x.rs",
            "let n = \"#12\"; let f = \"{:02x}\"; let t = \"#abcdefg\";"
        )
        .is_empty()
    );
}

#[test]
fn styling_outside_the_stylesheet_is_caught() {
    for offender in [
        "let p = gtk4::CssProvider::new();",
        "provider.load_from_string(&sheet);",
        "gtk4::style_context_add_provider_for_display(&d, &p, 600);",
        "let s = \".row {background:none;}\";",
    ] {
        assert!(
            rules_in("chrome/window.rs", offender).contains(&Rule::StyleOutsideCss),
            "{offender}"
        );
        assert!(!rules_in("chrome/css.rs", offender).contains(&Rule::StyleOutsideCss));
    }
    assert!(rules_in("x.rs", "let s = \"Background: none\";").is_empty());
}

#[test]
fn a_pixel_literal_is_caught_and_a_token_is_not() {
    for offender in [
        "format!(\".a {{font-size:13px;}}\")",
        "format!(\".a {{border-radius:8px;}}\")",
        "format!(\".a {{box-shadow:0 3px 8px {black};}}\")",
        "format!(\".a {{margin:0 -4px;}}\")",
        "format!(\".a {{min-width:2.5px;}}\")",
    ] {
        assert!(
            rules_in("chrome/css.rs", offender).contains(&Rule::LiteralPixels),
            "{offender}"
        );
    }
    let tokened = "format!(\".a {{font-size:{body}px;border-radius:{radius}px;box-shadow:0 0 0 {halo}px {accent};margin:0 -{s4}px;}}\")";
    assert!(rules_in("chrome/css.rs", tokened).is_empty());
}

#[test]
fn literal_motion_is_caught_and_a_poll_is_not() {
    for offender in [
        "format!(\".a {{transition:background 120ms ease-out;}}\")",
        "format!(\".a {{animation:spin 0.9s infinite;}}\")",
        "format!(\".a {{transition-timing-function:cubic-bezier(0.16, 1, 0.3, 1);}}\")",
        "revealer.set_transition_duration(200);",
        "gtk4::Stack::builder().transition_duration(250).build();",
    ] {
        assert!(
            rules_in("chrome/css.rs", offender).contains(&Rule::LiteralMotion),
            "{offender}"
        );
    }
    for allowed in [
        "format!(\".a {{transition:background {fade}ms {curve};}}\")",
        "revealer.set_transition_duration(Motion::FADE.as_millis() as u32);",
        "glib::timeout_add_local(Duration::from_millis(50), tick);",
        "let s = \"Agents idle for 30s\";",
    ] {
        assert!(rules_in("chrome/css.rs", allowed).is_empty(), "{allowed}");
    }
}

#[test]
fn a_system_icon_is_caught_outside_notifications() {
    for offender in [
        "gtk4::Image::from_icon_name(\"edit-copy-symbolic\");",
        "button.set_icon_name(\"document-open\");",
        "image.set_icon_name(Some(\"go-next\"));",
        "let icon = \"list-add-symbolic\";",
    ] {
        assert!(
            rules_in("chrome/window.rs", offender).contains(&Rule::SystemIcon),
            "{offender}"
        );
        assert!(
            rules_in("chrome/notify.rs", offender).is_empty(),
            "{offender}"
        );
    }
    for allowed in [
        "gtk4::Image::from_icon_name(\"zen-folder-symbolic\");",
        "image.set_icon_name(Some(&icon));",
        "gtk4::Image::from_icon_name(&brand::SHELL.icon());",
    ] {
        assert!(
            rules_in("chrome/window.rs", allowed).is_empty(),
            "{allowed}"
        );
    }
}

#[test]
fn copy_rules_catch_dashes_hype_doubt_and_shortcuts() {
    for (offender, rule) in [
        ("\"Closed — reopen it\"", Rule::EmDash),
        ("eprintln!(\"Config: bad—line\")", Rule::EmDash),
        ("\"Closed – reopen it\"", Rule::EnDash),
        ("\"A powerful terminal\"", Rule::HypeWord),
        ("\"Seamlessly synced\"", Rule::HypeWord),
        ("\"It just works\"", Rule::HypeWord),
        ("\"Are you sure?\"", Rule::AreYouSure),
        ("\"Press Ctrl+Shift+T to reopen\"", Rule::HardcodedShortcut),
        ("\"Press ⌘T\"", Rule::HardcodedShortcut),
        ("\"alt+1 switches tabs\"", Rule::HardcodedShortcut),
    ] {
        assert_eq!(rules_in("chrome/window.rs", offender), [rule], "{offender}");
    }
    for allowed in [
        "\"Panes 1–3\"",
        "\"Close Pane\"",
        "\"The workspace is empty\"",
        "\"Altogether\"",
        "\"Shift the tab\"",
    ] {
        assert!(
            rules_in("chrome/window.rs", allowed).is_empty(),
            "{allowed}"
        );
    }
}

#[test]
fn every_rule_says_why() {
    for rule in [
        Rule::LiteralColor,
        Rule::StyleOutsideCss,
        Rule::LiteralPixels,
        Rule::LiteralMotion,
        Rule::SystemIcon,
        Rule::EmDash,
        Rule::EnDash,
        Rule::HypeWord,
        Rule::AreYouSure,
        Rule::HardcodedShortcut,
    ] {
        assert!(rule.why().contains(' '), "{rule:?}");
    }
}
