use super::page_folders::{PageFolders, PageServer, ServeFailure, ServedPage};
use gtk4::glib;
use std::{
    cell::RefCell,
    collections::{HashSet, VecDeque},
    rc::{Rc, Weak},
    sync::{Arc, Condvar, Mutex},
    time::Duration,
};
use zenterm_server_client::{FolderStamp, ServerError, Terminal};

#[derive(Default)]
struct Calls {
    holds_serves: bool,
    serves: Vec<String>,
    stops: Vec<String>,
    bases: VecDeque<Result<String, ServerError>>,
    watches: VecDeque<Result<FolderStamp, ServerError>>,
    watched: usize,
}

// Answers each call from its queue. A watch with nothing queued waits until one is.
#[derive(Default)]
struct FakeServer {
    calls: Mutex<Calls>,
    queued: Condvar,
}

impl FakeServer {
    fn queue_watch(&self, answer: Result<FolderStamp, ServerError>) {
        self.calls.lock().unwrap().watches.push_back(answer);
        self.queued.notify_all();
    }
    fn calls<R>(&self, read: impl FnOnce(&Calls) -> R) -> R {
        read(&self.calls.lock().unwrap())
    }
    fn hold_serves(&self, holds: bool) {
        self.calls.lock().unwrap().holds_serves = holds;
        self.queued.notify_all();
    }
    fn queue_base(&self, base: &str) {
        self.calls.lock().unwrap().bases.push_back(Ok(base.into()));
    }
}

impl PageServer for FakeServer {
    fn serve(&self, folder: &str) -> Result<String, ServerError> {
        let mut calls = self.calls.lock().unwrap();
        calls.serves.push(folder.to_string());
        while calls.holds_serves {
            calls = self.queued.wait(calls).unwrap();
        }
        calls
            .bases
            .pop_front()
            .unwrap_or_else(|| Ok("http://127.0.0.1:4000/tok/".into()))
    }
    fn watch(&self, _: &str, _: Option<&str>, _: Duration) -> Result<FolderStamp, ServerError> {
        let mut calls = self.calls.lock().unwrap();
        calls.watched += 1;
        loop {
            if let Some(answer) = calls.watches.pop_front() {
                return answer;
            }
            calls = self.queued.wait(calls).unwrap();
        }
    }
    fn stop(&self, folder: &str) -> Result<(), ServerError> {
        self.calls.lock().unwrap().stops.push(folder.to_string());
        Ok(())
    }
    fn terminal(&self, _: &str) -> Result<Terminal, ServerError> {
        Err(ServerError::Disconnected)
    }
    fn send_message(&self, _: &str, _: &str, _: Option<&str>) -> Result<(), ServerError> {
        Err(ServerError::Disconnected)
    }
}

#[derive(Default)]
struct Page {
    heard: RefCell<Vec<String>>,
}

impl ServedPage for Page {
    fn folder_changed(self: Rc<Self>, folder: &str) {
        self.heard.borrow_mut().push(format!("changed {folder}"))
    }
    fn folder_moved(self: Rc<Self>, folder: &str, base: &str) {
        self.heard
            .borrow_mut()
            .push(format!("moved {folder} {base}"))
    }
    fn folder_returned(self: Rc<Self>, folder: &str) {
        self.heard.borrow_mut().push(format!("returned {folder}"))
    }
}

// Each test runs its loop on a main context of its own, since tests run on threads side by side.
fn on_own_context(test: impl FnOnce()) {
    let context = glib::MainContext::new();
    context.with_thread_default(test).unwrap()
}

// Runs the main loop until `done` holds, failing after a bounded number of turns instead of a wall-clock wait.
fn settle(done: impl Fn() -> bool) {
    let context = glib::MainContext::ref_thread_default();
    for _ in 0..200_000 {
        if done() {
            return;
        }
        context.iteration(false);
        std::thread::yield_now();
    }
    panic!("the folder loop never settled");
}

