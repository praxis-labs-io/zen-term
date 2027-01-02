//! How a machine's shell starts with Ghostty's shell integration, as libghostty gives a shell it starts itself.

use serde::Deserialize;
use std::collections::{BTreeMap, HashMap};
use std::path::Path;

/// What a terminal's launch takes from the machine it runs on, as that machine's server reports it.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Debug, Clone, Default, PartialEq, Eq, Deserialize)]
#[serde(default)]
pub struct MachineFacts {
    /// Its home folder.
    pub home: Option<String>,
    /// Its account's own shell's argv, as its server starts it when its config names no shell.
    pub shell: Option<Vec<String>>,
    /// The folder holding ghostty's `shell-integration/`. None runs its shells plain, with no prompt marks.
    pub integration: Option<String>,
    /// The folder holding its app's binaries, `zen` among them. None when its server is not inside the app.
    #[cfg_attr(feature = "ffi", uniffi(default = None))]
    pub bin: Option<String>,
    /// Its ZenTerm config's `shell` key followed by its `shell-args`. None when that config names no shell.
    #[cfg_attr(feature = "ffi", uniffi(default = None))]
    pub configured_shell: Option<Vec<String>>,
    /// Its OS as Rust names it: `macos`, `linux`. None from a server too old to say, which runs only on a Mac.
    #[cfg_attr(feature = "ffi", uniffi(default = None))]
    pub os: Option<String>,
    /// The folder holding its compiled `xterm-ghostty` terminfo entry. None when it holds none.
    #[cfg_attr(feature = "ffi", uniffi(default = None))]
    pub terminfo: Option<String>,
}

#[cfg_attr(feature = "ffi", uniffi::export)]
impl MachineFacts {
    pub fn is_mac(&self) -> bool {
        self.os.as_deref().is_none_or(|os| os == "macos")
    }
}

impl MachineFacts {
    /// The argv its server starts when a run names no program: the configured shell, which takes the account shell's
    /// arguments when it has none, else the account's. None when its server reports no shell.
    pub fn default_shell(&self) -> Option<Vec<String>> {
        let account = self.shell.as_deref().filter(|argv| !argv.is_empty())?;
        Some(match self.configured_shell.as_deref() {
            None | Some([]) => account.to_vec(),
            Some([program]) => [std::slice::from_ref(program), &account[1..]].concat(),
            Some(argv) => argv.to_vec(),
        })
    }
}

/// A shell ghostty ships an integration for.
#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum IntegratedShell {
    Bash,
    Elvish,
    Fish,
    Nushell,
    Zsh,
}

/// The argv and environment that let a shell a server starts load ghostty's shell integration and find ghostty's
/// terminfo on that server's machine.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ShellIntegrationLaunch {
    pub argv: Vec<String>,
    /// Variables to set over the machine's own. A caller's own variables go over these, as a surface's do.
    pub environment: HashMap<String, String>,
    /// None when the shell is unknown or its arguments rule integration out: the program runs unchanged.
    pub shell: Option<IntegratedShell>,
}

const BASH_INTEGRATION: &str = "shell-integration/bash/ghostty.bash";

// libghostty's value for the config writer's `shell-integration-features = no-cursor`.
const FEATURES: &str = "path,title";

