// Where a page keeps its cookies and site data: one WebKit network session per store key, each in its own folder.

use std::{cell::RefCell, collections::HashMap, fs, os::unix::fs::DirBuilderExt, path::Path};
use webkit6::{CookiePersistentStorage, NetworkSession, TLSErrorsPolicy};

// A folder name holds at most 255 bytes, and each key byte takes two.
const MAX_KEY_BYTES: usize = 120;
const DEFAULT_FOLDER: &str = "default";
const PAGES_FOLDER: &str = "zen-term/pages";

thread_local! {
    static SESSIONS: RefCell<HashMap<String, NetworkSession>> = RefCell::default();
}

/// The folder under the pages folder that keeps the site data of store `key`, none being the default store. Each key
/// spells a different name of hex digits, so no key reaches outside the pages folder or shares another's. `None` for
/// a key too long to name a folder.
pub fn folder_name(key: Option<&str>) -> Option<String> {
    let Some(key) = key else {
        return Some(DEFAULT_FOLDER.into());
    };
    if key.len() > MAX_KEY_BYTES {
        return None;
    }
    let hex: String = key.bytes().map(|byte| format!("{byte:02x}")).collect();
    Some(format!("key-{hex}"))
}

/// The session every page of store `key` shares, made on first use. A key too long for a folder takes a session that
/// keeps nothing on disk.
pub fn session(key: Option<&str>) -> NetworkSession {
    let Some(folder) = folder_name(key) else {
        eprintln!(
            "page: a store key of {} bytes names no folder, so its page keeps no site data",
            key.map_or(0, str::len)
        );
        return NetworkSession::new_ephemeral();
    };
    SESSIONS.with_borrow_mut(|sessions| {
        sessions
            .entry(folder.clone())
            .or_insert_with(|| {
                let data = gtk4::glib::user_data_dir().join(PAGES_FOLDER).join(&folder);
                let cache = gtk4::glib::user_cache_dir()
                    .join(PAGES_FOLDER)
                    .join(&folder);
                persistent(&data, &cache).unwrap_or_else(|e| {
                    eprintln!(
                        "page: {}: {e}, so its page keeps no site data",
                        data.display()
                    );
                    NetworkSession::new_ephemeral()
                })
            })
            .clone()
    })
}

fn persistent(data: &Path, cache: &Path) -> std::io::Result<NetworkSession> {
    let mut folders = fs::DirBuilder::new();
    folders.recursive(true).mode(0o700);
    folders.create(data)?;
    folders.create(cache)?;
    let utf8 = |path: &Path| {
        path.to_str()
            .map(str::to_string)
            .ok_or_else(|| std::io::Error::other("the folder's path is not UTF-8"))
    };
    let session = NetworkSession::new(Some(&utf8(data)?), Some(&utf8(cache)?));
    session.set_persistent_credential_storage_enabled(false);
    session.set_tls_errors_policy(TLSErrorsPolicy::Fail);
    if let Some(cookies) = session.cookie_manager() {
        let file = data.join("cookies.sqlite");
        cookies.set_persistent_storage(&utf8(&file)?, CookiePersistentStorage::Sqlite);
    }
    Ok(session)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_default_store_has_its_own_folder() {
        assert_eq!(folder_name(None).as_deref(), Some("default"));
    }

    #[test]
    fn a_key_spells_a_folder_of_hex_digits_that_never_leaves_the_pages_folder() {
        let named = folder_name(Some("zen.agent-page-store:9:../../x:local")).unwrap();
        assert!(named.starts_with("key-"));
        assert!(named["key-".len()..].bytes().all(|b| b.is_ascii_hexdigit()));
        assert_ne!(folder_name(Some("default")).as_deref(), Some("default"));
    }

    #[test]
    fn two_keys_never_share_a_folder() {
        let keys = ["a", "ab", "b", "\u{e9}", "e\u{301}", "zen.page-store:air"];
        let mut folders: Vec<String> = keys.iter().map(|k| folder_name(Some(k)).unwrap()).collect();
        folders.sort();
        folders.dedup();
        assert_eq!(folders.len(), keys.len());
    }

    #[test]
    fn a_key_too_long_for_a_folder_names_none() {
        assert!(folder_name(Some(&"a".repeat(MAX_KEY_BYTES))).is_some());
        assert_eq!(folder_name(Some(&"a".repeat(MAX_KEY_BYTES + 1))), None);
    }
}