fn stamp(stamp: &str, changed: bool) -> Result<FolderStamp, ServerError> {
    Ok(FolderStamp {
        stamp: stamp.into(),
        changed,
    })
}

fn folder() -> String {
    std::env::temp_dir().to_string_lossy().into_owned()
}

fn serve(
    folders: &PageFolders,
    id: u64,
    page: &Rc<Page>,
) -> Rc<RefCell<Option<Result<String, ServeFailure>>>> {
    let answer = Rc::new(RefCell::new(None));
    let held = answer.clone();
    let weak: Weak<dyn ServedPage> = Rc::downgrade(page) as Weak<dyn ServedPage>;
    folders.serve(&folder(), id, weak, move |served| {
        held.replace(Some(served));
    });
    answer
}

#[test]
fn two_pages_share_one_serve_and_the_last_to_let_go_stops_it() {
    on_own_context(|| {
        let server = Arc::new(FakeServer::default());
        let folders = PageFolders::new(server.clone());
        let (first, second) = (Rc::new(Page::default()), Rc::new(Page::default()));
        let one = serve(&folders, 1, &first);
        settle(|| one.borrow().is_some());
        let two = serve(&folders, 2, &second);
        settle(|| two.borrow().is_some());
        assert_eq!(*two.borrow(), Some(Ok("http://127.0.0.1:4000/tok/".into())));
        assert_eq!(server.calls(|c| c.serves.len()), 1);
        folders.keep(1, HashSet::new(), None);
        settle(|| true);
        assert!(server.calls(|c| c.stops.is_empty()));
        folders.keep(2, HashSet::new(), None);
        settle(|| server.calls(|c| c.stops.len()) == 1);
        server.queue_watch(stamp("end", false));
    })
}

#[test]
fn a_change_after_the_first_stamp_reaches_the_page_that_holds_the_folder() {
    on_own_context(|| {
        let server = Arc::new(FakeServer::default());
        let folders = PageFolders::new(server.clone());
        let page = Rc::new(Page::default());
        let served = serve(&folders, 1, &page);
        settle(|| served.borrow().is_some());
        server.queue_watch(stamp("s1", true));
        server.queue_watch(stamp("s2", true));
        settle(|| !page.heard.borrow().is_empty());
        assert_eq!(*page.heard.borrow(), [format!("changed {}", folder())]);
        folders.keep(1, HashSet::new(), None);
        server.queue_watch(stamp("s3", true));
        settle(|| server.calls(|c| c.stops.len()) == 1);
        assert_eq!(page.heard.borrow().len(), 1);
    })
}

#[test]
fn a_lost_watch_serves_the_folder_again_and_moves_its_pages_to_the_new_address() {
    on_own_context(|| {
        let server = Arc::new(FakeServer::default());
        let folders = PageFolders::new(server.clone());
        let page = Rc::new(Page::default());
        let served = serve(&folders, 1, &page);
        settle(|| served.borrow().is_some());
        server
            .calls
            .lock()
            .unwrap()
            .bases
            .push_back(Ok("http://127.0.0.1:5000/new/".into()));
        server.queue_watch(Err(ServerError::Disconnected));
        settle(|| !page.heard.borrow().is_empty());
        assert_eq!(
            *page.heard.borrow(),
            [format!("moved {} http://127.0.0.1:5000/new/", folder())]
        );
        assert_eq!(server.calls(|c| c.serves.len()), 2);
        folders.keep(1, HashSet::new(), None);
        server.queue_watch(stamp("end", false));
        settle(|| server.calls(|c| c.stops.len()) == 1);
    })
}

