// A pane's web page: WebKitGTK's view, and what a load that failed says over it. The Mac's is `PageSurface`.

use super::{
    brand::Brand,
    chip,
    failure_cover_layout::FailureCoverLayout,
    page_bridge::PageBridge,
    page_folders::{PageFolders, ServeFailure, ServedPage},
    page_renderers::Renderers,
    page_served::Served,
    page_store,
};
use gtk4::{gio, glib, prelude::*};
use std::{
    cell::{Cell, RefCell},
    collections::BTreeMap,
    rc::{Rc, Weak},
    time::Duration,
};
use webkit6::prelude::*;
use zenterm_core::{
    control::DisplayName,
    keymap::Platform,
    pages::{
        FailedAddress, FailedLoad, FolderChangeFacts, PageDeliveryRefusal, PageFailureKind,
        PageFallback, PageFiles, PageMissing, PageRefusal, page_failure_copy, page_store_key,
        page_unsettled_message, read_typed_page, reloads_on_folder_change,
    },
    theme::AccentSlot,
    tokens::{IconBadgeSize, Spacing},
};

/// The chip a page shows, as the Mac's `ProcessIcon.web`.
pub const WEB: Brand = super::brand::kind("Web", "globe", AccentSlot::Blue);
/// The badge a page that failed to load shows, as the Mac's `ProcessIcon.notConnected`.
pub const NOT_CONNECTED: Brand =
    super::brand::glyph("Not Connected", "server-off", super::brand::Look::Warning);
/// The script world zen's reads run in, apart from the page's own scripts.
pub const READ_WORLD: &str = "zenterm-read";
/// How long `zen` waits for a page to load before it answers with what has loaded, as the Mac's `Waits.settle`.
pub const SETTLE: Duration = Duration::from_secs(15);

/// A load as `zen` reports it.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct PageLoad {
    pub url: Option<String>,
    pub title: String,
    pub status: Option<i64>,
    pub error: Option<String>,
}

type Waiter = Box<dyn FnOnce(PageLoad)>;

struct Failure {
    load: FailedLoad,
    error: String,
    covers_committed: bool,
}

#[derive(Clone, Copy, Default)]
struct Commits {
    ever: bool,
    this_load: bool,
}

pub struct PageSurface {
    pub root: gtk4::Overlay,
    view: webkit6::WebView,
    cover: gtk4::Box,
    title: gtk4::Label,
    message: gtk4::Label,
    failure: RefCell<Option<Failure>>,
    status: Cell<Option<i64>>,
    committed: Cell<Commits>,
    held: RefCell<Option<String>>,
    shown: RefCell<Option<String>>,
    loads: Cell<u64>,
    awaiting: Cell<bool>,
    drawing: Cell<bool>,
    waiters: RefCell<Vec<Waiter>>,
    changed: Rc<Changes>,
    served: Served,
    bridge: PageBridge,
    renderers: Renderers,
    folder: Option<String>,
}

// WebKit reports a change inside the call that made it, which may hold the window's shell, so the page's listener hears
// it on the main loop's next turn, once for every change before then.
#[derive(Default)]
struct Changes {
    listener: RefCell<Option<Rc<dyn Fn()>>>,
    pending: Cell<bool>,
}

impl Changes {
    fn listen(&self, listener: impl Fn() + 'static) {
        self.listener.replace(Some(Rc::new(listener)));
    }

    fn tell(self: &Rc<Self>) {
        if self.pending.replace(true) {
            return;
        }
        let weak = Rc::downgrade(self);
        glib::MainContext::ref_thread_default().spawn_local(async move {
            let Some(changes) = weak.upgrade() else {
                return;
            };
            changes.pending.set(false);
            let listener = changes.listener.borrow().clone();
            if let Some(listener) = listener {
                listener()
            }
        });
    }
}

const BACKDROP_HANDLER: &str = "zenBackdrop";

// The background alpha and image of the document's root and body, read a task after the document is parsed, once the
// renderers that run then have added their stylesheet.
const BACKDROP_SCRIPT: &str =
    "() => JSON.stringify([document.documentElement, document.body].map((element) => {
    if (!element) return [0, 'none'];
    const style = getComputedStyle(element);
    const channels = style.backgroundColor.match(/[0-9.]+/g) ?? [];
    const alpha = channels.length > 3 ? Number(channels[3]) : Math.min(channels.length, 1);
    return [alpha, style.backgroundImage];
}))";

/// What a page's view paints behind its document.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Backdrop {
    Clear,
    White,
}

impl Backdrop {
    // WebKit's white shows behind a document whose root and body paint no color and no image, as on the Mac. A
    // reading that does not parse leaves the document shown over what is behind it.
    fn of(read: &str) -> Self {
        let Ok(parts) = serde_json::from_str::<Vec<(f64, String)>>(read) else {
            return Self::Clear;
        };
        let paints = |(alpha, image): &(f64, String)| *alpha > 0.0 || image != "none";
        match parts.iter().any(paints) {
            true => Self::Clear,
            false => Self::White,
        }
    }
}

