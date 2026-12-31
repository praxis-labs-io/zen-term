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

/// Whether `text` holds the `Character`s of `phrase` in a row.
pub(crate) fn contains(text: &str, phrase: &str) -> bool {
    text.match_indices(phrase).any(|(start, found)| {
        let ends = [start, start + found.len()];
        ends.iter()
            .all(|&end| end == text.len() || clusters(text).any(|(index, _)| index == end))
    })
}

/// Whether `text` ends with `suffix` and nothing before it joins the suffix's first `Character`.
pub(crate) fn ends_with(text: &str, suffix: &str) -> bool {
    text.ends_with(suffix)
        && (suffix.is_empty()
            || clusters(text).any(|(index, _)| index == text.len() - suffix.len()))
}

/// The non-empty parts of `text` between each `Character` equal to `separator`.
pub(crate) fn pieces<'a>(text: &'a str, separator: &str) -> impl Iterator<Item = &'a str> {
    pieces_where(text, move |cluster| cluster == separator)
}

/// The non-empty parts of `text` between each `Character` that `divides`.
pub(crate) fn pieces_where(
    text: &str,
    divides: impl Fn(&str) -> bool,
) -> impl Iterator<Item = &str> {
    let mut parts = clusters(text);
    let mut start = 0;
    std::iter::from_fn(move || {
        while start < text.len() {
            let from = start;
            let divider = parts.find(|(_, cluster)| divides(cluster));
            let end = divider.map_or(text.len(), |(at, cluster)| {
                start = at + cluster.len();
                at
            });
            if divider.is_none() {
                start = text.len();
            }
            if from < end {
                return Some(&text[from..end]);
            }
        }
        None
    })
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
    fn a_suffix_or_a_phrase_matches_whole_characters_only() {
        assert!(ends_with("a.html", ".html"));
        assert!(ends_with("a", ""));
        assert!(!ends_with("a.html\u{301}", ".html"));
        assert!(!ends_with("\u{600}.html", ".html"));
        assert!(contains("a://b", "://"));
        assert!(contains("a://", "://"));
        assert!(!contains("a://\u{301}b", "://"));
        assert!(!contains("a:/\u{338}/b", "://"));
        assert!(contains("a://\u{301}b://", "://"));
    }

    #[test]
    fn pieces_skip_the_empty_ones_and_a_separator_with_a_mark_on_it() {
        let split = |text| pieces(text, "/").collect::<Vec<_>>();
        assert_eq!(split("//a//b/"), ["a", "b"]);
        assert_eq!(split("a/\u{301}b/c"), ["a/\u{301}b", "c"]);
        assert_eq!(split("//"), [""; 0]);
        assert_eq!(split(""), [""; 0]);
    }

    #[test]
    fn lowercasing_maps_each_scalar_without_context() {
        assert_eq!(lowercased("ΟΔΟΣ"), "οδοσ");
        assert_eq!(lowercased("İ"), "i\u{307}");
        assert_eq!(lowercased("TRUE"), "true");
    }
}
