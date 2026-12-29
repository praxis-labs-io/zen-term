//! How a config line splits into text, read as the Mac's Swift reads it: by `Character`, not by scalar.

mod grapheme;

fn in_ranges(table: &[u32], character: char) -> bool {
    let code = character as u32;
    let pairs = table.len() / 2;
    let (mut low, mut high) = (0, pairs);
    while low < high {
        let middle = (low + high) / 2;
        if code < table[middle * 2] {
            high = middle;
        } else if code > table[middle * 2 + 1] {
            low = middle + 1;
        } else {
            return true;
        }
    }
    false
}

// Swift breaks after a control character even before a mark, and joins a mark, a spacing mark or a joiner to what precedes it.
fn joins(previous: char, next: char) -> bool {
    if previous == '\r' && next == '\n' {
        return true;
    }
    if in_ranges(grapheme::CONTROL, previous) || in_ranges(grapheme::CONTROL, next) {
        return false;
    }
    in_ranges(grapheme::JOINS_PREVIOUS, next) || in_ranges(grapheme::PREPEND, previous)
}

/// `text` split where Swift's `Character`s split, for every rule that can change a config line's reading.
pub(crate) fn clusters(text: &str) -> impl Iterator<Item = (usize, &str)> {
    let mut rest = text.char_indices().peekable();
    std::iter::from_fn(move || {
        let (start, mut previous) = rest.next()?;
        let mut end = start + previous.len_utf8();
        while let Some(&(index, next)) = rest.peek() {
            if !joins(previous, next) {
                break;
            }
            rest.next();
            previous = next;
            end = index + next.len_utf8();
        }
        Some((start, &text[start..end]))
    })
}

/// Swift's `Character.isWhitespace`, which reads only the first scalar.
pub(crate) fn is_whitespace(cluster: &str) -> bool {
    cluster.chars().next().is_some_and(char::is_whitespace)
}

fn is_newline(cluster: &str) -> bool {
    cluster.chars().next().is_some_and(|first| {
        matches!(
            first,
            '\u{a}'..='\u{d}' | '\u{85}' | '\u{2028}' | '\u{2029}'
        )
    })
}

// `CharacterSet.whitespaces`: the space separators and a tab, not a line break.
fn is_inline_space(character: char) -> bool {
    matches!(
        character,
        '\t' | ' ' | '\u{a0}' | '\u{1680}' | '\u{2000}'
            ..='\u{200a}' | '\u{202f}' | '\u{205f}' | '\u{3000}'
    )
}

/// `text` with the space separators and tabs trimmed from both ends, scalar by scalar.
pub(crate) fn trim_inline_space(text: &str) -> &str {
    text.trim_matches(is_inline_space)
}

/// Swift's `String.lowercased()`: each scalar's full lowercase mapping, with no final-sigma rule.
pub(crate) fn lowercased(text: &str) -> String {
    text.chars().flat_map(char::to_lowercase).collect()
}

/// The non-empty lines of `text`, split at every line break Swift's `Character.isNewline` names.
pub(crate) fn lines(text: &str) -> impl Iterator<Item = &str> {
    let mut breaks = clusters(text).filter(|(_, cluster)| is_newline(cluster));
    let mut start = 0;
    let mut done = false;
    std::iter::from_fn(move || {
        while !done {
            let line = match breaks.next() {
                Some((at, cluster)) => {
                    let line = &text[start..at];
                    start = at + cluster.len();
                    line
                }
                None => {
                    done = true;
                    &text[start..]
                }
            };
            if !line.is_empty() {
                return Some(line);
            }
        }
        None
    })
}

/// Where `line`'s `#` comment starts: a `#` at the start or after a space, outside quotes.
pub(crate) fn comment_start(line: &str) -> Option<usize> {
    let mut in_quotes = false;
    let mut previous_was_space = true;
    for (index, cluster) in clusters(line) {
        if cluster == "\"" {
            in_quotes = !in_quotes;
        }
        if cluster == "#" && !in_quotes && previous_was_space {
            return Some(index);
        }
        previous_was_space = is_whitespace(cluster);
    }
    None
}

pub(crate) fn strip_comment(line: &str) -> &str {
    comment_start(line).map_or(line, |start| &line[..start])
}

/// Where the first `cluster` equal to `target` starts.
pub(crate) fn find(text: &str, target: &str) -> Option<usize> {
    clusters(text)
        .find(|(_, cluster)| *cluster == target)
        .map(|(index, _)| index)
}