impl PageSurface {
    /// A page that keeps its site data in agent `agent_id`'s store, or the person's without one, and calls `changed`
    /// each time its address, title, history or failure changes. `folders` serves the folder of a file it loads;
    /// without it a file is refused. A relative path typed in its address field names a file in `folder`.
    pub fn new(
        agent_id: Option<String>,
        folders: Option<Rc<PageFolders>>,
        folder: Option<String>,
    ) -> Rc<Self> {
        let key = page_store_key(None, agent_id);
        let session = page_store::session(key.as_deref());
        let settings = webkit6::Settings::new();
        settings.set_enable_developer_extras(false);
        settings.set_allow_file_access_from_file_urls(false);
        settings.set_allow_universal_access_from_file_urls(false);
        settings.set_javascript_can_open_windows_automatically(false);
        settings.set_enable_back_forward_navigation_gestures(true);
        let served = Served::new(folders);
        PageBridge::install(&served.scripts);
        let view = webkit6::WebView::builder()
            .network_session(&session)
            .settings(&settings)
            .user_content_manager(&served.scripts)
            .build();
        view.set_hexpand(true);
        view.set_vexpand(true);
        let root = gtk4::Overlay::new();
        root.add_css_class("page");
        root.set_overflow(gtk4::Overflow::Hidden);
        root.set_child(Some(&view));
        let cover = gtk4::Box::new(gtk4::Orientation::Vertical, Spacing::S8);
        cover.add_css_class("page-failure");
        cover.set_halign(gtk4::Align::Fill);
        cover.set_valign(gtk4::Align::Fill);
        let badge = chip::new(IconBadgeSize::Regular);
        chip::show(&badge, IconBadgeSize::Regular, NOT_CONNECTED);
        let title = gtk4::Label::new(None);
        title.add_css_class("title");
        title.set_ellipsize(gtk4::pango::EllipsizeMode::End);
        let message = gtk4::Label::new(None);
        message.add_css_class("message");
        message.set_wrap(true);
        message.set_wrap_mode(gtk4::pango::WrapMode::WordChar);
        message.set_justify(gtk4::Justification::Center);
        message.set_selectable(true);
        for part in [
            badge.upcast_ref::<gtk4::Widget>(),
            title.upcast_ref(),
            message.upcast_ref(),
        ] {
            cover.append(part)
        }
        cover.set_layout_manager(Some(FailureCoverLayout::new(
            badge.upcast(),
            title.clone().upcast(),
            message.clone().upcast(),
        )));
        cover.set_visible(false);
        root.add_overlay(&cover);
        let page = Rc::new(Self {
            root,
            view,
            cover,
            title,
            message,
            failure: RefCell::default(),
            status: Cell::default(),
            committed: Cell::default(),
            held: RefCell::default(),
            shown: RefCell::default(),
            loads: Cell::default(),
            awaiting: Cell::default(),
            drawing: Cell::default(),
            waiters: RefCell::default(),
            changed: Rc::default(),
            served,
            bridge: PageBridge::default(),
            renderers: Renderers::default(),
            folder,
        });
        page.paint_behind(Backdrop::Clear);
        page.watch();
        crate::media_plugins::check();
        page
    }

    /// Calls `changed` each time the page's address, title, history or failure changes.
    pub fn on_change(&self, changed: impl Fn() + 'static) {
        self.changed.listen(changed)
    }

    /// The page's messages, console and visits.
    pub fn bridge(&self) -> &PageBridge {
        &self.bridge
    }

    pub(super) fn view(&self) -> &webkit6::WebView {
        &self.view
    }

    pub fn widget(&self) -> &gtk4::Overlay {
        &self.root
    }

    pub fn grab_focus(&self) {
        self.view.grab_focus();
    }

    /// The address that failed while a failure shows, else the one shown.
    pub fn url(&self) -> Option<String> {
        let address = self.address()?;
        Some(self.file_address(&address).unwrap_or(address))
    }

    // What `page.open` and the other verbs answer: a served file's http address, as the control protocol says.
    fn address(&self) -> Option<String> {
        let failed = self.failure.borrow();
        let failed = failed
            .as_ref()
            .and_then(|failure| failure.load.address.as_ref());
        failed.map(|address| address.address.clone()).or_else(|| {
            self.view
                .uri()
                .map(String::from)
                .filter(|uri| !uri.is_empty())
        })
    }

    // A served file reads as the file a person asked for, so the layout never keeps a served address and its token.
    fn file_address(&self, shown: &str) -> Option<String> {
        let file = self.served.file_at(shown)?;
        glib::filename_to_uri(file, None).ok().map(String::from)
    }

    /// The page's title, none while a failure covers it, as the Mac's `PageShown.covered(by:)`.
    pub fn title(&self) -> String {
        if self.failure.borrow().is_some() {
            return String::new();
        }
        self.view.title().map(String::from).unwrap_or_default()
    }

