// Finds the task in the pane title of any agent that reports OSC 7501, as the Mac's `AgentTaskTitle` does.

use super::{is_path, path_display::folder_name, process_arguments, without_status};
use std::collections::HashSet;
use std::ops::Range;

/// The task an agent's pane `title` names, or `None` when it names only the agent, its folder or a path. `names` are
/// the agent's names, `command` the argv it runs and `resting` the pane's last title with no spinner.
pub fn task(
    title: &str,
    names: &[&str],
    directory: Option<&str>,
    command: &[String],
    resting: Option<&str>,
    home: &str,
) -> Option<String> {
    if is_command_line(title, command) {
        return None;
    }
    let folder = directory.and_then(|directory| folder_name(directory, home));
    let mut known: HashSet<String> = names.iter().map(|name| plain(name)).collect();
    known.extend(folder.as_deref().map(plain));
    known.insert(String::new());
    let says_nothing = |words: &[&str]| says_nothing(words, &known, directory, home);

    let parts = Parts::new(title);
    let words = &parts.words;
    let mut segments = parts.segments.clone();
    while segments
        .last()
        .is_some_and(|last| says_nothing(&words[last.clone()]))
    {
        segments.pop();
    }
    if parts.is_working {
        let names: Vec<&str> = known.iter().map(String::as_str).collect();
        let resting =
            resting.and_then(|resting| task(resting, &names, directory, command, None, home));
        if let Some(resting) = resting
            && holds(&resting, &segments, words)
        {
            return Some(resting);
        }
        if !segments.is_empty() {
            segments.remove(0);
        }
    }
    while segments
        .first()
        .is_some_and(|first| says_nothing(&words[first.clone()]))
    {
        segments.remove(0);
    }
    let (start, end) = (segments.first()?.start, segments.last()?.end);
    let shown = without_name_prefix(&without_status(&words[start..end].join(" ")), &known);
    (!plain(&shown).is_empty() && !is_path(&shown, directory, home)).then_some(shown)
}

/// Whether an agent's pane `title` leads with a spinner of its own, which heads what it is doing now.
pub fn is_working(title: &str) -> bool {
    Parts::new(title).is_working
}

struct Parts<'a> {
    words: Vec<&'a str>,
    segments: Vec<Range<usize>>,
    is_working: bool,
}

impl<'a> Parts<'a> {
    fn new(title: &'a str) -> Self {
        let words: Vec<&str> = title.split_whitespace().collect();
        let mut segments = split(&words, 0..words.len(), is_separator);
        if segments
            .first()
            .is_some_and(|first| plain(&words[first.clone()].join(" ")) == "action required")
        {
            segments.remove(0);
        }
        let mut parts = Self {
            words,
            segments,
            is_working: false,
        };
        let Some(spinner) = parts.segments.first().cloned() else {
            return parts;
        };
        if !plain(&parts.words[spinner.clone()].join(" ")).is_empty() {
            return parts;
        }
        parts.is_working = true;
        let rest = spinner.end..parts.words.len();
        parts.segments = match parts.words.get(rest.start) {
            Some(&divider) => split(&parts.words, rest, |word| word == divider),
            None => vec![],
        };
        parts
    }
}

fn split(
    words: &[&str],
    within: Range<usize>,
    divides: impl Fn(&str) -> bool,
) -> Vec<Range<usize>> {
    let mut out = vec![];
    let mut start = within.start;
    for at in within.clone() {
        if divides(words[at]) {
            if start < at {
                out.push(start..at)
            }
            start = at + 1;
        }
    }
    if start < within.end {
        out.push(start..within.end)
    }
    out
}

// The task at rest still ends the title, or the title ends with a cut copy of it.
fn holds(task: &str, segments: &[Range<usize>], words: &[&str]) -> bool {
    let Some(end) = segments.last().map(|last| last.end) else {
        return false;
    };
    segments.iter().enumerate().any(|(index, segment)| {
        let tail = words[segment.start..end].join(" ");
        tail == task
            || index > 0
                && tail
                    .strip_suffix('…')
                    .is_some_and(|cut| task.starts_with(cut))
    })
}

