// The waits `zen page wait` holds on a page: for a message its `window.zen.send` posts, and for an address it goes to.
// The Mac's are `PageMessages` and `PageVisits`. Each wait answers once, on a channel the control thread reads.

use serde_json::Value;
use std::{
    cell::{Cell, RefCell},
    collections::VecDeque,
    sync::mpsc::{Receiver, Sender, channel},
};
use zenterm_core::pages::{PageVisit, PageVisitLog, page_visit_matches};

/// How a wait on a page ended.
#[derive(Clone, Debug, PartialEq)]
pub enum WaitOutcome<T> {
    Reached(T),
    Ended,
    TimedOut,
    Cancelled,
}

/// A wait's number, which ends it early.
pub type WaitId = u64;

/// The waits for a page's messages, oldest first. Each message goes to one wait.
#[derive(Default)]
pub struct PageMessages {
    waits: RefCell<VecDeque<(WaitId, Sender<WaitOutcome<Value>>)>>,
    next: Cell<WaitId>,
    ended: Cell<bool>,
}

impl PageMessages {
    /// Holds a wait for the next message, answered `Ended` at once on a page that has ended.
    pub fn wait(&self) -> (WaitId, Receiver<WaitOutcome<Value>>) {
        let (answer, answered) = channel();
        let id = self.next.get() + 1;
        self.next.set(id);
        if self.ended.get() {
            _ = answer.send(WaitOutcome::Ended);
        } else {
            self.waits.borrow_mut().push_back((id, answer));
        }
        (id, answered)
    }

    /// Gives `value` to the oldest wait whose caller still reads, answering whether one took it.
    pub fn deliver(&self, value: Value) -> bool {
        if self.ended.get() {
            return false;
        }
        loop {
            let Some((_, answer)) = self.waits.borrow_mut().pop_front() else {
                return false;
            };
            if answer.send(WaitOutcome::Reached(value.clone())).is_ok() {
                return true;
            }
        }
    }

    /// Ends wait `id` with `outcome`, unless it was already answered.
    pub fn finish(&self, id: WaitId, outcome: WaitOutcome<Value>) {
        let mut waits = self.waits.borrow_mut();
        if let Some(index) = waits.iter().position(|(held, _)| *held == id)
            && let Some((_, answer)) = waits.remove(index)
        {
            _ = answer.send(outcome);
        }
    }

    /// Answers every held wait `Ended`, leaving later waits open for the page's new opener.
    pub fn end_pending(&self) {
        for (_, answer) in self.waits.take() {
            _ = answer.send(WaitOutcome::Ended);
        }
    }

    /// Answers every wait `Ended`, and every later one at once.
    pub fn end(&self) {
        self.ended.set(true);
        self.end_pending()
    }
}

struct VisitWait {
    id: WaitId,
    text: String,
    exact_path: bool,
    answer: Sender<WaitOutcome<String>>,
}

/// The addresses a page has gone to, and the waits for one.
#[derive(Default)]
pub struct PageVisits {
    log: RefCell<PageVisitLog>,
    waits: RefCell<Vec<VisitWait>>,
    next: Cell<WaitId>,
    ended: Cell<bool>,
}

impl PageVisits {
    /// Keeps `visit` unless it repeats the last one, and answers each wait it matches.
    pub fn record(&self, visit: PageVisit) {
        if self.ended.get() || !self.log.borrow_mut().record(visit.clone()) {
            return;
        }
        self.waits.borrow_mut().retain(|wait| {
            if !page_visit_matches(&visit, &wait.text, wait.exact_path) {
                return true;
            }
            _ = wait.answer.send(WaitOutcome::Reached(visit.url.clone()));
            false
        })
    }

    /// Waits for an address that holds `text`, or whose path is `text` with `exact_path`. An earlier visit answers
    /// at once.
    pub fn wait(&self, text: &str, exact_path: bool) -> (WaitId, Receiver<WaitOutcome<String>>) {
        let (answer, answered) = channel();
        let id = self.next.get() + 1;
        self.next.set(id);
        let reached = self.log.borrow().first_match(text, exact_path).cloned();
        match reached {
            Some(visit) => _ = answer.send(WaitOutcome::Reached(visit.url)),
            None if self.ended.get() => _ = answer.send(WaitOutcome::Ended),
            None => self.waits.borrow_mut().push(VisitWait {
                id,
                text: text.to_string(),
                exact_path,
                answer,
            }),
        }
        (id, answered)
    }

    /// Ends wait `id` with `outcome`, unless it was already answered.
    pub fn finish(&self, id: WaitId, outcome: WaitOutcome<String>) {
        let mut waits = self.waits.borrow_mut();
        if let Some(index) = waits.iter().position(|wait| wait.id == id) {
            _ = waits.remove(index).answer.send(outcome);
        }
    }

    /// Answers every wait `Ended`, and every later one at once.
    pub fn end(&self) {
        self.ended.set(true);
        for wait in self.waits.take() {
            _ = wait.answer.send(WaitOutcome::Ended);
        }
    }
}
