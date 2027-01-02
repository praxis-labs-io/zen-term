// The app's served folders: the pages holding each, the server's address for it, and the watch that reloads its pages.
// The Mac's is `PageFolders`.

use gtk4::{gio, glib};
use std::{
    cell::RefCell,
    collections::{HashMap, HashSet},
    rc::{Rc, Weak},
    sync::Arc,
    time::Duration,
};
use zenterm_core::pages::{folder_watch_timeout_seconds, serve_again_delay, unheld_folders};
use zenterm_server_client::{FolderStamp, ServerClient, ServerError, Terminal};

// As long as the Mac's quit waits for its stops.
const STOPS_SETTLE: Duration = Duration::from_millis(1500);

/// What serves a page's folders on this machine and carries its messages to the agent that opened it.
pub trait PageServer: Send + Sync {
    /// The address that serves absolute `folder`, ending in `/`.
    fn serve(&self, folder: &str) -> Result<String, ServerError>;
    /// The folder's stamp once it differs from `since`, or after `timeout`, and whether it changed.
    fn watch(
        &self,
        folder: &str,
        since: Option<&str>,
        timeout: Duration,
    ) -> Result<FolderStamp, ServerError>;
    fn stop(&self, folder: &str) -> Result<(), ServerError>;
    /// The terminal at `address`, as the server reports it now.
    fn terminal(&self, address: &str) -> Result<Terminal, ServerError>;
    /// Pastes `text` into the terminal at `address` and presses Enter, queued behind a person's draft.
    fn send_message(
        &self,
        address: &str,
        text: &str,
        set_aside: Option<&str>,
    ) -> Result<(), ServerError>;
}

impl PageServer for ServerClient {
    fn serve(&self, folder: &str) -> Result<String, ServerError> {
        self.serve_folder(folder)
    }
    fn watch(
        &self,
        folder: &str,
        since: Option<&str>,
        timeout: Duration,
    ) -> Result<FolderStamp, ServerError> {
        self.watch_folder(folder, since, timeout)
    }
    fn stop(&self, folder: &str) -> Result<(), ServerError> {
        self.stop_serving(folder)
    }
    fn terminal(&self, address: &str) -> Result<Terminal, ServerError> {
        ServerClient::terminal(self, address)
    }
    fn send_message(
        &self,
        address: &str,
        text: &str,
        set_aside: Option<&str>,
    ) -> Result<(), ServerError> {
        ServerClient::send_message(self, address, text, set_aside)
    }
}

/// A page that holds served folders, each named as the page asked for it.
pub trait ServedPage {
    /// A file in `folder` changed.
    fn folder_changed(self: Rc<Self>, folder: &str);
    /// The server serves `folder` at `base` now, as after it restarted.
    fn folder_moved(self: Rc<Self>, folder: &str, base: &str);
    /// `folder`, which the server refused as missing, is served again.
    fn folder_returned(self: Rc<Self>, folder: &str);
}

/// Why the server did not serve a folder.
#[derive(Clone, Debug, PartialEq)]
pub enum ServeFailure {
    /// The folder is not there, or is not a folder. It is asked for again while a page holds it.
    Missing(String),
    Failed(String),
}

impl ServeFailure {
    pub fn message(&self) -> &str {
        match self {
            Self::Missing(message) | Self::Failed(message) => message,
        }
    }
}

type Served = Box<dyn FnOnce(Result<String, ServeFailure>)>;

struct Holder {
    page: Weak<dyn ServedPage>,
    folders: HashSet<String>,
}

#[derive(Default)]
struct State {
    holders: HashMap<u64, Holder>,
    canonical: HashMap<String, String>,
    served: HashMap<String, String>,
    serving: HashMap<String, Vec<Served>>,
    stopping: HashMap<String, Vec<Box<dyn FnOnce()>>>,
    watches: HashMap<String, u64>,
    returning: HashSet<String>,
    generation: u64,
    settled: Vec<Box<dyn FnOnce()>>,
}

/// One per app, so every page that shows a folder's files shares its server and its origin.
pub struct PageFolders {
    server: Arc<dyn PageServer>,
    state: RefCell<State>,
    me: Weak<PageFolders>,
}

impl PageFolders {
    pub fn new(server: Arc<dyn PageServer>) -> Rc<Self> {
        Rc::new_cyclic(|me| Self {
            server,
            state: RefCell::default(),
            me: me.clone(),
        })
    }