/// `this_machine` is the caller's environment when `argv` runs on the caller's own machine: the integration extends its
/// values, puts `app_bin` on its `PATH` and is used only where its files exist. None on any other machine, whose
/// environment is unknown here, so the integration extends the defaults and trusts the folders its server reports.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn shell_integration_launch(
    argv: &[String],
    on: &MachineFacts,
    this_machine: Option<HashMap<String, String>>,
    app_bin: Option<String>,
) -> ShellIntegrationLaunch {
    let inherited = |key: &str| this_machine.as_ref()?.get(key).cloned();
    let exists = |path: &str| this_machine.is_none() || Path::new(path).exists();
    let mut env = HashMap::new();
    let mut set = |key: &str, value: Option<String>| {
        if let Some(value) = value {
            env.insert(key.to_string(), value);
        }
    };
    if let (Some(path), Some(bin)) = (inherited("PATH"), app_bin) {
        set("PATH", Some(appending(&bin, &path)));
        set("GHOSTTY_BIN_DIR", Some(bin));
    }
    if this_machine.is_none() {
        set("GHOSTTY_BIN_DIR", on.bin.clone());
    }
    if !on.is_mac() {
        set("TERMINFO", on.terminfo.clone());
    }
    let Some(resources) = on.integration.as_deref() else {
        return ShellIntegrationLaunch {
            argv: argv.to_vec(),
            environment: env,
            shell: None,
        };
    };
    if on.is_mac() {
        let beside = Path::new(resources).parent().unwrap_or(Path::new(""));
        set("TERMINFO", Some(format!("{}/terminfo", beside.display())));
    }
    let data_directories =
        inherited("XDG_DATA_DIRS").unwrap_or_else(|| "/usr/local/share:/usr/share".to_string());
    let data_directories = appending(&format!("{resources}/.."), &data_directories);
    let manuals = inherited("MANPATH").unwrap_or_default();
    set("GHOSTTY_RESOURCES_DIR", Some(resources.to_string()));
    set("GHOSTTY_SHELL_FEATURES", Some(FEATURES.to_string()));
    set("TERM", Some("xterm-256color".to_string()));
    set("COLORTERM", Some("truecolor".to_string()));
    set("XDG_DATA_DIRS", Some(data_directories.clone()));
    set("MANPATH", Some(format!("{manuals}:{resources}/../man")));
    let integration = format!("{resources}/shell-integration");
    let shell = argv.first().and_then(|program| detect(program));
    let command = match shell {
        Some(IntegratedShell::Zsh) => {
            set("GHOSTTY_ZSH_ZDOTDIR", inherited("ZDOTDIR"));
            let folder = format!("{integration}/zsh");
            exists(&folder).then(|| {
                set("ZDOTDIR", Some(folder));
                argv.to_vec()
            })
        }
        Some(
            shell @ (IntegratedShell::Elvish | IntegratedShell::Fish | IntegratedShell::Nushell),
        ) => exists(&integration)
            .then(|| {
                set(
                    "XDG_DATA_DIRS",
                    Some(format!("{integration}:{data_directories}")),
                );
                set("GHOSTTY_SHELL_INTEGRATION_XDG_DIR", Some(integration));
                match shell {
                    IntegratedShell::Nushell => nushell_command(argv),
                    _ => Some(argv.to_vec()),
                }
            })
            .flatten(),
        Some(IntegratedShell::Bash) if !on.is_mac() => {
            let word = |argument: &str| single_quoted(argument, "/bin/sh");
            bash_reexec(argv, false, &word)
                .map(|script| ["/bin/sh", "-c", &script].map(String::from).to_vec())
        }
        Some(IntegratedShell::Bash) => {
            let startup = format!("{resources}/{BASH_INTEGRATION}");
            let bash = exists(&startup).then(|| bash_command(argv, true)).flatten();
            bash.map(|bash| {
                for (key, value) in bash.environment {
                    set(key, Some(value));
                }
                set("GHOSTTY_BASH_ENV", inherited("ENV"));
                set("ENV", Some(startup));
                if let (None, Some(home)) = (inherited("HISTFILE"), &on.home) {
                    set("HISTFILE", Some(format!("{home}/.bash_history")));
                    set("GHOSTTY_BASH_UNEXPORT_HISTFILE", Some("1".to_string()));
                }
                bash.argv
            })
        }
        None => None,
    };
    ShellIntegrationLaunch {
        shell: shell.filter(|_| command.is_some()),
        argv: command.unwrap_or_else(|| argv.to_vec()),
        environment: env,
    }
}

/// The end of a `-c` launch script: shell text that `exec`s `shell_argv`, restaging bash's, zsh's, nu's and elvish's
/// integration, which the script's shell did not pass on. `reader` is the program that reads the script.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn shell_reexec(shell_argv: &[String], on_mac: bool, reader: &str) -> String {
    let word = |argument: &str| shell_word(argument, reader);
    let plain = exec(shell_argv, &word);
    match shell_argv.first().and_then(|program| detect(program)) {
        Some(IntegratedShell::Zsh) => format!(
            r#"if [[ -n "$GHOSTTY_RESOURCES_DIR" ]]; then if [[ -n "${{ZDOTDIR+X}}" ]]; then export GHOSTTY_ZSH_ZDOTDIR="$ZDOTDIR"; fi; export ZDOTDIR="$GHOSTTY_RESOURCES_DIR/shell-integration/zsh"; fi; {plain}"#
        ),
        Some(IntegratedShell::Elvish) => data_directory_restage(&plain) + &plain,
        Some(IntegratedShell::Nushell) => {
            let command = nushell_command(shell_argv).unwrap_or_else(|| shell_argv.to_vec());
            data_directory_restage(&exec(&command, &word)) + &plain
        }
        Some(IntegratedShell::Bash) => bash_reexec(shell_argv, on_mac, &word).unwrap_or(plain),
        Some(IntegratedShell::Fish) | None => plain,
    }
}

/// `text` as one single-quoted word in `shell`'s syntax. fish reads `\\` and `\'` as escapes inside single quotes,
/// where a POSIX shell takes every byte literally.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn single_quoted(text: &str, shell: &str) -> String {
    let escaped = match program_file(shell) {
        "fish" => text.replace('\\', r"\\").replace('\'', r"\'"),
        _ => text.replace('\'', r"'\''"),
    };
    format!("'{escaped}'")
}

