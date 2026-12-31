// Finds the task in the pane title of any agent that reports OSC 7501, whatever its name.

use super::{
    TerminalFacts, is_path, path_display::folder_name, process_arguments, running_program,
    without_status,
};
use crate::characters::{
    clusters, is_letter_or_number, is_whitespace, lowercased, pieces_where, starts_with,
};
use std::collections::HashSet;
use std::ops::Range;

/// The task the title of an agent's pane names, or `None` when no agent reports from it or its title names only the
/// agent, its folder or a path.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn reported_task(facts: &TerminalFacts, home: &str) -> Option<String> {
    let agent = facts.agent.as_ref()?;
    let running = facts.foreground.as_ref().and_then(running_program);
    let mut names: Vec<&str> = agent.names.iter().map(String::as_str).collect();
    names.extend(running.as_deref());
    task(
        facts.title.as_deref().unwrap_or_default(),
        &names,
        facts.directory.as_deref(),
        facts
            .foreground
            .as_ref()
            .map_or(&[], |foreground| &foreground.argv),
        agent.resting_title.as_deref(),
        home,
    )
}

fn task(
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
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn is_working_title(title: &str) -> bool {
    Parts::new(title).is_working
}

struct Parts<'a> {
    words: Vec<&'a str>,
    segments: Vec<Range<usize>>,
    is_working: bool,
}

impl<'a> Parts<'a> {
    fn new(title: &'a str) -> Self {
        let words = words(title);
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

fn words(text: &str) -> Vec<&str> {
    pieces_where(text, is_whitespace).collect()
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
                    .is_some_and(|cut| starts_with(task, cut))
    })
}

// The shell titles a pane with the command line it runs, and an agent that sets no title leaves it there.
fn is_command_line(title: &str, command: &[String]) -> bool {
    let arguments: Vec<&str> = command.iter().flat_map(|a| words(a)).collect();
    if arguments.is_empty() {
        return false;
    }
    let name = process_arguments::command_name(command);
    let script = arguments
        .iter()
        .position(|argument| process_arguments::program_name(argument) == name)
        .unwrap_or(0);
    let unquoted: String = pieces_where(title, |mark| matches!(mark, "\"" | "'")).collect();
    let whole = words(&unquoted);
    let chained_text = unquoted.replace(';', " && ");
    let chained = words(&chained_text);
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

// Names only Latin and Greek letters and digits, since the crate carries no Unicode name table: `π` spells "pi",
// the one agent known to sign its title.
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
    let colon = clusters(title)
        .zip(clusters(title).skip(1))
        .find(|((_, mark), (_, space))| *mark == ":" && *space == " ");
    match colon {
        Some(((at, _), _)) if names.contains(&plain(&title[..at])) => title[at + 2..].to_string(),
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
    let lowered = lowercased(text);
    let words: Vec<&str> =
        pieces_where(&lowered, |cluster| !is_letter_or_number(cluster)).collect();
    words.join(" ")
}