    pub fn can_go_back(&self) -> bool {
        self.covers_committed() || self.view.can_go_back()
    }

    /// Goes back a page. Back from a load that failed before it committed uncovers the page beneath, as on the Mac.
    pub fn back(&self) -> bool {
        self.served.cancel();
        if self.covers_committed() {
            self.clear_failure();
            return true;
        }
        let can = self.view.can_go_back();
        if can {
            self.awaiting.set(true);
            self.view.go_back()
        }
        can
    }

    pub fn forward(&self) -> bool {
        self.served.cancel();
        let can = self.view.can_go_forward();
        if can {
            self.awaiting.set(true);
            self.view.go_forward()
        }
        can
    }

    /// Loads the page again, or the address that failed, adding no history entry for a page the history already holds.
    pub fn reload(self: &Rc<Self>) {
        self.served.cancel();
        let failed = self
            .failure
            .borrow()
            .as_ref()
            .and_then(|failure| failure.load.address.clone());
        let current = self
            .view
            .back_forward_list()
            .and_then(|list| list.current_item());
        let current = current.and_then(|item| item.uri()).map(String::from);
        match failed {
            Some(failed) if current.as_deref() != Some(failed.address.as_str()) => {
                self.load_address(&failed.address)
            }
            _ => {
                self.awaiting.set(true);
                self.view.reload()
            }
        }
    }

    /// Loads the address a person typed, as `TypedAddress` reads it, with a relative path from the page's folder.
    pub fn load(self: &Rc<Self>, typed: &str) -> Result<(), String> {
        let address = typed_address(typed, self.folder.as_deref())?;
        self.load_address(&address);
        Ok(())
    }

    /// Loads an address, as the layout holds it. A file loads from its folder, which zenterm-server serves.
    pub fn load_address(self: &Rc<Self>, address: &str) {
        self.served.cancel();
        self.clear_failure();
        let held = self.held.borrow().clone();
        if let Some(why) = held {
            return self.refuse(address, why);
        }
        if is_file(address) {
            return self.serve_file(address);
        }
        self.awaiting.set(true);
        self.view.load_uri(address)
    }

    fn serve_file(self: &Rc<Self>, address: &str) {
        let Some(folders) = self.served.folders.clone() else {
            let error = format!(
                "ZenTerm for Linux shows a file only from zenterm-server, such as {address}."
            );
            return self.refuse(address, error);
        };
        let parsed = glib::Uri::parse(address, glib::UriFlags::ENCODED).ok();
        let path = glib::filename_from_uri(address)
            .ok()
            .and_then(|(path, _)| path.to_str().map(str::to_string));
        let (Some(parsed), Some(path)) = (parsed, path) else {
            return self.fail(
                address,
                Some(PageFailureKind::BadAddress),
                format!("{address} names no file."),
            );
        };
        let query = parsed.query().map(String::from);
        let fragment = parsed.fragment().map(String::from);
        let folder = Served::folder_of(&path);
        let load = self.served.begin(&folder);
        self.awaiting.set(true);
        self.view.stop_loading();
        let weak = Rc::downgrade(self);
        let asked = address.to_string();
        let holder: Weak<dyn ServedPage> = weak.clone();
        let waiting = folder.clone();
        folders.serve(&folder, self.served.id, holder, move |served| {
            let Some(page) = weak.upgrade().filter(|page| page.served.finish(load)) else {
                return;
            };
            match served {
                Ok(base) => {
                    let served = page.served.served(&waiting, &base, &path, query, fragment);
                    page.view.load_uri(&served)
                }
                Err(failure) => page.failed_to_serve(&asked, &waiting, &failure),
            }
        });
        self.keep_served();
    }

    fn failed_to_serve(self: &Rc<Self>, address: &str, folder: &str, failure: &ServeFailure) {
        let message = format!(
            "ZenTerm Server could not serve {folder}: {}",
            failure.message()
        );
        let failed = FailedLoad {
            address: failed_address(address),
            kind: None,
            message: message.clone(),
            missing: matches!(failure, ServeFailure::Missing(_)).then_some(PageMissing::Folder),
        };
        let commits = self.committed.get();
        self.cover(failed, message, commits.ever && !commits.this_load);
        self.keep_served();
    }

    // A folder stays served while the page shows, or can go back or forward to, one of its files.
    fn keep_served(self: &Rc<Self>) {
        let list = self.view.back_forward_list();
        let history = list
            .iter()
            .flat_map(|list| list.back_list().into_iter().chain(list.forward_list()));
        let needed: Vec<String> = self
            .view
            .uri()
            .into_iter()
            .chain(history.filter_map(|item| item.uri()))
            .map(String::from)
            .collect();
        let failed = self.failure.borrow().as_ref().and_then(|failure| {
            let address = failure.load.address.as_ref()?;
            let missing = failure.load.missing == Some(PageMissing::Folder);
            let path = glib::filename_from_uri(&address.address).ok()?.0;
            missing
                .then(|| path.to_str().map(Served::folder_of))
                .flatten()
        });
        let page: Weak<dyn ServedPage> = Rc::downgrade(self) as Weak<dyn ServedPage>;
        self.served.keep(&needed, failed.as_deref(), page)
    }