fn shell_word(word: &str, shell: &str) -> String {
    let is_plain = |c: char| c.is_ascii_alphanumeric() || "-_./=:,+@%".contains(c);
    if !word.is_empty() && word.chars().all(is_plain) {
        word.to_string()
    } else {
        single_quoted(word, shell)
    }
}

fn exec(argv: &[String], word: &dyn Fn(&str) -> String) -> String {
    let words: Vec<String> = argv.iter().map(|argument| word(argument)).collect();
    format!("exec {}", words.join(" "))
}

fn program_file(path: &str) -> &str {
    let name = Path::new(path).file_name();
    name.and_then(|name| name.to_str()).unwrap_or_default()
}

fn detect(program: &str) -> Option<IntegratedShell> {
    match program_file(program) {
        "bash" => Some(IntegratedShell::Bash),
        "elvish" => Some(IntegratedShell::Elvish),
        "fish" => Some(IntegratedShell::Fish),
        "nu" => Some(IntegratedShell::Nushell),
        "zsh" => Some(IntegratedShell::Zsh),
        _ => None,
    }
}

fn appending(value: &str, current: &str) -> String {
    if current.is_empty() {
        value.to_string()
    } else {
        format!("{current}:{value}")
    }
}

// The sh form of the data folder the launch puts first, where the script's machine has the integration.
fn data_directory_restage(exec: &str) -> String {
    format!(
        r#"if [ -n "${{GHOSTTY_RESOURCES_DIR-}}" ] && [ -d "$GHOSTTY_RESOURCES_DIR/shell-integration" ]; then export GHOSTTY_SHELL_INTEGRATION_XDG_DIR="$GHOSTTY_RESOURCES_DIR/shell-integration"; export XDG_DATA_DIRS="$GHOSTTY_SHELL_INTEGRATION_XDG_DIR${{XDG_DATA_DIRS:+:$XDG_DATA_DIRS}}"; {exec}; fi; "#
    )
}

fn nushell_command(argv: &[String]) -> Option<Vec<String>> {
    let (program, arguments) = argv.split_first()?;
    let mut command = vec![
        program.clone(),
        "--execute".to_string(),
        "use ghostty *".to_string(),
    ];
    for (at, argument) in arguments.iter().enumerate() {
        if argument == "--command" || argument == "--lsp" || is_short_option_with_c(argument) {
            return None;
        }
        command.push(argument.clone());
        if argument == "-" || argument == "--" {
            command.extend_from_slice(&arguments[at + 1..]);
            break;
        }
    }
    Some(command)
}

fn bash_reexec(argv: &[String], on_mac: bool, word: &dyn Fn(&str) -> String) -> Option<String> {
    let bash = bash_command(argv, on_mac)?;
    let startup = format!(r#""$GHOSTTY_RESOURCES_DIR/{BASH_INTEGRATION}""#);
    let exports: String = bash
        .environment
        .iter()
        .map(|(key, value)| format!("export {key}={}; ", word(value)))
        .collect();
    let integrated = exec(&bash.argv, word);
    let plain = exec(argv, word);
    Some(format!(
        r#"if [ -n "${{GHOSTTY_RESOURCES_DIR-}}" ] && [ -f {startup} ] && [ -r {startup} ]; then export GHOSTTY_BASH_ENV="${{ENV-}}"; export ENV={startup}; if ! command printenv HISTFILE >/dev/null; then export HISTFILE="${{HISTFILE-$HOME/.bash_history}}"; export GHOSTTY_BASH_UNEXPORT_HISTFILE=1; fi; {exports}{integrated}; fi; {plain}"#
    ))
}

struct BashCommand {
    argv: Vec<String>,
    environment: BTreeMap<&'static str, String>,
}

fn bash_command(argv: &[String], on_mac: bool) -> Option<BashCommand> {
    let (program, arguments) = argv.split_first()?;
    if on_mac && program == "/bin/bash" {
        return None;
    }
    let mut command = vec![program.clone(), "--posix".to_string()];
    let mut inject = "1".to_string();
    let mut rcfile = None;
    let mut rest = arguments.iter();
    while let Some(argument) = rest.next() {
        match argument.as_str() {
            "--posix" => return None,
            "--norc" | "--noprofile" => inject = format!("{inject} {argument}"),
            "--rcfile" | "--init-file" => rcfile = rest.next().cloned(),
            "-" | "--" => {
                command.push(argument.clone());
                command.extend(rest.by_ref().cloned());
            }
            _ if is_short_option_with_c(argument) => return None,
            _ => command.push(argument.clone()),
        }
    }
    let mut environment = BTreeMap::from([("GHOSTTY_BASH_INJECT", inject)]);
    environment.extend(rcfile.map(|rcfile| ("GHOSTTY_BASH_RCFILE", rcfile)));
    Some(BashCommand {
        argv: command,
        environment,
    })
}

fn is_short_option_with_c(argument: &str) -> bool {
    argument.starts_with('-') && !argument.starts_with("--") && argument.contains('c')
}

#[cfg(test)]
mod tests;
