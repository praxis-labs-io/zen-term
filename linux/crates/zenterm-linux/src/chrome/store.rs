use std::{
    env,
    fs::{self, File},
    io::{self, Write},
    os::unix::fs::{MetadataExt, OpenOptionsExt},
    path::{Path, PathBuf},
};
use zenterm_core::{
    config::{ConfigDiagnostic, GeneralConfig, parse_config},
    keymap::Platform,
    layout::{LayoutDocument, merge_layouts},
    theme::{TerminalTheme, ZEN_INK_NAME},
    xdg::XdgPaths,
};

pub fn paths() -> XdgPaths {
    let home = gtk4::glib::home_dir();
    let uid = fs::metadata("/proc/self").map_or(0, |m| m.uid());
    XdgPaths::resolve(|k| env::var(k).ok(), &home, uid)
}
/// Whether a change the config folder's monitor reports leaves a new config file in place: a finished write, or an
/// editor's move or rename over it. A creation, deletion or move away leaves the file missing or still empty.
pub fn saves_config(
    paths: &XdgPaths,
    event: gtk4::gio::FileMonitorEvent,
    file: &Path,
    other: Option<&Path>,
) -> bool {
    use gtk4::gio::FileMonitorEvent as E;
    let config = paths.config_file();
    let names = |path: Option<&Path>| path == Some(config.as_path());
    match event {
        E::ChangesDoneHint | E::MovedIn => names(Some(file)),
        E::Renamed => names(other),
        _ => false,
    }
}
/// The config file's settings and theme, and the problems its lines reported.
pub fn settings(
    paths: &XdgPaths,
) -> io::Result<(GeneralConfig, TerminalTheme, Vec<ConfigDiagnostic>)> {
    let text = match fs::read_to_string(paths.config_file()) {
        Err(e) if e.kind() == io::ErrorKind::NotFound => String::new(),
        result => result?,
    };
    let home = gtk4::glib::home_dir();
    let parsed = parse_config(&text, None, Platform::Linux, &home.to_string_lossy());
    for diagnostic in &parsed.diagnostics {
        eprintln!("config: {diagnostic:?}");
    }
    let name = parsed.config.theme_name.as_deref().unwrap_or(ZEN_INK_NAME);
    let theme = match TerminalTheme::embedded(name) {
        Some(theme) => theme,
        None => {
            let file = paths.config.join("themes").join(name);
            let text = match fs::read_to_string(&file) {
                Err(e) if e.kind() == io::ErrorKind::NotFound => {
                    fs::read_to_string(file.with_extension("ghostty"))
                }
                result => result,
            };
            match text {
                Ok(text) => TerminalTheme::parse(&text, &TerminalTheme::zen_ink()),
                Err(error) => {
                    eprintln!("Theme {name}: {error}");
                    TerminalTheme::zen_ink()
                }
            }
        }
    };
    Ok((parsed.config, theme, parsed.diagnostics))
}

pub fn empty() -> LayoutDocument {
    LayoutDocument {
        core: None,
        workspaces: vec![],
    }
}

pub trait LayoutStore {
    fn initial(&self, restore: bool) -> LayoutDocument {
        if !restore {
            return empty();
        }
        self.load().unwrap_or_else(|error| {
            eprintln!("Layout not restored: {error}");
            empty()
        })
    }
    fn load(&self) -> io::Result<LayoutDocument>;
    fn save(&self, base: &LayoutDocument, mine: &LayoutDocument) -> io::Result<LayoutDocument>;
}
pub struct LocalStore(pub PathBuf);
impl LayoutStore for LocalStore {
    fn load(&self) -> io::Result<LayoutDocument> {
        match fs::read(self.0.join("layout.json")) {
            Ok(data) => LayoutDocument::decode(&data).map_err(io::Error::other),
            Err(e) if e.kind() == io::ErrorKind::NotFound => Ok(empty()),
            Err(e) => Err(e),
        }
    }
    fn save(&self, base: &LayoutDocument, mine: &LayoutDocument) -> io::Result<LayoutDocument> {
        fs::create_dir_all(&self.0)?;
        let lock = File::options()
            .create(true)
            .truncate(false)
            .write(true)
            .mode(0o600)
            .open(self.0.join("layout.lock"))?;
        lock.lock()?;
        let merged = merge_layouts(base, mine, &self.load()?);
        let bytes = merged.encode().map_err(io::Error::other)?;
        let tmp = self
            .0
            .join(format!(".layout-{}", gtk4::glib::uuid_string_random()));
        let mut file = File::options()
            .write(true)
            .create_new(true)
            .mode(0o600)
            .open(&tmp)?;
        let result = file
            .write_all(&bytes)
            .and_then(|_| file.sync_all())
            .and_then(|_| fs::rename(&tmp, self.0.join("layout.json")));
        if result.is_err() {
            let _ = fs::remove_file(tmp);
        }
        result?;
        Ok(merged)
    }
}