#[test]
fn a_missing_folder_is_asked_for_again_and_its_page_told_when_it_returns() {
    on_own_context(|| {
        let server = Arc::new(FakeServer::default());
        server
            .calls
            .lock()
            .unwrap()
            .bases
            .push_back(Err(ServerError::Refused {
                kind: "not_found".into(),
                message: "gone".into(),
                removed: false,
            }));
        let folders = PageFolders::new(server.clone());
        let page = Rc::new(Page::default());
        let served = serve(&folders, 1, &page);
        settle(|| served.borrow().is_some());
        assert_eq!(
            *served.borrow(),
            Some(Err(ServeFailure::Missing("gone".into())))
        );
        settle(|| !page.heard.borrow().is_empty());
        assert_eq!(*page.heard.borrow(), [format!("returned {}", folder())]);
        folders.keep(1, HashSet::new(), None);
        server.queue_watch(stamp("end", false));
        settle(|| server.calls(|c| c.stops.len()) == 1);
    })
}

#[test]
fn a_page_at_another_pages_served_address_keeps_the_folder_served_when_that_page_lets_go() {
    on_own_context(|| {
        let server = Arc::new(FakeServer::default());
        let folders = PageFolders::new(server.clone());
        let (first, second) = (Rc::new(Page::default()), Rc::new(Page::default()));
        let one = serve(&folders, 1, &first);
        settle(|| one.borrow().is_some());
        let adopted: Weak<dyn ServedPage> = Rc::downgrade(&second) as Weak<dyn ServedPage>;
        folders.keep(2, HashSet::from([folder()]), Some(adopted));
        folders.keep(1, HashSet::new(), None);
        let shown = "http://127.0.0.1:4000/tok/a.html";
        assert_eq!(
            folders.folder_serving(shown).map(|(asked, _)| asked),
            Some(folder())
        );
        folders.keep(2, HashSet::new(), None);
        assert_eq!(folders.folder_serving(shown), None);
        settle(|| server.calls(|c| c.stops.len()) == 1);
        server.queue_watch(stamp("end", false));
    })
}

#[test]
fn a_folder_let_go_while_its_serve_runs_stops_after_it_and_a_new_page_gets_a_fresh_address() {
    on_own_context(|| {
        let server = Arc::new(FakeServer::default());
        server.queue_base("http://127.0.0.1:4000/old/");
        server.queue_base("http://127.0.0.1:4001/new/");
        server.hold_serves(true);
        let folders = PageFolders::new(server.clone());
        let (first, second) = (Rc::new(Page::default()), Rc::new(Page::default()));
        let _one = serve(&folders, 1, &first);
        settle(|| server.calls(|c| c.serves.len()) == 1);
        folders.keep(1, HashSet::new(), None);
        let two = serve(&folders, 2, &second);
        for _ in 0..1000 {
            glib::MainContext::ref_thread_default().iteration(false);
        }
        assert!(
            server.calls(|c| c.stops.is_empty()),
            "the stop waits for the serve in flight"
        );
        server.hold_serves(false);
        settle(|| two.borrow().is_some());
        assert_eq!(*two.borrow(), Some(Ok("http://127.0.0.1:4001/new/".into())));
        assert_eq!(server.calls(|c| (c.serves.len(), c.stops.len())), (2, 1));
        server.queue_watch(stamp("end", false));
        folders.keep(2, HashSet::new(), None);
        settle(|| server.calls(|c| c.stops.len()) == 2);
    })
}

#[test]
fn quitting_stops_every_folder_and_waits_for_the_server_to_answer() {
    on_own_context(|| {
        let server = Arc::new(FakeServer::default());
        let folders = PageFolders::new(server.clone());
        let page = Rc::new(Page::default());
        let one = serve(&folders, 1, &page);
        settle(|| one.borrow().is_some());
        let ended = Rc::new(RefCell::new(false));
        let heard = ended.clone();
        folders.end(move || *heard.borrow_mut() = true);
        assert!(!*ended.borrow(), "the stop has yet to answer");
        settle(|| *ended.borrow());
        assert_eq!(server.calls(|c| c.stops.clone()), [folder()]);
        server.queue_watch(stamp("end", false));
    })
}
