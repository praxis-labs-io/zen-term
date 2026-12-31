//! Text read as Swift's `String` reads it: by `Character`, not by scalar.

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

const FIRST_MARK: char = '\u{300}';
const FIRST_PREPEND: char = '\u{600}';

// Swift breaks after a control character even before a mark, and joins a mark, a spacing mark or a joiner to what precedes it.
fn joins(previous: char, next: char) -> bool {
    if previous == '\r' && next == '\n' {
        return true;
    }
    if previous < FIRST_PREPEND && next < FIRST_MARK {
        return false;
    }
    if in_ranges(grapheme::CONTROL, previous) || in_ranges(grapheme::CONTROL, next) {
        return false;
    }
    in_ranges(grapheme::JOINS_PREVIOUS, next) || in_ranges(grapheme::PREPEND, previous)
}

/// `text` split where Swift's `Character`s split, each with the byte it starts at.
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

/// Swift's `Character.isLetter || isNumber`, which read only the first scalar.
pub(crate) fn is_letter_or_number(cluster: &str) -> bool {
    cluster
        .chars()
        .next()
        .is_some_and(|first| first.is_alphabetic() || first.is_numeric())
}

/// Where the first `cluster` equal to `target` starts.
pub(crate) fn find(text: &str, target: &str) -> Option<usize> {
    clusters(text)
        .find(|(_, cluster)| *cluster == target)
        .map(|(index, _)| index)
}

/// Whether `text` starts with `prefix` and no mark after it changes the prefix's last `Character`.
pub(crate) fn starts_with(text: &str, prefix: &str) -> bool {
    text.starts_with(prefix)
        && (prefix.is_empty()
            || clusters(text).any(|(index, cluster)| index + cluster.len() == prefix.len()))
}

/// Swift's `String.lowercased()`: each scalar's full lowercase mapping, with no final-sigma rule.
pub(crate) fn lowercased(text: &str) -> String {
    text.chars().flat_map(char::to_lowercase).collect()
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
    fn the_scalars_that_skip_the_tables_never_join() {
        assert!(
            grapheme::JOINS_PREVIOUS
                .iter()
                .all(|&code| code >= FIRST_MARK as u32)
        );
        assert!(
            grapheme::PREPEND
                .iter()
                .all(|&code| code >= FIRST_PREPEND as u32)
        );
    }

    #[test]
    fn a_prefix_or_a_character_with_a_mark_on_it_is_another_character() {
        assert!(starts_with("-v", "-"));
        assert!(starts_with("-v", ""));
        assert!(!starts_with("-\u{301}v", "-"));
        assert!(!starts_with("v", "-"));
        assert_eq!(find("a/\u{301}b/c", "/"), Some(5));
        assert_eq!(find("a/\u{301}b", "/"), None);
    }

    #[test]
    fn lowercasing_maps_each_scalar_without_context() {
        assert_eq!(lowercased("ΟΔΟΣ"), "οδοσ");
        assert_eq!(lowercased("İ"), "i\u{307}");
        assert_eq!(lowercased("TRUE"), "true");
    }
}
