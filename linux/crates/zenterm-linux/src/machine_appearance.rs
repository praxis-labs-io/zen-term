// The display name and icon each machine has on this computer, the Mac's `MachineAppearance`, apart from its server's name.

use serde::{Deserialize, Serialize};
use std::{
    collections::BTreeMap,
    fs, io,
    path::{Path, PathBuf},
    sync::atomic::{AtomicU64, Ordering},
};

/// What the server this app connects to is called when it has no display name.
pub const THIS_MACHINE: &str = "This Machine";

// The Mac keys this Mac as `this-mac`, since a machine has an id only once another one lists it.
const THIS_MACHINE_KEY: &str = "this-machine";
const FILE: &str = "machines.json";

// The Mac's `MachineAppearance.load` defaults, in its SF Symbol names.
const THIS_MACHINE_ICON: &str = "laptopcomputer";
const PEER_ICON: &str = "desktopcomputer";

#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
struct Appearance {
    #[serde(default)]
    name: String,
    #[serde(
        default,
        deserialize_with = "symbol",
        skip_serializing_if = "Option::is_none"
    )]
    icon: Option<String>,
}

// The Mac reads the icon with `as? String`, so a value of another type reads as no icon and keeps the file's names.
fn symbol<'de, D: serde::Deserializer<'de>>(value: D) -> Result<Option<String>, D::Error> {
    let value = serde_json::Value::deserialize(value)?;
    Ok(value.as_str().map(str::to_string))
}

/// Each machine's display name and icon, by machine id. `None` is the server this app connects to.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct MachineAppearances {
    by_key: BTreeMap<String, Appearance>,
}

/// The name a machine shows without a display name: its server's name, or This Machine.
pub fn default_title(server_name: Option<&str>) -> &str {
    server_name.unwrap_or(THIS_MACHINE)
}

/// Where the display names are kept in the app's XDG state folder.
pub fn file(state: &Path) -> PathBuf {
    state.join(FILE)
}

/// The icon machine `id` shows until one is saved, as the Mac's SF Symbol name.
pub fn default_icon(id: Option<&str>) -> &'static str {
    if id.is_none() {
        THIS_MACHINE_ICON
    } else {
        PEER_ICON
    }
}

fn key(id: Option<&str>) -> &str {
    id.unwrap_or(THIS_MACHINE_KEY)
}

impl MachineAppearances {
    /// Reads `path`. A missing file holds no names; a damaged one is reported on stderr and holds none.
    pub fn load(path: &Path) -> Self {
        let error = match fs::read(path) {
            Err(error) if error.kind() == io::ErrorKind::NotFound => return Self::default(),
            Err(error) => error.to_string(),
            Ok(bytes) => match serde_json::from_slice(&bytes) {
                Ok(by_key) => return Self { by_key },
                Err(error) => error.to_string(),
            },
        };
        eprintln!("Machine names not read from {}: {error}", path.display());
        Self::default()
    }

    /// Writes every name to `path`, replacing the file whole.
    pub fn save(&self, path: &Path) -> io::Result<()> {
        static WRITES: AtomicU64 = AtomicU64::new(0);
        if let Some(folder) = path.parent() {
            fs::create_dir_all(folder)?
        }
        let bytes = serde_json::to_vec_pretty(&self.by_key).map_err(io::Error::other)?;
        let n = WRITES.fetch_add(1, Ordering::Relaxed);
        let tmp = path.with_file_name(format!(".{FILE}-{}-{n}", std::process::id()));
        let written = fs::write(&tmp, bytes).and_then(|()| fs::rename(&tmp, path));
        if written.is_err() {
            let _ = fs::remove_file(&tmp);
        }
        written
    }

    /// The display name a person gave machine `id`, or "" when it has none.
    pub fn name(&self, id: Option<&str>) -> &str {
        self.by_key.get(key(id)).map_or("", |a| a.name.as_str())
    }

    /// Gives machine `id` the display name `name`, trimmed, and keeps its icon. An empty name brings the default back.
    pub fn set_name(&mut self, id: Option<&str>, name: &str) {
        let entry = self.by_key.entry(key(id).into()).or_default();
        entry.name = name.trim().into();
        self.prune(id)
    }

    /// The icon machine `id` shows, as the Mac's SF Symbol name: the one saved for it, else the Mac's default.
    pub fn icon(&self, id: Option<&str>) -> &str {
        let saved = self.by_key.get(key(id)).and_then(|a| a.icon.as_deref());
        saved.unwrap_or(default_icon(id))
    }

    fn prune(&mut self, id: Option<&str>) {
        if self.by_key.get(key(id)) == Some(&Appearance::default()) {
            self.by_key.remove(key(id));
        }
    }