    /// What serves the folders, which also carries a page's messages to its agent.
    pub fn server(&self) -> Arc<dyn PageServer> {
        self.server.clone()
    }

    /// Serves `folder` for page `id`, which holds it until a `keep` leaves it out, then hands `done` its address.
    pub fn serve(
        &self,
        folder: &str,
        id: u64,
        page: Weak<dyn ServedPage>,
        done: impl FnOnce(Result<String, ServeFailure>) + 'static,
    ) {
        let asked = folder.to_string();
        {
            let mut state = self.state.borrow_mut();
            let holder = state.holders.entry(id).or_insert_with(|| Holder {
                page: page.clone(),
                folders: HashSet::new(),
            });
            holder.page = page;
            holder.folders.insert(asked.clone());
        }
        let known = self.state.borrow().canonical.get(&asked).cloned();
        if let Some(canonical) = known {
            return self.serve_canonical(canonical, Box::new(done));
        }
        let me = self.me.clone();
        let resolving = asked.clone();
        off_main(
            move || canonical_folder(&resolving),
            move |canonical| {
                let Some(folders) = me.upgrade() else { return };
                if !folders.holds(id, &asked) {
                    return;
                }
                let canonical = {
                    let mut state = folders.state.borrow_mut();
                    state.canonical.entry(asked).or_insert(canonical).clone()
                };
                folders.serve_canonical(canonical, Box::new(done))
            },
        )
    }

    /// The folders page `id` holds become `folders`, and the server stops serving each folder no page holds. `page`
    /// holds them even when it asked to serve none, as a page that went to another page's served address does.
    pub fn keep(&self, id: u64, folders: HashSet<String>, page: Option<Weak<dyn ServedPage>>) {
        let unheld = {
            let mut state = self.state.borrow_mut();
            if folders.is_empty() {
                state.holders.remove(&id);
            } else if let Some(holder) = state.holders.get_mut(&id) {
                holder.folders = folders;
            } else if let Some(page) = page {
                state.holders.insert(id, Holder { page, folders });
            }
            state
                .holders
                .retain(|_, holder| holder.page.strong_count() > 0);
            let requested: HashSet<String> = state
                .holders
                .values()
                .flat_map(|h| h.folders.iter().cloned())
                .collect();
            state.canonical.retain(|asked, _| requested.contains(asked));
            let held: Vec<String> = state.canonical.values().cloned().collect();
            state.returning.retain(|folder| held.contains(folder));
            let active: HashSet<String> = state
                .served
                .keys()
                .chain(state.serving.keys())
                .cloned()
                .collect();
            let unheld = unheld_folders(active.into_iter().collect(), held);
            for folder in &unheld {
                state.served.remove(folder);
                state.watches.remove(folder);
            }
            unheld
        };
        for folder in unheld {
            self.stop(folder)
        }
    }

    /// Stops serving every folder as the app quits, and calls `done` once the server has answered each stop or
    /// `STOPS_SETTLE` has passed, since the server keeps serving a folder whose stop never left before the app exited.
    pub fn end(&self, done: impl FnOnce() + 'static) {
        let active: Vec<String> = {
            let mut state = self.state.borrow_mut();
            state.holders.clear();
            state.canonical.clear();
            state.returning.clear();
            state.watches.clear();
            let served = std::mem::take(&mut state.served).into_keys();
            served.chain(state.serving.keys().cloned()).collect()
        };
        for folder in active {
            self.stop(folder)
        }
        if self.state.borrow().stopping.is_empty() {
            return done();
        }
        let once = Rc::new(RefCell::new(Some(done)));
        let late = once.clone();
        glib::timeout_add_local_once(STOPS_SETTLE, move || {
            if let Some(done) = late.take() {
                done()
            }
        });
        self.state.borrow_mut().settled.push(Box::new(move || {
            if let Some(done) = once.take() {
                done()
            }
        }));
    }

    /// The folder a page asked for whose served address `url` is under, with that address.
    pub fn folder_serving(&self, url: &str) -> Option<(String, String)> {
        let state = self.state.borrow();
        state.canonical.iter().find_map(|(asked, canonical)| {
            let base = state.served.get(canonical)?;
            url.starts_with(base.as_str())
                .then(|| (asked.clone(), base.clone()))
        })
    }