    /// Gives a served document and a rendered Markdown file the theme's `--zen-*` variables, now and on each later
    /// load.
    pub fn restyle(&self, theme: BTreeMap<String, String>) {
        if self.served.restyle(&self.view, theme) {
            Renderers::redraw(&self.view)
        }
    }

    // WebKitGTK paints its own background before a document's first frame, where the Mac's view shows what is behind
    // it, so a page shows nothing behind it until its document is read, then WebKit's white if it paints nothing itself.
    fn paint_behind(&self, backdrop: Backdrop) {
        let color = match backdrop {
            Backdrop::Clear => gtk4::gdk::RGBA::TRANSPARENT,
            Backdrop::White => gtk4::gdk::RGBA::WHITE,
        };
        self.view.set_background_color(&color);
    }

    fn read_backdrop(self: &Rc<Self>) {
        let weak = Rc::downgrade(self);
        self.view.evaluate_javascript(
            &format!("({BACKDROP_SCRIPT})()"),
            Some(READ_WORLD),
            None,
            None::<&gio::Cancellable>,
            move |read| {
                if let (Some(page), Ok(read)) = (weak.upgrade(), read) {
                    page.paint_behind(Backdrop::of(&read.to_str()))
                }
            },
        );
    }

    /// Keeps the page from loading anything, saying `why` over each address it is asked for.
    pub fn hold(&self, why: &str) {
        self.held.replace(Some(why.to_string()));
    }

    // The failure copy names the site, which would hide why ZenTerm itself did not load it.
    fn refuse(self: &Rc<Self>, address: &str, why: String) {
        self.fail(address, Some(PageFailureKind::Other), why.clone());
        show_message(&self.message, &why)
    }

    /// Copies the selection: the failure message's while a failure shows and has one, else the page's.
    pub fn copy(&self) {
        if self.failure.borrow().is_some() && self.message.selection_bounds().is_some() {
            _ = self.message.activate_action("clipboard.copy", None);
            return;
        }
        self.view
            .execute_editing_command(webkit6::EDITING_COMMAND_COPY)
    }

    pub fn paste(&self) {
        self.view
            .execute_editing_command(webkit6::EDITING_COMMAND_PASTE)
    }

    /// Hands `done` the page once its load finishes or fails, or after `SETTLE`, whichever is first.
    pub fn when_settled(self: &Rc<Self>, done: impl FnOnce(PageLoad) + 'static) {
        let loaded = !self.awaiting.get() && !self.view.is_loading();
        if loaded && !self.renderers.carries_markdown() {
            return done(self.load_state());
        }
        let once: Rc<RefCell<Option<Waiter>>> = Rc::new(RefCell::new(Some(Box::new(done))));
        let late = once.clone();
        let weak = Rc::downgrade(self);
        glib::timeout_add_local_once(SETTLE, move || {
            if let (Some(page), Some(done)) = (weak.upgrade(), late.take()) {
                let mut load = page.load_state();
                if load.error.is_none() {
                    let seconds = SETTLE.as_secs() as u32;
                    load.error = if page.view.is_loading() {
                        Some(page_unsettled_message(false, seconds))
                    } else {
                        page.drawing
                            .get()
                            .then(|| page_unsettled_message(true, seconds))
                    };
                }
                done(load)
            }
        });
        self.waiters.borrow_mut().push(Box::new(move |load| {
            if let Some(done) = once.take() {
                done(load)
            }
        }));
        if loaded {
            self.settle()
        }
    }

    pub fn load_state(&self) -> PageLoad {
        PageLoad {
            url: self.address(),
            title: self.title(),
            status: self.status.get(),
            error: self
                .failure
                .borrow()
                .as_ref()
                .map(|failure| failure.error.clone()),
        }
    }

    // The title WebKit reports can lag the load's end, so a settled page reads it from its document, as the Mac does.
    fn settle(self: &Rc<Self>) {
        self.awaiting.set(false);
        if self.waiters.borrow().is_empty() {
            return;
        }
        if self.failure.borrow().is_some() {
            return self.answer(self.load_state());
        }
        if self.renderers.carries_markdown() && !self.drawing.replace(true) {
            let weak = Rc::downgrade(self);
            return Renderers::when_drawn(&self.view, move || {
                if let Some(page) = weak.upgrade() {
                    page.drawing.set(false);
                    page.read_title()
                }
            });
        }
        if !self.drawing.get() {
            self.read_title()
        }
    }

    fn read_title(self: &Rc<Self>) {
        let weak = Rc::downgrade(self);
        self.view.evaluate_javascript(
            "document.title",
            Some(READ_WORLD),
            None,
            None::<&gio::Cancellable>,
            move |read| {
                let Some(page) = weak.upgrade() else { return };
                if page.awaiting.get() {
                    return;
                }
                let mut load = page.load_state();
                let read = read.ok().map(|title| title.to_str());
                if let Some(title) = DisplayName::shown(read.as_deref()) {
                    load.title = title
                }
                page.answer(load)
            },
        );
    }

