// The main-frame addresses a page has gone to, and which of them a `page.wait --url` takes.

/// One address a page went to: the whole address, and its path with its percent encoding.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PageVisit {
    pub url: String,
    pub path: String,
}

/// The addresses a page has gone to, oldest first, at most [`PageVisitLog::CAPACITY`] of them.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct PageVisitLog {
    pub visits: Vec<PageVisit>,
}

impl PageVisitLog {
    pub const CAPACITY: usize = 100;

    /// Keeps `visit` unless it repeats the last one, answering whether it kept it.
    pub fn record(&mut self, visit: PageVisit) -> bool {
        if self.visits.last() == Some(&visit) {
            return false;
        }
        self.visits.push(visit);
        let over = self.visits.len().saturating_sub(Self::CAPACITY);
        self.visits.drain(..over);
        true
    }

    /// The oldest visit a wait for `text` takes.
    pub fn first_match(&self, text: &str, exact_path: bool) -> Option<&PageVisit> {
        self.visits
            .iter()
            .find(|visit| page_visit_matches(visit, text, exact_path))
    }
}

/// Whether a wait for `text` takes `visit`: its path is `text` with `exact_path`, else its address holds `text`.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn page_visit_matches(visit: &PageVisit, text: &str, exact_path: bool) -> bool {
    if exact_path {
        visit.path == text
    } else {
        visit.url.contains(text)
    }
}

/// `log` with `visit` kept, or none when `visit` repeats its last.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn page_visits_recording(log: PageVisitLog, visit: PageVisit) -> Option<PageVisitLog> {
    let mut log = log;
    log.record(visit).then_some(log)
}

/// The oldest visit of `log` a wait for `text` takes.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn page_visit_first_match(
    log: &PageVisitLog,
    text: &str,
    exact_path: bool,
) -> Option<PageVisit> {
    log.first_match(text, exact_path).cloned()
}