// The shell titles a pane with the command line it runs, and an agent that sets no title leaves it there.
fn is_command_line(title: &str, command: &[String]) -> bool {
    let arguments: Vec<&str> = command.iter().flat_map(|a| a.split_whitespace()).collect();
    if arguments.is_empty() {
        return false;
    }
    let name = process_arguments::command_name(command);
    let script = arguments
        .iter()
        .position(|argument| process_arguments::program_name(argument) == name)
        .unwrap_or(0);
    let unquoted: String = title.chars().filter(|c| !matches!(c, '"' | '\'')).collect();
    let whole: Vec<&str> = unquoted.split_whitespace().collect();
    let chained_text = unquoted.replace(';', " && ");
    let chained: Vec<&str> = chained_text.split_whitespace().collect();
    let Some(last) = split(&chained, 0..chained.len(), |word| word == "&&").pop() else {
        return false;
    };
    let last = &chained[last];
    [&arguments[..], &arguments[script..]].iter().any(|run| {
        [&whole[..], last].iter().any(|typed| {
            program(run) == program(typed) && run.iter().skip(1).eq(typed.iter().skip(1))
        })
    })
}

fn program(words: &[&str]) -> Option<String> {
    words
        .first()
        .and_then(|first| process_arguments::program_name(first))
}

fn says_nothing(
    words: &[&str],
    names: &HashSet<String>,
    directory: Option<&str>,
    home: &str,
) -> bool {
    let text = plain(&words.join(" "));
    names.contains(&text)
        || sign_name(&text).is_some_and(|sign| names.contains(sign))
        || is_path(&words.join(" "), directory, home)
}

// An agent can sign its title with a letter that spells its name: Unicode calls `π` GREEK SMALL LETTER PI. Only
// Latin and Greek letters and digits are named here, since the crate carries no Unicode name table.
fn sign_name(text: &str) -> Option<&'static str> {
    let mut chars = text.chars();
    let sign = chars.next()?;
    if chars.next().is_some() {
        return None;
    }
    const LATIN: [&str; 26] = [
        "a", "b", "c", "d", "e", "f", "g", "h", "i", "j", "k", "l", "m", "n", "o", "p", "q", "r",
        "s", "t", "u", "v", "w", "x", "y", "z",
    ];
    const DIGITS: [&str; 10] = [
        "zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine",
    ];
    const GREEK: [&str; 25] = [
        "alpha", "beta", "gamma", "delta", "epsilon", "zeta", "eta", "theta", "iota", "kappa",
        "lamda", "mu", "nu", "xi", "omicron", "pi", "rho", "sigma", "sigma", "tau", "upsilon",
        "phi", "chi", "psi", "omega",
    ];
    let sign = sign.to_lowercase().next()?;
    match sign {
        'a'..='z' => Some(LATIN[sign as usize - 'a' as usize]),
        '0'..='9' => Some(DIGITS[sign as usize - '0' as usize]),
        'α'..='ω' => Some(GREEK[sign as usize - 'α' as usize]),
        _ => None,
    }
}

fn without_name_prefix(title: &str, names: &HashSet<String>) -> String {
    match title.split_once(": ") {
        Some((name, rest)) if names.contains(&plain(name)) => rest.to_string(),
        _ => title.to_string(),
    }
}

// The Unicode `Pd` dash punctuation, which the Mac reads by general category.
const DASHES: &str = "-\u{58A}\u{5BE}\u{1400}\u{1806}\u{2010}\u{2011}\u{2012}\u{2013}\u{2014}\u{2015}\u{2E17}\u{2E1A}\u{2E3A}\u{2E3B}\u{2E40}\u{2E5D}\u{301C}\u{3030}\u{30A0}\u{FE31}\u{FE32}\u{FE58}\u{FE63}\u{FF0D}\u{10EAD}";

fn is_separator(word: &str) -> bool {
    let mut chars = word.chars();
    match (chars.next(), chars.next()) {
        (Some(mark), None) => DASHES.contains(mark) || "|·•:".contains(mark),
        _ => false,
    }
}

// `Claude Code` and `claude-code` are one name, and a spinner is none.
fn plain(text: &str) -> String {
    let lowered = text.to_lowercase();
    let words: Vec<&str> = lowered
        .split(|c: char| !c.is_alphabetic() && !c.is_numeric())
        .filter(|word| !word.is_empty())
        .collect();
    words.join(" ")
}