    // A load another one replaced still cancels and finishes, so a page settles only once WebKit is idle.
    fn settle_when_idle(self: &Rc<Self>) {
        let weak = Rc::downgrade(self);
        glib::idle_add_local_once(move || {
            if let Some(page) = weak.upgrade()
                && page.awaiting.get()
                && !page.view.is_loading()
            {
                page.settle()
            }
        });
    }

    fn covers_committed(&self) -> bool {
        self.failure
            .borrow()
            .as_ref()
            .is_some_and(|failure| failure.covers_committed)
    }

    fn answer(&self, load: PageLoad) {
        for waiter in self.waiters.take() {
            waiter(load.clone())
        }
    }

    fn changed(&self) {
        self.changed.tell()
    }

    fn clear_failure(&self) {
        if self.failure.take().is_some() {
            if self.message.has_focus() {
                self.view.grab_focus();
            }
            self.cover.set_visible(false);
            self.view.set_opacity(1.0);
            self.changed();
        }
    }

    fn fail(self: &Rc<Self>, address: &str, kind: Option<PageFailureKind>, error: String) {
        let failed = FailedLoad {
            address: failed_address(address),
            kind,
            message: error.clone(),
            missing: None,
        };
        let commits = self.committed.get();
        self.cover(failed, error, commits.ever && !commits.this_load)
    }

    // Back and Forward to a file served at an address the server dropped when it restarted load it where it is served
    // now, as the Mac's `PageServedHistory.redirect` does.
    fn moved_back_or_forward(&self, decision: &webkit6::PolicyDecision) -> Option<String> {
        let navigation = decision.downcast_ref::<webkit6::NavigationPolicyDecision>()?;
        let action = navigation.navigation_action()?;
        if action.navigation_type() != webkit6::NavigationType::BackForward {
            return None;
        }
        let address = action.request()?.uri()?;
        self.served.moved_address(&address)
    }

    // The folder server answers 404 for a file its folder no longer holds, and that page loads, so it is covered.
    fn cover_missing_file(self: &Rc<Self>) {
        let shown = self.view.uri().map(String::from);
        let Some(file) = shown.and_then(|shown| self.served.file_at(&shown)) else {
            return;
        };
        let Ok(address) = glib::filename_to_uri(&file, None) else {
            return;
        };
        let error = format!("No file at {file}.");
        let failed = FailedLoad {
            address: failed_address(&address),
            kind: None,
            message: error.clone(),
            missing: Some(PageMissing::File),
        };
        self.cover(failed, error, false)
    }

    // A crash leaves no page beneath to uncover, so Back never lifts its cover, and Reload loads its address again.
    // Under a failure already shown, the crash took only the page beneath, so the words that name the failure stay.
    fn crash(self: &Rc<Self>, reason: webkit6::WebProcessTerminationReason) {
        self.committed.set(Commits::default());
        let beneath = self.failure.borrow_mut().as_mut().map(|failure| {
            failure.covers_committed = false;
        });
        if beneath.is_some() {
            return self.changed();
        }
        let address = self.url().or_else(|| self.shown.borrow().clone());
        let out_of_memory = reason == webkit6::WebProcessTerminationReason::ExceededMemoryLimit;
        let error = if out_of_memory {
            "The page's web process ran out of memory."
        } else {
            "The page's web process crashed."
        };
        let failed = FailedLoad {
            address: address.as_deref().and_then(failed_address),
            kind: Some(PageFailureKind::Crashed),
            message: error.to_string(),
            missing: None,
        };
        self.cover(failed, error.to_string(), false);
        if out_of_memory {
            return;
        }
        let load = self.loads.get();
        let weak = Rc::downgrade(self);
        crate::media_plugins::when_checked(move |lacking| {
            let Some(page) = weak.upgrade().filter(|page| page.loads.get() == load) else {
                return;
            };
            if let Some(plugins) = lacking.as_ref().filter(|plugins| !plugins.is_empty()) {
                page.name_missing(PageMissing::Media {
                    plugins: plugins.clone(),
                    system: crate::media_plugins::system(),
                })
            }
        });
    }

    // GStreamer may answer after the crash shows, so the missing plugins join the words already on the cover.
    fn name_missing(&self, missing: PageMissing) {
        let mut failure = self.failure.borrow_mut();
        let Some(failure) = failure
            .as_mut()
            .filter(|failure| failure.load.kind == Some(PageFailureKind::Crashed))
        else {
            return;
        };
        failure.load.missing = Some(missing);
        let copy = page_failure_copy(&failure.load, Platform::Linux);
        self.title.set_text(&copy.title);
        show_message(&self.message, &copy.message);
    }

