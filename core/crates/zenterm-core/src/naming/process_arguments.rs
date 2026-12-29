// A program's name and role from its argv, as the Mac's `ProcessArguments` reads them.

/// The program an argv entry names: its last path part, without the `-` a login shell's argv[0] starts with.
pub fn program_name(argument: &str) -> Option<String> {
    let last = argument
        .split('/')
        .rfind(|part| !part.is_empty())
        .unwrap_or("");
    let name = last.strip_prefix('-').unwrap_or(last);
    (!name.is_empty()).then(|| name.to_string())
}

/// The script an interpreter runs, else the program `arguments` start.
pub fn command_name(arguments: &[String]) -> Option<String> {
    match invocation(arguments) {
        Invocation::Script(name) => Some(name),
        _ => arguments.first().and_then(|first| program_name(first)),
    }
}

/// Whether `arguments` start a shell at a prompt: a prompt too, not a job.
pub fn is_interactive_shell(arguments: &[String]) -> bool {
    let Some(program) = arguments.first().and_then(|first| program_name(first)) else {
        return false;
    };
    SHELLS.contains(&without_version(&program.to_lowercase()).as_str())
        && invocation(arguments) == Invocation::Interactive
}

/// `program` without a version suffix: `python3.12` runs as `python`.
pub fn without_version(program: &str) -> String {
    program
        .trim_end_matches(|c: char| c.is_numeric() || c == '.')
        .to_string()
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

fn inline_code_letters(interpreter: &str) -> &'static [char] {
    match interpreter {
        "bash" | "sh" | "zsh" | "dash" | "fish" | "ksh" | "tcsh" | "csh" | "python" => &['c'],
        "perl" => &['e', 'E'],
        "ruby" => &['e'],
        "node" => &['e', 'p'],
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
    let interpreter = without_version(&program.to_lowercase());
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
        if argument.starts_with("--") {
            let flag = argument.split('=').next().unwrap_or_default();
            if LONG_INLINE_CODE_FLAGS.contains(&flag) {
                return Invocation::InlineCode;
            }
            skips_value = takes_value.contains(&argument.as_str());
            continue;
        }
        if argument.starts_with('-') && argument.chars().count() > 1 {
            if argument[1..].chars().any(|c| code_letters.contains(&c)) {
                return Invocation::InlineCode;
            }
            skips_value = takes_value.contains(&argument.as_str());
            continue;
        }
        if !(argument.contains('/') || argument.contains('.')) {
            return Invocation::Unknown;
        }
        return program_name(argument).map_or(Invocation::Unknown, Invocation::Script);
    }
    Invocation::Interactive
}
