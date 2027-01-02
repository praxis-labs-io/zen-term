// What a page holds of the folders it shows files from: each folder's served address, the load that waits for one,
// and the theme scripts a served document runs. The Mac's are `PageServedFolders` and `PageUserScripts`.

use super::page_folders::{PageFolders, ServedPage};
use std::{
    cell::{Cell, RefCell},
    collections::{BTreeMap, HashMap, HashSet},
    rc::{Rc, Weak},
    sync::atomic::{AtomicU64, Ordering},
};
use webkit6::prelude::*;
use zenterm_core::pages::{
    DOCUMENTS_SCRIPT, THEME_SCRIPT, served_address, served_file, served_folder_of,
};

// The content world the theme script runs in, as the Mac's `PageThemeScript.world`.
pub const THEME_WORLD: &str = "theme";
pub(super) const BASE_STYLESHEET: &str =
    include_str!("../../../../../../macos/Sources/ZenTerm/Resources/page/base.css");
const FILE_STYLESHEET: &str =
    include_str!("../../../../../../macos/Sources/ZenTerm/Resources/page/file.css");

static NEXT_PAGE: AtomicU64 = AtomicU64::new(1);

pub struct Served {
    pub folders: Option<Rc<PageFolders>>,
    pub id: u64,
    pub scripts: webkit6::UserContentManager,
    bases: RefCell<HashMap<String, String>>,
    former: RefCell<HashMap<String, String>>,
    pending: RefCell<Option<(u64, String)>>,
    loads: Cell<u64>,
    theme: RefCell<BTreeMap<String, String>>,
    themes: RefCell<Vec<webkit6::UserScript>>,
}

impl Served {
    pub fn new(folders: Option<Rc<PageFolders>>) -> Self {
        Self {
            folders,
            id: NEXT_PAGE.fetch_add(1, Ordering::Relaxed),
            scripts: webkit6::UserContentManager::new(),
            bases: RefCell::default(),
            former: RefCell::default(),
            pending: RefCell::default(),
            loads: Cell::default(),
            theme: RefCell::default(),
            themes: RefCell::default(),
        }
    }

    /// Starts a load that waits for `folder`, ending any other, and answers its number.
    pub fn begin(&self, folder: &str) -> u64 {
        let load = self.loads.get() + 1;
        self.loads.set(load);
        self.pending.replace(Some((load, folder.to_string())));
        load
    }

    /// Ends the load waiting for a folder, as a load that replaces it does.
    pub fn cancel(&self) {
        self.pending.replace(None);
    }

    pub fn is_serving(&self) -> bool {
        self.pending.borrow().is_some()
    }

    /// Whether `load` is the one that still waits, ending it if so.
    pub fn finish(&self, load: u64) -> bool {
        let current = self
            .pending
            .borrow()
            .as_ref()
            .is_some_and(|(waiting, _)| *waiting == load);
        if current {
            self.pending.replace(None);
        }
        current
    }

    /// The folder `path` is served from: itself for a folder, else the one that holds it.
    pub fn folder_of(path: &str) -> String {
        let is_folder = path.ends_with('/') || std::path::Path::new(path).is_dir();
        let folder = served_folder_of(path.to_string(), is_folder);
        match folder.trim_end_matches('/') {
            "" => "/".into(),
            trimmed => trimmed.into(),
        }
    }

    /// Records that `folder` is served at `base`, and answers the address that serves `path` with its query and
    /// fragment.
    pub fn served(
        &self,
        folder: &str,
        base: &str,
        path: &str,
        query: Option<String>,
        fragment: Option<String>,
    ) -> String {
        self.bases
            .borrow_mut()
            .insert(folder.to_string(), base.to_string());
        self.install();
        served_address(
            path.to_string(),
            folder.to_string(),
            base.to_string(),
            query,
            fragment,
        )
    }

    /// The address that serves what `address`, at a base the server served before it restarted, showed.
    pub fn moved_address(&self, address: &str) -> Option<String> {
        let former = self.former.borrow();
        let (old, folder) = former
            .iter()
            .find(|(old, _)| address.starts_with(old.as_str()))?;
        let base = self.base(folder)?;
        let file = served_file(address.to_string(), old.clone(), folder.clone())?;
        let uri = gtk4::glib::Uri::parse(address, gtk4::glib::UriFlags::ENCODED).ok();
        let query = uri.as_ref().and_then(|uri| uri.query()).map(String::from);
        let fragment = uri
            .as_ref()
            .and_then(|uri| uri.fragment())
            .map(String::from);
        Some(served_address(file, folder.clone(), base, query, fragment))
    }

    /// The served address of `folder`, while the page holds it.
    pub fn base(&self, folder: &str) -> Option<String> {
        self.bases.borrow().get(folder).cloned()
    }

    /// Moves `folder` to `base`, answering the file `shown` showed from it at the old one.
    pub fn moved(&self, folder: &str, base: &str, shown: Option<&str>) -> Option<String> {
        let old = self
            .bases
            .borrow_mut()
            .insert(folder.to_string(), base.to_string())?;
        let mut former = self.former.borrow_mut();
        if old != base {
            former.insert(old.clone(), folder.to_string());
        }
        former.remove(base);
        drop(former);
        self.install();
        served_file(shown?.to_string(), old, folder.to_string())
    }