    fn cover(self: &Rc<Self>, failed: FailedLoad, error: String, covers_committed: bool) {
        let copy = page_failure_copy(&failed, Platform::Linux);
        self.title.set_text(&copy.title);
        show_message(&self.message, &copy.message);
        self.cover.set_visible(true);
        self.view.set_opacity(0.0);
        self.failure.replace(Some(Failure {
            load: failed,
            error,
            covers_committed,
        }));
        self.settle();
        self.changed();
    }

    fn watch(self: &Rc<Self>) {
        let weak = Rc::downgrade(self);
        let on = move |act: fn(&Self)| {
            let weak = weak.clone();
            move |_: &webkit6::WebView| {
                if let Some(page) = weak.upgrade() {
                    act(&page)
                }
            }
        };
        let weak = Rc::downgrade(self);
        self.view.connect_uri_notify(move |view| {
            if let Some(page) = weak.upgrade() {
                if let Some(uri) = view.uri().filter(|uri| !uri.is_empty()) {
                    page.bridge.visited(&uri);
                    page.shown.replace(Some(uri.into()));
                }
                page.settle_when_idle();
                page.changed()
            }
        });
        let weak = Rc::downgrade(self);
        self.view.connect_is_loading_notify(move |_| {
            if let Some(page) = weak.upgrade() {
                page.settle_when_idle()
            }
        });
        self.view.connect_title_notify(on(Self::changed));
        let (sent, logged) = (Rc::downgrade(self), Rc::downgrade(self));
        PageBridge::connect(
            &self.served.scripts,
            move |body, answer| match sent.upgrade() {
                Some(page) => {
                    let shown = page.view.uri();
                    let serves = |address: &str| page.served.serves(address);
                    page.bridge
                        .received(shown.as_deref(), &serves, &body, answer)
                }
                None => answer(Some(PageDeliveryRefusal::PageClosed.message().to_string())),
            },
            move |body| {
                if let Some(page) = logged.upgrade() {
                    page.bridge.logged(&body)
                }
            },
        );
        let read = Rc::downgrade(self);
        self.served
            .scripts
            .register_script_message_handler(BACKDROP_HANDLER, Some(READ_WORLD));
        self.served.scripts.connect_script_message_received(
            Some(BACKDROP_HANDLER),
            move |_, body| {
                if let Some(page) = read.upgrade() {
                    page.paint_behind(Backdrop::of(&body.to_str()))
                }
            },
        );
        self.served
            .scripts
            .add_script(&webkit6::UserScript::for_world(
                &format!(
                    "setTimeout(() => webkit.messageHandlers.{BACKDROP_HANDLER}.postMessage(({BACKDROP_SCRIPT})()))"
                ),
                webkit6::UserContentInjectedFrames::TopFrame,
                webkit6::UserScriptInjectionTime::End,
                READ_WORLD,
                &[],
                &[],
            ));
        let weak = Rc::downgrade(self);
        self.view.connect_load_changed(move |view, event| {
            let Some(page) = weak.upgrade() else { return };
            match event {
                webkit6::LoadEvent::Started => {
                    page.loads.set(page.loads.get() + 1);
                    page.status.set(None);
                    page.committed.set(Commits {
                        this_load: false,
                        ..page.committed.get()
                    });
                    page.clear_failure();
                }
                webkit6::LoadEvent::Committed => {
                    page.paint_behind(Backdrop::Clear);
                    page.bridge.committed();
                    page.committed.set(Commits {
                        ever: true,
                        this_load: true,
                    });
                    page.keep_served();
                    let response = view.main_resource().and_then(|r| r.response());
                    page.status
                        .set(response.map(|r| i64::from(r.status_code())));
                }
                webkit6::LoadEvent::Finished if page.failure.borrow().is_none() => {
                    if page.status.get() == Some(404) {
                        page.cover_missing_file()
                    }
                    if view.uri().is_some_and(|uri| page.served.serves(&uri)) {
                        page.served.reapply(view)
                    }
                    Renderers::redraw(view);
                    page.read_backdrop();
                    page.settle_when_idle()
                }
                _ => {}
            }
            page.changed()
        });
        let weak = Rc::downgrade(self);
        self.view.connect_load_failed(move |_, _, address, error| {
            let Some(page) = weak.upgrade() else {
                return true;
            };
            match failure_kind(error) {
                Reading::Ignored => page.settle_when_idle(),
                Reading::Kind(kind) => page.fail(address, Some(kind), error.message().to_string()),
            }
            true
        });
        let weak = Rc::downgrade(self);
        self.view
            .connect_load_failed_with_tls_errors(move |_, address, _, _| {
                if let Some(page) = weak.upgrade() {
                    let error = "The site's certificate is not valid.".to_string();
                    page.fail(address, Some(PageFailureKind::CannotVerify), error)
                }
                true
            });
        let weak = Rc::downgrade(self);
        self.view.connect_web_process_terminated(move |_, reason| {
            if let Some(page) = weak.upgrade() {
                page.crash(reason)
            }
        });
        let weak = Rc::downgrade(self);
        self.view.connect_decide_policy(move |_, decision, kind| {
            let response = decision
                .downcast_ref::<webkit6::ResponsePolicyDecision>()
                .filter(|response| response.is_main_frame_main_resource());
            let address = response.and_then(|response| response.response()?.uri());
            let Some(page) = weak.upgrade() else {
                return refuse_what_a_page_may_not_open(decision, kind);
            };
            if let Some(address) = address {
                let served = page.served.serves(&address);
                page.renderers.carry(&page.served.scripts, &address, served)
            }
            if let Some(moved) = page.moved_back_or_forward(decision) {
                decision.ignore();
                page.view.load_uri(&moved);
                return true;
            }
            refuse_what_a_page_may_not_open(decision, kind)
        });
        let weak = Rc::downgrade(self);
        Renderers::connect(&self.served.scripts, self.view.downgrade(), move |entry| {
            if let Some(page) = weak.upgrade() {
                page.bridge.logged(&entry)
            }
        });
        self.view.connect_create(|view, action| {
            let opens = action.request().and_then(|r| r.uri());
            if let Some(uri) = opens.filter(|uri| !is_file(uri)) {
                view.load_uri(&uri)
            }
            None
        });
        self.view.connect_permission_request(|_, request| {
            request.deny();
            true
        });
        self.view.connect_context_menu(|_, menu, _| {
            for item in menu.items() {
                if !KEPT_MENU_ACTIONS.contains(&item.stock_action()) {
                    menu.remove(&item)
                }
            }
            menu.items().is_empty()
        });
    }
}