    fn holds(&self, id: u64, asked: &str) -> bool {
        let state = self.state.borrow();
        state
            .holders
            .get(&id)
            .is_some_and(|holder| holder.folders.contains(asked))
    }

    fn is_held(&self, canonical: &str) -> bool {
        let state = self.state.borrow();
        state.holders.values().any(|holder| {
            holder.page.strong_count() > 0
                && holder
                    .folders
                    .iter()
                    .any(|asked| state.canonical.get(asked).is_some_and(|c| c == canonical))
        })
    }

    fn serve_canonical(&self, canonical: String, done: Served) {
        let pending_stop = self.state.borrow().stopping.contains_key(&canonical);
        if pending_stop {
            let me = self.me.clone();
            let mut state = self.state.borrow_mut();
            let waiting = state.stopping.entry(canonical.clone()).or_default();
            waiting.push(Box::new(move || {
                if let Some(folders) = me.upgrade() {
                    folders.serve_canonical(canonical, done)
                }
            }));
            return;
        }
        let base = self.state.borrow().served.get(&canonical).cloned();
        if let Some(base) = base {
            return done(Ok(base));
        }
        let me = self.me.clone();
        let retried = canonical.clone();
        self.request(
            canonical,
            Box::new(move |served| {
                if let (Err(ServeFailure::Missing(_)), Some(folders)) = (&served, me.upgrade()) {
                    folders.await_return(retried)
                }
                done(served)
            }),
        )
    }

    // Asks the server for `folder` even while it is served, so a server that restarted answers its new address.
    fn request(&self, folder: String, done: Served) {
        {
            let mut state = self.state.borrow_mut();
            if let Some(waiting) = state.serving.get_mut(&folder) {
                return waiting.push(done);
            }
            state.serving.insert(folder.clone(), vec![done]);
        }
        let server = self.server.clone();
        let asked = folder.clone();
        let me = self.me.clone();
        off_main(
            move || server.serve(&asked),
            move |reply| {
                let Some(folders) = me.upgrade() else { return };
                folders.served(folder, reply)
            },
        )
    }

    fn served(&self, folder: String, reply: Result<String, ServerError>) {
        let waiting = self
            .state
            .borrow_mut()
            .serving
            .remove(&folder)
            .unwrap_or_default();
        let stopping = self.state.borrow().stopping.contains_key(&folder);
        let answer = match reply {
            Ok(base) if stopping => Ok(base),
            Ok(base) => {
                if self.is_held(&folder) {
                    let previous = self
                        .state
                        .borrow_mut()
                        .served
                        .insert(folder.clone(), base.clone());
                    match previous {
                        None => self.watch(folder.clone()),
                        Some(old) if old != base => {
                            self.notify(&folder, |page, asked| page.folder_moved(asked, &base))
                        }
                        Some(_) => {}
                    }
                } else {
                    self.stop(folder.clone())
                }
                Ok(base)
            }
            Err(ServerError::Refused { kind, message, .. }) if kind == "not_found" => {
                Err(ServeFailure::Missing(message))
            }
            Err(error) => Err(ServeFailure::Failed(error.to_string())),
        };
        for done in waiting {
            done(answer.clone())
        }
    }

    fn notify(&self, folder: &str, send: impl Fn(Rc<dyn ServedPage>, &str)) {
        let pages: Vec<(Rc<dyn ServedPage>, String)> = {
            let state = self.state.borrow();
            state
                .holders
                .values()
                .filter_map(|holder| Some((holder.page.upgrade()?, &holder.folders)))
                .flat_map(|(page, asked)| {
                    asked
                        .iter()
                        .filter(|asked| state.canonical.get(*asked).is_some_and(|c| c == folder))
                        .map(move |asked| (page.clone(), asked.clone()))
                })
                .collect()
        };
        for (page, asked) in pages {
            send(page, &asked)
        }
    }

    fn watch(&self, folder: String) {
        let generation = {
            let mut state = self.state.borrow_mut();
            state.generation += 1;
            let generation = state.generation;
            state.watches.insert(folder.clone(), generation);
            generation
        };
        self.watch_once(folder, generation, None)
    }

    fn watching(&self, folder: &str, generation: u64) -> bool {
        self.state.borrow().watches.get(folder) == Some(&generation)
    }

