//! The user's ZenTerm home, `~/.zenterm`, and the writer for the files features keep in it.

mod access_rules;
mod folder;
mod managed_file;

pub use managed_file::{ManagedFileError, write_managed_file};

use std::path::Path;

const ZENTERM_HOME_NAME: &str = ".zenterm";

/// `<home>/.zenterm`, or `None` when `home` is not absolute, which is how an unknown home reads.
/// Reads no disk and no environment, so `home` can be another machine's.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn zenterm_home(home: String) -> Option<String> {
    let home = Path::new(&home);
    home.is_absolute()
        .then(|| home.join(ZENTERM_HOME_NAME).to_string_lossy().into_owned())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_zenterm_home_sits_directly_under_an_absolute_home() {
        for (home, expected) in [
            ("/home/ada", "/home/ada/.zenterm"),
            ("/home/ada/", "/home/ada/.zenterm"),
            ("/Users/Ada Lovelace", "/Users/Ada Lovelace/.zenterm"),
            ("/Users/zoë", "/Users/zoë/.zenterm"),
            ("/", "/.zenterm"),
        ] {
            assert_eq!(zenterm_home(home.into()).as_deref(), Some(expected));
        }
    }

    #[test]
    fn a_home_that_is_not_absolute_has_no_zenterm_home() {
        for home in ["", "ada", "./ada", "../ada", "~", "~/ada"] {
            assert_eq!(zenterm_home(home.into()), None, "{home:?}");
        }
    }
}
