//! Linux XDG base directories for ZenTerm, resolved from injected environment, home and uid.

use std::path::{Path, PathBuf};

use crate::control::ControlEndpoint;

/// The folder name ZenTerm takes under each XDG base directory.
pub const APP_DIR_NAME: &str = "zen-term";

pub const CONFIG_HOME_KEY: &str = "XDG_CONFIG_HOME";
pub const STATE_HOME_KEY: &str = "XDG_STATE_HOME";
pub const RUNTIME_DIR_KEY: &str = "XDG_RUNTIME_DIR";

/// ZenTerm's config, state and runtime folders on Linux.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct XdgPaths {
    pub config: PathBuf,
    pub state: PathBuf,
    pub runtime: PathBuf,
}

impl XdgPaths {
    /// Reads each base directory through `env`; an unset, empty or relative value takes the XDG fallback.
    pub fn resolve(env: impl Fn(&str) -> Option<String>, home: &Path, uid: u32) -> Self {
        Self {
            config: base(&env, CONFIG_HOME_KEY)
                .unwrap_or_else(|| home.join(".config"))
                .join(APP_DIR_NAME),
            state: base(&env, STATE_HOME_KEY)
                .unwrap_or_else(|| home.join(".local/state"))
                .join(APP_DIR_NAME),
            runtime: runtime_dir(&env, uid),
        }
    }

    /// `<config>/config`, the general config file.
    pub fn config_file(&self) -> PathBuf {
        self.config.join("config")
    }

    /// `<runtime>/control.<flavor>.sock`.
    pub fn control_socket(&self, flavor: &str) -> PathBuf {
        self.runtime.join(control_socket_name(flavor))
    }
}

/// `$XDG_RUNTIME_DIR/zen-term`, or `/tmp/zen-term-<uid>` when the variable is unset, empty or relative.
/// The fallback sits in shared `/tmp`: a caller trusts a socket there only if `uid` owns it.
pub fn runtime_dir(env: impl Fn(&str) -> Option<String>, uid: u32) -> PathBuf {
    base(&env, RUNTIME_DIR_KEY)
        .map(|dir| dir.join(APP_DIR_NAME))
        .unwrap_or_else(|| PathBuf::from(format!("/tmp/{APP_DIR_NAME}-{uid}")))
}

pub fn control_socket_name(flavor: &str) -> String {
    format!(
        "{}{flavor}{}",
        ControlEndpoint::FILE_NAME_PREFIX,
        ControlEndpoint::FILE_NAME_SUFFIX
    )
}

// The XDG spec says a relative path in these variables is invalid and must be ignored.
fn base(env: &impl Fn(&str) -> Option<String>, key: &str) -> Option<PathBuf> {
    env(key)
        .filter(|value| !value.is_empty())
        .map(PathBuf::from)
        .filter(|path| path.is_absolute())
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::collections::HashMap;

    fn env(pairs: &[(&str, &str)]) -> impl Fn(&str) -> Option<String> {
        let map: HashMap<String, String> = pairs
            .iter()
            .map(|(k, v)| (k.to_string(), v.to_string()))
            .collect();
        move |key| map.get(key).cloned()
    }

    fn home() -> &'static Path {
        Path::new("/home/ada")
    }

    #[test]
    fn set_variables_take_the_app_folder_under_each_base() {
        let paths = XdgPaths::resolve(
            env(&[
                ("XDG_CONFIG_HOME", "/cfg"),
                ("XDG_STATE_HOME", "/st"),
                ("XDG_RUNTIME_DIR", "/run/user/1000"),
            ]),
            home(),
            1000,
        );
        assert_eq!(paths.config, PathBuf::from("/cfg/zen-term"));
        assert_eq!(paths.state, PathBuf::from("/st/zen-term"));
        assert_eq!(paths.runtime, PathBuf::from("/run/user/1000/zen-term"));
        assert_eq!(paths.config_file(), PathBuf::from("/cfg/zen-term/config"));
    }

    #[test]
    fn unset_variables_fall_back_to_home_and_tmp() {
        let paths = XdgPaths::resolve(env(&[]), home(), 1000);
        assert_eq!(paths.config, PathBuf::from("/home/ada/.config/zen-term"));
        assert_eq!(
            paths.state,
            PathBuf::from("/home/ada/.local/state/zen-term")
        );
        assert_eq!(paths.runtime, PathBuf::from("/tmp/zen-term-1000"));
    }

    #[test]
    fn empty_and_relative_variables_count_as_unset() {
        let paths = XdgPaths::resolve(
            env(&[
                ("XDG_CONFIG_HOME", ""),
                ("XDG_STATE_HOME", "relative/state"),
                ("XDG_RUNTIME_DIR", ""),
            ]),
            home(),
            501,
        );
        assert_eq!(paths.config, PathBuf::from("/home/ada/.config/zen-term"));
        assert_eq!(
            paths.state,
            PathBuf::from("/home/ada/.local/state/zen-term")
        );
        assert_eq!(paths.runtime, PathBuf::from("/tmp/zen-term-501"));
        assert_eq!(
            runtime_dir(env(&[("XDG_RUNTIME_DIR", "run/user/1")]), 7),
            PathBuf::from("/tmp/zen-term-7")
        );
    }

    #[test]
    fn control_socket_is_named_so_discovery_accepts_it() {
        let paths = XdgPaths::resolve(env(&[("XDG_RUNTIME_DIR", "/run/user/1000")]), home(), 1000);
        let socket = paths.control_socket("app");
        assert_eq!(
            socket,
            PathBuf::from("/run/user/1000/zen-term/control.app.sock")
        );
        let name = socket.file_name().unwrap().to_str().unwrap();
        assert!(ControlEndpoint::is_socket_file_name(name));
        assert!(ControlEndpoint::is_socket_file_name(&control_socket_name(
            "4242"
        )));
    }
}