    /// The file a served `address` loads, from a folder this page or another holds, or one this page held at an address
    /// the server served it at before it restarted.
    pub fn file_at(&self, address: &str) -> Option<String> {
        let under = |bases: &HashMap<String, String>, base_first: bool| {
            bases.iter().find_map(|(key, value)| {
                let (folder, base) = if base_first {
                    (value, key)
                } else {
                    (key, value)
                };
                served_file(address.to_string(), base.clone(), folder.clone())
            })
        };
        let own = under(&self.bases.borrow(), false).or_else(|| under(&self.former.borrow(), true));
        own.or_else(|| {
            let (folder, base) = self.folders.as_ref()?.folder_serving(address)?;
            served_file(address.to_string(), base, folder)
        })
    }

    /// Whether `address` is under a folder the app serves.
    pub fn serves(&self, address: &str) -> bool {
        self.file_at(address).is_some()
    }

    /// The folders stay served while `page` shows, or can go back or forward to, one of their files. A page that
    /// went to another folder's served address holds that folder too, and takes the theme there.
    pub fn keep(&self, needed: &[String], waiting: Option<&str>, page: Weak<dyn ServedPage>) {
        let Some(folders) = &self.folders else { return };
        let mut adopted_any = false;
        for address in needed {
            let adopted = folders.folder_serving(address);
            if let Some((folder, base)) = adopted
                && !self.bases.borrow().contains_key(&folder)
            {
                self.bases.borrow_mut().insert(folder, base);
                adopted_any = true;
            }
        }
        if adopted_any {
            self.install()
        }
        self.bases.borrow_mut().retain(|_, base| {
            needed
                .iter()
                .any(|address| address.starts_with(base.as_str()))
        });
        let mut held: HashSet<String> = self.bases.borrow().keys().cloned().collect();
        held.extend(waiting.map(str::to_string));
        held.extend(
            self.pending
                .borrow()
                .as_ref()
                .map(|(_, folder)| folder.clone()),
        );
        folders.keep(self.id, held, Some(page));
    }

    pub fn end(&self) {
        self.pending.replace(None);
        self.bases.borrow_mut().clear();
        self.former.borrow_mut().clear();
        if let Some(folders) = &self.folders {
            folders.keep(self.id, HashSet::new(), None)
        }
    }

    /// The theme a served document and a rendered Markdown file take, applied to the document the view shows now and
    /// to each later load. Answers whether it changed.
    pub fn restyle(&self, view: &webkit6::WebView, theme: BTreeMap<String, String>) -> bool {
        if *self.theme.borrow() == theme {
            return false;
        }
        self.theme.replace(theme);
        self.install();
        self.reapply(view);
        true
    }

    // A document Back or Forward brings from WebKit's page cache runs no user script, so it takes the theme here.
    pub fn reapply(&self, view: &webkit6::WebView) {
        let values = serde_json::to_string(&*self.theme.borrow()).unwrap_or_else(|_| "{}".into());
        let source =
            format!("(values => {{ if (globalThis.zenTheme) zenTheme.apply(values); }})({values})");
        view.evaluate_javascript(
            &source,
            Some(THEME_WORLD),
            None,
            None::<&gtk4::gio::Cancellable>,
            |_| {},
        );
    }

    // WebKit reads a script's source when it is added. A served folder's documents take the theme, and elsewhere only
    // a Markdown file the renderer replaces.
    fn install(&self) {
        for old in self.themes.take() {
            self.scripts.remove_script(&old)
        }
        let theme = self.theme.borrow();
        if theme.is_empty() {
            return;
        }
        let patterns: Vec<String> = self
            .bases
            .borrow()
            .values()
            .filter_map(|base| pattern(base))
            .collect();
        let served: Vec<&str> = patterns.iter().map(String::as_str).collect();
        let script = |when: &str, allowed: &[&str], blocked: &[&str]| {
            let setup = serde_json::json!({
                "theme": *theme, "base": BASE_STYLESHEET, "file": FILE_STYLESHEET, "when": when,
            });
            let source =
                format!("globalThis.zenThemeSetup = {setup};\n{DOCUMENTS_SCRIPT}\n{THEME_SCRIPT}");
            webkit6::UserScript::for_world(
                &source,
                webkit6::UserContentInjectedFrames::TopFrame,
                webkit6::UserScriptInjectionTime::Start,
                THEME_WORLD,
                allowed,
                blocked,
            )
        };
        let mut themes = vec![script("markdown", &[], &served)];
        if !served.is_empty() {
            themes.push(script("always", &served, &[]));
        }
        for added in &themes {
            self.scripts.add_script(added)
        }
        self.themes.replace(themes);
    }
}

// WebKit's address patterns name no port, so a folder's pattern is its host and its path, which holds its token.
fn pattern(base: &str) -> Option<String> {
    let uri = gtk4::glib::Uri::parse(base, gtk4::glib::UriFlags::NONE).ok()?;
    Some(format!("{}://{}{}*", uri.scheme(), uri.host()?, uri.path()))
}