    fn watch_once(&self, folder: String, generation: u64, since: Option<String>) {
        let server = self.server.clone();
        let (asked, after) = (folder.clone(), since.clone());
        let timeout = Duration::from_secs_f64(folder_watch_timeout_seconds());
        let me = self.me.clone();
        off_main(
            move || server.watch(&asked, after.as_deref(), timeout),
            move |answer| {
                let Some(folders) = me.upgrade().filter(|f| f.watching(&folder, generation)) else {
                    return;
                };
                match answer {
                    Ok(answer) => {
                        if since.is_some() && answer.changed {
                            folders.notify(&folder, |page, asked| page.folder_changed(asked))
                        }
                        folders.watch_once(folder, generation, Some(answer.stamp))
                    }
                    Err(error) => {
                        eprintln!("lost the watch on {folder}, serving it again: {error}");
                        folders.serve_again(folder, 0, move |folders, folder| {
                            if folders.watching(&folder, generation) {
                                folders.watch_once(folder, generation, None)
                            }
                        })
                    }
                }
            },
        )
    }

    // A watch fails when the server restarted, and the new server serves the folder at another port and token.
    fn serve_again(
        &self,
        folder: String,
        attempt: u32,
        then: impl FnOnce(&Self, String) + 'static,
    ) {
        if !self.is_held(&folder) {
            return;
        }
        let me = self.me.clone();
        let asked = folder.clone();
        self.request(
            folder,
            Box::new(move |served| {
                let Some(folders) = me.upgrade() else { return };
                if served.is_ok() {
                    if folders.is_held(&asked) {
                        then(&folders, asked)
                    }
                    return;
                }
                let delay = serve_again_delay(attempt);
                let me = folders.me.clone();
                glib::timeout_add_local_once(delay, move || {
                    if let Some(folders) = me.upgrade() {
                        folders.serve_again(asked, attempt + 1, then)
                    }
                });
            }),
        )
    }

    // A missing folder is asked for again while held, so its page loads once it is back.
    fn await_return(&self, folder: String) {
        if !self.is_held(&folder) || !self.state.borrow_mut().returning.insert(folder.clone()) {
            return;
        }
        self.serve_again(folder, 0, |folders, folder| {
            if folders.state.borrow_mut().returning.remove(&folder) {
                folders.notify(&folder, |page, asked| page.folder_returned(asked))
            }
        })
    }

    // A stop waits for a serve of the same folder still in flight, so the server never serves it after the stop.
    fn stop(&self, folder: String) {
        let mut state = self.state.borrow_mut();
        if state.stopping.contains_key(&folder) {
            return;
        }
        state.stopping.insert(folder.clone(), vec![]);
        if let Some(waiting) = state.serving.get_mut(&folder) {
            let me = self.me.clone();
            return waiting.push(Box::new(move |_| {
                if let Some(folders) = me.upgrade() {
                    folders.send_stop(folder)
                }
            }));
        }
        drop(state);
        self.send_stop(folder)
    }

    fn send_stop(&self, folder: String) {
        let server = self.server.clone();
        let asked = folder.clone();
        let me = self.me.clone();
        off_main(
            move || server.stop(&asked),
            move |stopped| {
                if let Err(error) = stopped {
                    eprintln!("could not stop serving {folder}: {error}");
                }
                let Some(folders) = me.upgrade() else { return };
                let waiting = folders
                    .state
                    .borrow_mut()
                    .stopping
                    .remove(&folder)
                    .unwrap_or_default();
                for resume in waiting {
                    resume()
                }
                let settled = {
                    let mut state = folders.state.borrow_mut();
                    match state.stopping.is_empty() {
                        true => std::mem::take(&mut state.settled),
                        false => vec![],
                    }
                };
                for settle in settled {
                    settle()
                }
            },
        )
    }
}

// The server serves a folder once however a page names it, so a symlinked path shares its origin.
fn canonical_folder(folder: &str) -> String {
    std::fs::canonicalize(folder)
        .ok()
        .and_then(|path| path.to_str().map(str::to_string))
        .unwrap_or_else(|| folder.to_string())
}

/// Runs `work` on a blocking thread and hands its answer to `then` on the main loop.
pub fn off_main<R: Send + 'static>(
    work: impl FnOnce() -> R + Send + 'static,
    then: impl FnOnce(R) + 'static,
) {
    glib::spawn_future_local(async move {
        if let Ok(answer) = gio::spawn_blocking(work).await {
            then(answer)
        }
    });
}