/// A `key = value` line's trimmed key and value with its comment cut; nil for a blank line or one with no `=`.
pub(crate) fn entry(line: &str) -> Option<(&str, &str)> {
    let line = trim_inline_space(strip_comment(line));
    if line.is_empty() {
        return None;
    }
    let equals = find(line, "=")?;
    Some((
        trim_inline_space(&line[..equals]),
        trim_inline_space(&line[equals + 1..]),
    ))
}

/// `value` without one pair of surrounding quotes.
pub(crate) fn unquote(value: &str) -> &str {
    let mut parts = clusters(value);
    let first = parts.next().map(|(_, cluster)| cluster);
    let last = parts.last().map(|(_, cluster)| cluster);
    match (first, last) {
        (Some("\""), Some("\"")) => &value[1..value.len() - 1],
        _ => value,
    }
}

/// Swift's `Double(_:)` for a value it reads as finite, hexadecimal included; nil for anything else.
pub(crate) fn finite_number(text: &str) -> Option<f64> {
    let text = text.split('\0').next().unwrap_or("");
    if text.is_empty() || text.starts_with(['\t', '\n', '\u{b}', '\u{c}', '\r', ' ']) {
        return None;
    }
    hexadecimal(text)
        .or_else(|| text.parse::<f64>().ok())
        .filter(|n| n.is_finite())
}

