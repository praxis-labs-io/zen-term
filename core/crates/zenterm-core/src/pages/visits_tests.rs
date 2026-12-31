use super::*;

fn visit(url: &str, path: &str) -> PageVisit {
    PageVisit {
        url: url.into(),
        path: path.into(),
    }
}

#[test]
fn a_wait_takes_the_first_address_that_holds_its_text() {
    let mut log = PageVisitLog::default();
    log.record(visit("https://login.example.com/", "/"));
    let early = visit("http://localhost:8765/callback?code=1", "/callback");
    log.record(early.clone());
    assert_eq!(log.first_match("/callback", false), Some(&early));
    assert_eq!(log.first_match("/done", false), None);
}

#[test]
fn an_exact_path_ignores_the_query_and_other_paths() {
    let mut log = PageVisitLog::default();
    let login = visit(
        "https://login.test/?redirect_uri=https://app.test/callback",
        "/",
    );
    log.record(login.clone());
    log.record(visit("https://app.test/callback/other", "/callback/other"));
    log.record(visit("https://app.test/login#/callback", "/login"));
    assert_eq!(log.first_match("/callback", false), Some(&login));
    assert_eq!(log.first_match("/callback", true), None);
    let callback = visit("https://app.test/callback?code=1", "/callback");
    log.record(callback.clone());
    assert_eq!(log.first_match("/callback", true), Some(&callback));
}

#[test]
fn a_repeat_is_not_kept_and_the_oldest_drops_past_the_cap() {
    let mut log = PageVisitLog::default();
    assert!(log.record(visit("http://a/", "/")));
    assert!(!log.record(visit("http://a/", "/")));
    assert_eq!(
        page_visits_recording(log.clone(), visit("http://a/", "/")),
        None
    );
    for n in 0..PageVisitLog::CAPACITY {
        log.record(visit(&format!("http://a/{n}"), &format!("/{n}")));
    }
    assert_eq!(log.visits.len(), PageVisitLog::CAPACITY);
    assert_eq!(log.visits[0].path, "/0");
}
