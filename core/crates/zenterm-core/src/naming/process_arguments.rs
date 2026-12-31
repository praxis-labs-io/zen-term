// A program's name and role from its argv, whichever machine it runs on.

use crate::characters::{clusters, find, lowercased, pieces_where, starts_with};

/// The program an argv entry names: its last path part, without the `-` a login shell's argv[0] starts with.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn program_name(argument: &str) -> Option<String> {
    let last = pieces_where(argument, |cluster| cluster == "/")
        .last()
        .unwrap_or("");
    let name = if starts_with(last, "-") {
        &last[1..]
    } else {
        last
    };
    (!name.is_empty()).then(|| name.to_string())
}

/// The script an interpreter runs, which is the first argument that is not a flag. `None` for any other program.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn script_name(arguments: &[String]) -> Option<String> {
    match invocation(arguments) {
        Invocation::Script(name) => Some(name),
        _ => None,
    }
}

/// The script an interpreter runs, else the program `arguments` start.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn command_name(arguments: &[String]) -> Option<String> {
    script_name(arguments).or_else(|| program_name(arguments.first()?))
}

/// Whether `arguments` start a shell at a prompt: a prompt too, not a job.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn is_interactive_shell(arguments: &[String]) -> bool {
    let Some(program) = arguments.first().and_then(|first| program_name(first)) else {
        return false;
    };
    SHELLS.contains(&without_version(&lowercased(&program)).as_str())
        && invocation(arguments) == Invocation::Interactive
}

/// `program` without a version suffix: `python3.12` runs as `python`.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn without_version(program: &str) -> String {
    let is_version =
        |cluster: &str| cluster == "." || cluster.chars().next().is_some_and(char::is_numeric);
    let end = clusters(program)
        .filter(|(_, cluster)| !is_version(cluster))
        .last()
        .map_or(0, |(at, cluster)| at + cluster.len());
    program[..end].to_string()
}

#[derive(Debug, PartialEq, Eq)]
enum Invocation {
    NotAnInterpreter,
    Script(String),
    InlineCode,
    Interactive,
    Unknown,
}

const SHELLS: [&str; 8] = ["bash", "sh", "zsh", "dash", "fish", "ksh", "tcsh", "csh"];
const INTERPRETERS: [&str; 4] = ["python", "node", "ruby", "perl"];
const LONG_INLINE_CODE_FLAGS: [&str; 3] = ["--eval", "--print", "--command"];

fn inline_code_letters(interpreter: &str) -> &'static [&'static str] {
    match interpreter {
        "bash" | "sh" | "zsh" | "dash" | "fish" | "ksh" | "tcsh" | "csh" | "python" => &["c"],
        "perl" => &["e", "E"],
        "ruby" => &["e"],
        "node" => &["e", "p"],
        _ => &[],
    }
}

// The argument after these is their value (`python -W ignore`, `bash --rcfile`), never the script.
fn value_flags(interpreter: &str) -> &'static [&'static str] {
    match interpreter {
        "bash" => &["-o", "-O", "--rcfile", "--init-file"],
        "sh" | "zsh" | "dash" | "ksh" => &["-o"],
        "fish" => &["-C", "--init-command"],
        "python" => &["-W", "-X"],
        "node" => &["-r", "--require"],
        "ruby" => &["-I", "-r"],
        _ => &[],
    }
}

fn invocation(arguments: &[String]) -> Invocation {
    let Some(program) = arguments.first().and_then(|first| program_name(first)) else {
        return Invocation::NotAnInterpreter;
    };
    let interpreter = without_version(&lowercased(&program));
    let interpreter = interpreter.as_str();
    if !SHELLS.contains(&interpreter) && !INTERPRETERS.contains(&interpreter) {
        return Invocation::NotAnInterpreter;
    }
    let code_letters = inline_code_letters(interpreter);
    let takes_value = value_flags(interpreter);
    let mut skips_value = false;
    let mut names_module = false;
    for argument in &arguments[1..] {
        if names_module {
            return program_name(argument).map_or(Invocation::Unknown, Invocation::Script);
        }
        if skips_value {
            skips_value = false;
            continue;
        }
        if argument == "-m" && interpreter == "python" {
            names_module = true;
            continue;
        }
        if argument == "--" {
            continue;
        }
        if starts_with(argument, "--") {
            let flag = &argument[..find(argument, "=").unwrap_or(argument.len())];
            if LONG_INLINE_CODE_FLAGS.contains(&flag) {
                return Invocation::InlineCode;
            }
            skips_value = takes_value.contains(&argument.as_str());
            continue;
        }
        if starts_with(argument, "-") && argument.len() > 1 {
            if clusters(&argument[1..]).any(|(_, cluster)| code_letters.contains(&cluster)) {
                return Invocation::InlineCode;
            }
            skips_value = takes_value.contains(&argument.as_str());
            continue;
        }
        if !clusters(argument).any(|(_, cluster)| matches!(cluster, "/" | ".")) {
            return Invocation::Unknown;
        }
        return program_name(argument).map_or(Invocation::Unknown, Invocation::Script);
    }
    Invocation::Interactive
}
