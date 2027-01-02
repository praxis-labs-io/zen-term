use super::*;
use std::fs;
use std::os::unix::fs::PermissionsExt;
use std::path::PathBuf;
use std::process::Command;

const HOME: &str = "/home/deploy";
const RESOURCES: &str = "/home/deploy/ghostty";

struct Folder(PathBuf);

impl Folder {
    fn new() -> Self {
        let folder = std::env::temp_dir().join(format!("zt-shells-{}", uuid::Uuid::new_v4()));
        fs::create_dir(&folder).unwrap();
        Self(folder)
    }

    fn path(&self) -> String {
        self.0.to_str().unwrap().to_string()
    }

    fn add(&self, file: &str, text: &str) -> PathBuf {
        let path = self.0.join(file);
        fs::create_dir_all(path.parent().unwrap()).unwrap();
        fs::write(&path, text).unwrap();
        path
    }
}

impl Drop for Folder {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

fn words(line: &str) -> Vec<String> {
    line.split_whitespace().map(str::to_string).collect()
}

fn vars(pairs: &[(&str, &str)]) -> HashMap<String, String> {
    pairs
        .iter()
        .map(|(key, value)| (key.to_string(), value.to_string()))
        .collect()
}

fn machine(os: Option<&str>, integration: Option<&str>) -> MachineFacts {
    MachineFacts {
        home: Some(HOME.to_string()),
        shell: Some(words("/usr/bin/zsh")),
        integration: integration.map(str::to_string),
        os: os.map(str::to_string),
        ..MachineFacts::default()
    }
}

fn elsewhere(line: &str, on: &MachineFacts) -> ShellIntegrationLaunch {
    shell_integration_launch(&words(line), on, None, None)
}

fn here(line: &str, on: &MachineFacts, env: &[(&str, &str)]) -> ShellIntegrationLaunch {
    shell_integration_launch(
        &words(line),
        on,
        Some(vars(env)),
        Some("/App/bin".to_string()),
    )
}

fn value<'a>(launch: &'a ShellIntegrationLaunch, key: &str) -> Option<&'a str> {
    launch.environment.get(key).map(String::as_str)
}

#[test]
fn a_shell_on_this_machine_finds_the_apps_binaries_on_its_path() {
    let mac = machine(Some("macos"), None);
    let launch = here("/bin/zsh -l", &mac, &[("PATH", "/usr/bin:/bin")]);
    assert_eq!(value(&launch, "GHOSTTY_BIN_DIR"), Some("/App/bin"));
    assert_eq!(value(&launch, "PATH"), Some("/usr/bin:/bin:/App/bin"));
}

#[test]
fn a_shell_on_another_machine_gets_no_path_and_the_binaries_its_server_reports() {
    let mut mac = machine(None, Some(RESOURCES));
    let launch = elsewhere("/usr/bin/zsh -l", &mac);
    assert_eq!(value(&launch, "PATH"), None);
    assert_eq!(value(&launch, "GHOSTTY_BIN_DIR"), None);
    assert_eq!(
        value(&launch, "ZDOTDIR"),
        Some("/home/deploy/ghostty/shell-integration/zsh")
    );
    assert_eq!(value(&launch, "TERMINFO"), Some("/home/deploy/terminfo"));
    mac.bin = Some("/There/bin".to_string());
    let launch = elsewhere("/usr/bin/zsh -l", &mac);
    assert_eq!(value(&launch, "GHOSTTY_BIN_DIR"), Some("/There/bin"));
}

#[test]
fn apples_bash_runs_unchanged() {
    for os in [None, Some("macos")] {
        let launch = elsewhere("/bin/bash -l", &machine(os, Some(RESOURCES)));
        assert_eq!(launch.shell, None, "{os:?}");
        assert_eq!(launch.argv, words("/bin/bash -l"));
        assert_eq!(value(&launch, "ENV"), None);
        assert_eq!(value(&launch, "TERM"), Some("xterm-256color"));
    }
}

#[test]
fn a_linux_bash_launch_preserves_settings_and_checks_the_startup_file_on_the_machine() {
    let home = Folder::new();
    let bash = home.add(
        "bash",
        r#"#!/bin/sh
printf '%s\n' "$1" "$HISTFILE" "${GHOSTTY_BASH_ENV-$ENV}"
if [ "${GHOSTTY_BASH_INJECT-}" = 1 ]; then . "$ENV"; fi
"#,
    );
    fs::set_permissions(&bash, fs::Permissions::from_mode(0o755)).unwrap();
    let on = machine(Some("linux"), Some(&home.path()));
    let launch = elsewhere(&format!("{} -l", bash.display()), &on);
    let printed = || {
        let output = Command::new(&launch.argv[0])
            .args(&launch.argv[1..])
            .env_clear()
            .envs([("ENV", "/user-env"), ("HISTFILE", "/user-history")])
            .envs([("HOME", HOME), ("PATH", "/bin:/usr/bin")])
            .envs(&launch.environment)
            .output()
            .unwrap();
        assert!(output.status.success(), "{output:?}");
        String::from_utf8(output.stdout).unwrap()
    };
    assert_eq!(printed(), "-l\n/user-history\n/user-env\n");
    home.add(BASH_INTEGRATION, "printf 'startup sourced\\n'\n");
    assert_eq!(
        printed(),
        "--posix\n/user-history\n/user-env\nstartup sourced\n"
    );
}