// strtod's hexadecimal form: a sign, `0x`, hex digits with an optional point, and an optional binary `p` exponent.
fn hexadecimal(text: &str) -> Option<f64> {
    let (negative, unsigned) = match text.as_bytes().first()? {
        b'-' => (true, &text[1..]),
        b'+' => (false, &text[1..]),
        _ => (false, text),
    };
    let digits = unsigned
        .strip_prefix("0x")
        .or_else(|| unsigned.strip_prefix("0X"))?;
    let (significand, exponent) = match digits.find(['p', 'P']) {
        Some(at) => (&digits[..at], Some(&digits[at + 1..])),
        None => (digits, None),
    };
    let (whole, fraction) = significand.split_once('.').unwrap_or((significand, ""));
    let all_hex = |part: &str| part.bytes().all(|b| b.is_ascii_hexdigit());
    if (whole.is_empty() && fraction.is_empty()) || !all_hex(whole) || !all_hex(fraction) {
        return None;
    }
    let mut scale: i64 = match exponent {
        Some(written) => {
            let unsigned = written.strip_prefix(['+', '-']).unwrap_or(written);
            if unsigned.is_empty() || !unsigned.bytes().all(|b| b.is_ascii_digit()) {
                return None;
            }
            written
                .parse::<i64>()
                .unwrap_or(if written.starts_with('-') {
                    i64::MIN / 2
                } else {
                    i64::MAX / 2
                })
        }
        None => 0,
    };
    let mut mantissa: u64 = 0;
    let mut sticky = false;
    for (index, byte) in whole.bytes().chain(fraction.bytes()).enumerate() {
        let digit = u64::from((byte as char).to_digit(16)?);
        let in_fraction = index >= whole.len();
        if mantissa >> 56 == 0 {
            mantissa = mantissa << 4 | digit;
            if in_fraction {
                scale = scale.saturating_sub(4);
            }
        } else {
            sticky |= digit != 0;
            if !in_fraction {
                scale = scale.saturating_add(4);
            }
        }
    }
    let mut value = (mantissa | u64::from(sticky)) as f64;
    while scale != 0 && value != 0.0 && value.is_finite() {
        let step = scale.clamp(-1000, 1000);
        value *= 2f64.powi(step as i32);
        scale -= step;
    }
    Some(if negative { -value } else { value })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn split(text: &str) -> Vec<&str> {
        clusters(text).map(|(_, cluster)| cluster).collect()
    }

    #[test]
    fn a_mark_joins_what_precedes_it_but_never_a_control_character() {
        assert_eq!(split("e\u{301}x"), ["e\u{301}", "x"]);
        assert_eq!(split("\"\u{301}a"), ["\"\u{301}", "a"]);
        assert_eq!(split(" \u{301}"), [" \u{301}"]);
        assert_eq!(split("\t\u{301}"), ["\t", "\u{301}"]);
        assert_eq!(split("\r\n"), ["\r\n"]);
        assert_eq!(split("\n\r"), ["\n", "\r"]);
        assert_eq!(split("a\u{200d}b"), ["a\u{200d}", "b"]);
        assert_eq!(split("\u{915}\u{93f}"), ["\u{915}\u{93f}"]);
        assert_eq!(split("\u{600}1"), ["\u{600}1"]);
    }

    #[test]
    fn lines_split_at_every_line_break_swift_names() {
        let text = "a\nb\r\nc\u{b}d\u{c}e\rf\u{85}g\u{2028}h\u{2029}i\n\n";
        assert_eq!(
            lines(text).collect::<Vec<_>>(),
            ["a", "b", "c", "d", "e", "f", "g", "h", "i"]
        );
    }

    #[test]
    fn trimming_keeps_line_breaks_and_trims_space_separators() {
        assert_eq!(trim_inline_space("\u{a0}\t x \u{3000}"), "x");
        assert_eq!(trim_inline_space("\u{85}x\u{2028}"), "\u{85}x\u{2028}");
    }

    #[test]
    fn a_comment_starts_at_a_hash_after_a_space_outside_quotes() {
        assert_eq!(strip_comment("a = b # c"), "a = b ");
        assert_eq!(strip_comment("# c"), "");
        assert_eq!(strip_comment("a = b#c"), "a = b#c");
        assert_eq!(strip_comment("a = \"x # y\" # z"), "a = \"x # y\" ");
        assert_eq!(strip_comment("a = \"x # y"), "a = \"x # y");
        assert_eq!(strip_comment("a =\u{a0}# z"), "a =\u{a0}");
        assert_eq!(
            strip_comment("a = \"\u{301}x # y"),
            "a = \"\u{301}x ",
            "a quote with a mark on it is no quote"
        );
        assert_eq!(strip_comment("a = #\u{301} y"), "a = #\u{301} y");
    }

    #[test]
    fn an_entry_splits_at_the_first_equals_sign() {
        assert_eq!(entry("  key = a = b  # c"), Some(("key", "a = b")));
        assert_eq!(entry("color = #fff"), Some(("color", "")));
        assert_eq!(entry("color = a#b"), Some(("color", "a#b")));
        assert_eq!(entry("no equals"), None);
        assert_eq!(entry("   "), None);
        assert_eq!(entry("k =\u{301} v"), None);
    }

    #[test]
    fn unquoting_drops_one_pair_of_whole_quotes() {
        assert_eq!(unquote("\"a b\""), "a b");
        assert_eq!(unquote("\"\""), "");
        assert_eq!(unquote("\""), "\"");
        assert_eq!(unquote("\"a"), "\"a");
        assert_eq!(unquote("a\""), "a\"");
        assert_eq!(unquote("\"a\"\u{301}"), "\"a\"\u{301}");
        assert_eq!(unquote("\"\"\""), "\"");
    }

    #[test]
    fn lowercasing_maps_each_scalar_without_context() {
        assert_eq!(lowercased("ΟΔΟΣ"), "οδοσ");
        assert_eq!(lowercased("İ"), "i\u{307}");
        assert_eq!(lowercased("TRUE"), "true");
    }

    #[test]
    fn numbers_read_as_swifts_double_reads_them() {
        for (text, expected) in [
            ("0.5", 0.5),
            ("+3", 3.0),
            ("-0.25", -0.25),
            (".5", 0.5),
            ("5.", 5.0),
            ("1e-1", 0.1),
            ("1E+0", 1.0),
            ("1e-400", 0.0),
            ("0x1p3", 8.0),
            ("0X1P-1", 0.5),
            ("0x.8", 0.5),
            ("0x1.", 1.0),
            ("-0x1.8p1", -3.0),
            ("0x1p+0", 1.0),
            ("0xA", 10.0),
            ("0x1000000000000001p-60", 1.0),
            ("0x1.00000000000008p0", 1.0),
            ("0x1.000000000000081p0", 1.0 + f64::EPSILON),
            ("0.5\0junk", 0.5),
        ] {
            assert_eq!(finite_number(text), Some(expected), "{text}");
        }
        for text in [
            "",
            " 0.5",
            "\t1",
            "0.5 ",
            "\u{a0}1",
            "nan",
            "inf",
            "-infinity",
            "1e400",
            "0x1p2000",
            "nan(1)",
            "0x",
            "0x.",
            "0xp1",
            "0x1p",
            "0x1p+",
            "1e",
            ".",
            "+",
            "1_0",
            "١",
            "0x1g",
            "\0",
            "big",
        ] {
            assert_eq!(finite_number(text), None, "{text:?}");
        }
    }
}