impl ServedPage for PageSurface {
    fn folder_changed(self: Rc<Self>, folder: &str) {
        let facts = FolderChangeFacts {
            ended: false,
            serving: self.served.is_serving(),
            opening: false,
            covers_committed: self.covers_committed(),
            base: self.served.base(folder),
            shown: self.view.uri().map(String::from),
        };
        if reloads_on_folder_change(facts) {
            self.awaiting.set(true);
            self.view.reload()
        }
    }

    fn folder_moved(self: Rc<Self>, folder: &str, base: &str) {
        let shown = self.view.uri().map(String::from);
        let Some(file) = self.served.moved(folder, base, shown.as_deref()) else {
            return;
        };
        if self.served.is_serving() {
            return;
        }
        let uri = shown.and_then(|shown| glib::Uri::parse(&shown, glib::UriFlags::ENCODED).ok());
        let query = uri.as_ref().and_then(|uri| uri.query()).map(String::from);
        let fragment = uri
            .as_ref()
            .and_then(|uri| uri.fragment())
            .map(String::from);
        let served = self.served.served(folder, base, &file, query, fragment);
        self.awaiting.set(true);
        self.view.load_uri(&served)
    }

    fn folder_returned(self: Rc<Self>, _folder: &str) {
        let failed = self.failure.borrow().as_ref().and_then(|failure| {
            let address = failure.load.address.as_ref()?.address.clone();
            (failure.load.missing == Some(PageMissing::Folder)).then_some(address)
        });
        let Some(address) = failed.filter(|_| !self.served.is_serving()) else {
            return;
        };
        self.load_address(&address)
    }
}

impl Drop for PageSurface {
    fn drop(&mut self) {
        self.bridge.end();
        self.served.end()
    }
}

/// The actions WebKit's own menu keeps: moving through history and editing text. The page menu takes the rest.
const KEPT_MENU_ACTIONS: &[webkit6::ContextMenuAction] = &[
    webkit6::ContextMenuAction::GoBack,
    webkit6::ContextMenuAction::GoForward,
    webkit6::ContextMenuAction::Stop,
    webkit6::ContextMenuAction::Reload,
    webkit6::ContextMenuAction::Copy,
    webkit6::ContextMenuAction::Cut,
    webkit6::ContextMenuAction::Paste,
    webkit6::ContextMenuAction::Delete,
    webkit6::ContextMenuAction::SelectAll,
];

// A file and a download each wait for their own Linux page work, so a page neither opens a file nor saves one.
fn refuse_what_a_page_may_not_open(
    decision: &webkit6::PolicyDecision,
    kind: webkit6::PolicyDecisionType,
) -> bool {
    let refused = match kind {
        webkit6::PolicyDecisionType::Response => decision
            .downcast_ref::<webkit6::ResponsePolicyDecision>()
            .is_some_and(|response| !response.is_mime_type_supported()),
        _ => decision
            .downcast_ref::<webkit6::NavigationPolicyDecision>()
            .and_then(|navigation| navigation.navigation_action()?.request()?.uri())
            .is_some_and(|uri| is_file(&uri)),
    };
    if refused {
        decision.ignore()
    }
    refused
}

// A word no longer than this keeps to one line, so a command such as `gst-libav` stays whole; a longer one may break.
const UNBROKEN_WORD: usize = 40;

