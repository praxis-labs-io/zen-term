pub mod agents;
mod characters;
pub mod close_stakes;
pub mod commands;
pub mod config;
pub mod config_text;
pub mod control;
pub mod keymap;
pub mod layout;
pub mod naming;
pub mod notices;
pub mod pages;
pub mod panes;
pub mod shells;
pub mod storage;
pub mod tabs;
pub mod theme;
pub mod tokens;
pub mod tool_float;
pub mod workspaces;
pub mod xdg;

#[cfg(feature = "ffi")]
uniffi::setup_scaffolding!();

/// Returns the semantic version of `zenterm-core`.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn core_version() -> String {
    env!("CARGO_PKG_VERSION").to_string()
}

/// The page that files a new issue about ZenTerm.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn new_issue_address() -> String {
    "https://github.com/praxis-labs-io/zen-term/issues/new".to_string()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn core_version_matches_package_version() {
        assert_eq!(core_version(), env!("CARGO_PKG_VERSION"));
    }
}