    /// The name machine `id` shows: its display name, else `default_title(server_name)`.
    pub fn title(&self, id: Option<&str>, server_name: Option<&str>) -> String {
        match self.name(id) {
            "" => default_title(server_name).into(),
            name => name.into(),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn folder() -> PathBuf {
        static N: AtomicU64 = AtomicU64::new(0);
        let n = N.fetch_add(1, Ordering::Relaxed);
        let dir = std::env::temp_dir().join(format!("zen-machines-{}-{n}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        dir
    }

    #[test]
    fn a_machine_without_a_name_shows_its_servers_name_or_this_machine() {
        let names = MachineAppearances::default();
        assert_eq!(
            names.title(Some("core-air"), Some("omakase-air")),
            "omakase-air"
        );
        assert_eq!(names.title(None, None), "This Machine");
        assert_eq!(names.name(Some("core-air")), "");
    }

    #[test]
    fn a_display_name_replaces_the_default_and_clearing_it_brings_the_default_back() {
        let mut names = MachineAppearances::default();
        names.set_name(Some("core-air"), "Air");
        names.set_name(None, "Desk");
        assert_eq!(names.title(Some("core-air"), Some("omakase-air")), "Air");
        assert_eq!(names.title(None, None), "Desk");
        names.set_name(Some("core-air"), "");
        names.set_name(None, "   ");
        assert_eq!(
            names.title(Some("core-air"), Some("omakase-air")),
            "omakase-air"
        );
        assert_eq!(names.title(None, None), "This Machine");
        assert_eq!(names, MachineAppearances::default());
    }

    #[test]
    fn an_icon_of_another_type_reads_as_none_and_keeps_every_name() {
        let dir = folder();
        let path = file(&dir);
        fs::create_dir_all(&dir).unwrap();
        fs::write(
            &path,
            br#"{"core-air": {"name": "Air", "icon": 5}, "this-machine": {"name": "Desk"}}"#,
        )
        .unwrap();
        let names = MachineAppearances::load(&path);
        assert_eq!(names.name(Some("core-air")), "Air");
        assert_eq!(names.name(None), "Desk");
        assert_eq!(names.icon(Some("core-air")), "desktopcomputer");
        fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn an_icon_survives_a_rename_and_a_cleared_name_and_defaults_by_machine() {
        let dir = folder();
        let path = file(&dir);
        fs::create_dir_all(&dir).unwrap();
        assert_eq!(MachineAppearances::default().icon(None), "laptopcomputer");
        assert_eq!(
            MachineAppearances::default().icon(Some("core-air")),
            "desktopcomputer"
        );
        fs::write(&path, br#"{"core-air": {"name": "", "icon": "macmini"}}"#).unwrap();
        let mut names = MachineAppearances::load(&path);
        names.set_name(Some("core-air"), "Air");
        names.set_name(Some("core-air"), "");
        assert_eq!(names.icon(Some("core-air")), "macmini");
        assert_eq!(names.name(Some("core-air")), "");
        names.save(&path).unwrap();
        assert_eq!(
            MachineAppearances::load(&path).icon(Some("core-air")),
            "macmini"
        );
        fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn a_display_name_is_trimmed() {
        let mut names = MachineAppearances::default();
        names.set_name(Some("core-xps"), "  XPS \n");
        assert_eq!(names.name(Some("core-xps")), "XPS");
    }

    #[test]
    fn a_display_name_follows_the_id_through_a_server_rename() {
        let mut names = MachineAppearances::default();
        names.set_name(Some("core-pro"), "Pro");
        assert_eq!(names.title(Some("core-pro"), Some("omakase-pro-2")), "Pro");
        assert_eq!(
            names.title(Some("core-other"), Some("omakase-pro")),
            "omakase-pro"
        );
    }

    #[test]
    fn display_names_survive_a_restart() {
        let path = file(&folder());
        let mut names = MachineAppearances::default();
        names.set_name(Some("core-air"), "Air");
        names.set_name(None, "Desk");
        names.save(&path).unwrap();
        let reread = MachineAppearances::load(&path);
        assert_eq!(reread, names);
        assert_eq!(reread.title(None, None), "Desk");
        names.set_name(Some("core-air"), "");
        names.save(&path).unwrap();
        assert_eq!(MachineAppearances::load(&path).name(Some("core-air")), "");
        fs::remove_dir_all(path.parent().unwrap()).unwrap();
    }

    #[test]
    fn a_missing_or_damaged_file_holds_no_names_and_the_next_save_replaces_it() {
        let dir = folder();
        let path = file(&dir);
        assert_eq!(
            MachineAppearances::load(&path),
            MachineAppearances::default()
        );
        fs::create_dir_all(&dir).unwrap();
        fs::write(&path, b"{\"core-air\": {\"name\": ").unwrap();
        let mut names = MachineAppearances::load(&path);
        assert_eq!(names, MachineAppearances::default());
        names.set_name(Some("core-air"), "Air");
        names.save(&path).unwrap();
        assert_eq!(
            MachineAppearances::load(&path).name(Some("core-air")),
            "Air"
        );
        fs::write(&path, b"[1, 2]").unwrap();
        assert_eq!(
            MachineAppearances::load(&path),
            MachineAppearances::default()
        );
        fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn a_saved_entry_without_a_name_or_with_unknown_fields_still_reads() {
        let dir = folder();
        let path = file(&dir);
        fs::create_dir_all(&dir).unwrap();
        fs::write(
            &path,
            br#"{"core-air": {"icon": "laptop"}, "this-machine": {"name": "Desk", "icon": "x"}}"#,
        )
        .unwrap();
        let names = MachineAppearances::load(&path);
        assert_eq!(
            names.title(Some("core-air"), Some("omakase-air")),
            "omakase-air"
        );
        assert_eq!(names.title(None, None), "Desk");
        assert_eq!(names.icon(Some("core-air")), "laptop");
        fs::write(&path, br#"{"core-air": {"name": "Air"}}"#).unwrap();
        let names = MachineAppearances::load(&path);
        assert_eq!(names.icon(Some("core-air")), "desktopcomputer");
        fs::write(
            &path,
            br#"{"core-air": {"name": "Air", "icon": "server.rack"}}"#,
        )
        .unwrap();
        let mut renamed = MachineAppearances::load(&path);
        renamed.set_name(Some("core-air"), "Rack");
        renamed.save(&path).unwrap();
        let reread = MachineAppearances::load(&path);
        assert_eq!(
            (reread.name(Some("core-air")), reread.icon(Some("core-air"))),
            ("Rack", "server.rack")
        );
        fs::remove_dir_all(&dir).unwrap();
    }
}