#[test]
fn a_linux_machine_takes_terminfo_from_its_fact_and_a_mac_from_its_app() {
    let with_terminfo = |os, integration| MachineFacts {
        terminfo: Some("/home/deploy/.terminfo".to_string()),
        ..machine(os, integration)
    };
    let terminfo =
        |on: &MachineFacts| value(&elsewhere("/usr/bin/zsh", on), "TERMINFO").map(str::to_string);
    let fact = Some("/home/deploy/.terminfo".to_string());
    assert_eq!(
        terminfo(&with_terminfo(Some("linux"), Some(RESOURCES))),
        fact
    );
    assert_eq!(terminfo(&with_terminfo(Some("linux"), None)), fact);
    assert_eq!(terminfo(&machine(Some("linux"), Some(RESOURCES))), None);
    assert_eq!(
        terminfo(&with_terminfo(Some("macos"), Some(RESOURCES))),
        Some("/home/deploy/terminfo".to_string())
    );
}

#[test]
fn bash_keeps_its_history_in_the_machines_home() {
    let launch = elsewhere("/usr/bin/bash -l", &machine(None, Some(RESOURCES)));
    assert_eq!(launch.shell, Some(IntegratedShell::Bash));
    assert_eq!(launch.argv, words("/usr/bin/bash --posix -l"));
    assert_eq!(
        value(&launch, "HISTFILE"),
        Some("/home/deploy/.bash_history")
    );
    assert_eq!(
        value(&launch, "ENV"),
        Some("/home/deploy/ghostty/shell-integration/bash/ghostty.bash")
    );
}

#[test]
fn this_machines_own_values_are_kept() {
    let folder = Folder::new();
    folder.add(BASH_INTEGRATION, "");
    folder.add("shell-integration/zsh/ghostty-integration", "");
    let r = folder.path();
    let mac = machine(None, Some(&r));
    let inherited = [
        ("ZDOTDIR", "/z"),
        ("ENV", "/e"),
        ("XDG_DATA_DIRS", "/d"),
        ("MANPATH", "/m"),
        ("HISTFILE", "/h"),
    ];
    let zsh = here("zsh", &mac, &inherited);
    assert_eq!(value(&zsh, "GHOSTTY_ZSH_ZDOTDIR"), Some("/z"));
    assert_eq!(
        value(&zsh, "MANPATH"),
        Some(format!("/m:{r}/../man").as_str())
    );
    let bash = here("bash", &mac, &inherited);
    assert_eq!(value(&bash, "GHOSTTY_BASH_ENV"), Some("/e"));
    assert_eq!(value(&bash, "HISTFILE"), None);
    let fish = here("fish", &mac, &inherited);
    assert_eq!(
        value(&fish, "XDG_DATA_DIRS"),
        Some(format!("{r}/shell-integration:/d:{r}/..").as_str())
    );
}

#[test]
fn a_missing_integration_on_this_machine_runs_the_shell_unchanged() {
    let missing = machine(None, Some("/missing/ghostty"));
    for shell in ["zsh", "bash", "fish", "nu"] {
        let launch = here(shell, &missing, &[("ZDOTDIR", "/z")]);
        assert_eq!(launch.shell, None, "{shell}");
        assert_eq!(launch.argv, [shell]);
        for key in ["ZDOTDIR", "ENV", "GHOSTTY_SHELL_INTEGRATION_XDG_DIR"] {
            assert_eq!(value(&launch, key), None, "{shell}");
        }
        assert_eq!(value(&launch, "TERM"), Some("xterm-256color"));
    }
}

#[test]
fn another_machines_data_and_manual_folders_are_extended_from_their_defaults() {
    let fish = elsewhere("fish", &machine(None, Some(RESOURCES)));
    assert_eq!(
        value(&fish, "XDG_DATA_DIRS"),
        Some(
            "/home/deploy/ghostty/shell-integration:/usr/local/share:/usr/share:/home/deploy/ghostty/.."
        )
    );
    assert_eq!(
        value(&fish, "MANPATH"),
        Some(":/home/deploy/ghostty/../man")
    );
}

#[test]
fn a_machine_with_no_integration_runs_the_shell_plain() {
    for shell in ["zsh", "bash", "fish", "nu"] {
        let launch = elsewhere(shell, &machine(None, None));
        assert_eq!(launch.shell, None, "{shell}");
        assert_eq!(launch.argv, [shell]);
        assert_eq!(launch.environment, HashMap::new(), "{shell}");
    }
}

#[test]
fn a_machines_default_shell_is_the_one_its_server_starts() {
    let facts =
        |reported: serde_json::Value| serde_json::from_value::<MachineFacts>(reported).unwrap();
    let shell = |reported| facts(reported).default_shell();
    let linux =
        serde_json::json!({"shell": ["/bin/bash"], "configured_shell": null, "version": "1"});
    assert_eq!(shell(linux), Some(words("/bin/bash")));
    let named = serde_json::json!({"shell": ["/bin/zsh", "-l"], "configured_shell": ["fish"]});
    assert_eq!(shell(named), Some(words("fish -l")));
    let arguments =
        serde_json::json!({"shell": ["/bin/zsh", "-l"], "configured_shell": ["fish", "-i"]});
    assert_eq!(shell(arguments), Some(words("fish -i")));
    assert_eq!(shell(serde_json::json!({"shell": null})), None);
}