// The core's word joiners would ride along when a person copies the message, so Pango keeps its words whole instead.
fn show_message(label: &gtk4::Label, text: &str) {
    let text = &text.replace('\u{2060}', "");
    label.set_text(text);
    let whole = gtk4::pango::AttrList::new();
    let mut at = 0;
    for part in text.split_inclusive(char::is_whitespace) {
        let word = part.trim_end();
        if word.len() <= UNBROKEN_WORD {
            let mut keep = gtk4::pango::AttrInt::new_allow_breaks(false);
            keep.set_start_index(at as u32);
            keep.set_end_index((at + word.len()) as u32);
            whole.insert(keep);
        }
        at += part.len();
    }
    label.set_attributes(Some(&whole));
}

fn is_file(uri: &str) -> bool {
    glib::Uri::peek_scheme(uri).is_some_and(|scheme| scheme == "file")
}

enum Reading {
    Ignored,
    Kind(PageFailureKind),
}

// A cancelled load, a policy stop and media WebKit plays itself leave the page showing instead of an error.
fn failure_kind(error: &glib::Error) -> Reading {
    use PageFailureKind as K;
    if let Some(network) = error.kind::<webkit6::NetworkError>() {
        return match network {
            webkit6::NetworkError::Cancelled => Reading::Ignored,
            webkit6::NetworkError::FileDoesNotExist => Reading::Kind(K::NoFile),
            webkit6::NetworkError::UnknownProtocol => Reading::Kind(K::BadAddress),
            _ => Reading::Kind(K::Other),
        };
    }
    if let Some(policy) = error.kind::<webkit6::PolicyError>() {
        return match policy {
            webkit6::PolicyError::FrameLoadInterruptedByPolicyChange => Reading::Ignored,
            webkit6::PolicyError::CannotShowUri => Reading::Kind(K::BadAddress),
            _ => Reading::Kind(K::Other),
        };
    }
    if error.kind::<webkit6::MediaError>() == Some(webkit6::MediaError::Load) {
        return Reading::Ignored;
    }
    if error.kind::<gio::ResolverError>().is_some() {
        return Reading::Kind(K::CannotFindHost);
    }
    if error.kind::<gio::TlsError>().is_some() {
        return Reading::Kind(K::CannotVerify);
    }
    Reading::Kind(match error.kind::<gio::IOErrorEnum>() {
        Some(gio::IOErrorEnum::ConnectionRefused | gio::IOErrorEnum::HostUnreachable) => {
            K::CannotConnect
        }
        Some(gio::IOErrorEnum::NetworkUnreachable) => K::Offline,
        Some(gio::IOErrorEnum::TimedOut) => K::TimedOut,
        Some(gio::IOErrorEnum::BrokenPipe | gio::IOErrorEnum::NotConnected) => K::ConnectionLost,
        Some(gio::IOErrorEnum::Cancelled) => return Reading::Ignored,
        _ => K::Other,
    })
}

/// The address `typed` names, as the Mac's `TypedAddress` reads it from `folder`, or why it names none. A file on this
/// machine answers its `file:` address, which `load_address` serves from its folder.
pub fn typed_address(typed: &str, folder: Option<&str>) -> Result<String, String> {
    let home = glib::home_dir().to_string_lossy().into_owned();
    let read = read_typed_page(typed, &PageFiles::Here { home }, true);
    let file = read.file.map(|path| match folder {
        Some(folder) if !path.starts_with('/') => std::path::Path::new(folder).join(path),
        _ => std::path::PathBuf::from(path),
    });
    if let Some(file) = file.filter(|path| path.is_file()) {
        return glib::filename_to_uri(&file, None)
            .map(String::from)
            .map_err(|e| e.message().to_string());
    }
    if let Some(address) = read.address
        && let Ok(uri) = glib::Uri::parse(&address, glib::UriFlags::NONE)
    {
        if read.needs_host && uri.host().is_none_or(|host| host.is_empty()) {
            return Err(PageRefusal::NoHost.message());
        }
        return Ok(address);
    }
    match read.otherwise {
        PageFallback::Search { address } => Ok(address),
        PageFallback::Refused { refusal } => Err(refusal.message()),
    }
}

/// The parts of `address` the failure copy reads, as GLib's URL parser reads them.
fn failed_address(address: &str) -> Option<FailedAddress> {
    let uri = glib::Uri::parse(address, glib::UriFlags::NONE).ok()?;
    Some(FailedAddress {
        address: address.to_string(),
        scheme: uri.scheme().to_string(),
        host: uri.host().map(String::from),
        port: (uri.port() > 0).then(|| i64::from(uri.port())),
        path: uri.path().to_string(),
    })
}

#[test]
fn a_video_address_webkit_plays_itself_is_no_failed_load() {
    let handled = glib::Error::new(webkit6::MediaError::Load, "Plug-in handled load");
    assert!(matches!(failure_kind(&handled), Reading::Ignored));
    let refused = glib::Error::new(gio::IOErrorEnum::ConnectionRefused, "refused");
    assert!(matches!(
        failure_kind(&refused),
        Reading::Kind(PageFailureKind::CannotConnect)
    ));
}

#[cfg(test)]
#[path = "page_surface_tests.rs"]
mod tests;
