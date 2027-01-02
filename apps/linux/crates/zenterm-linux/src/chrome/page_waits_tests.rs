use super::page_waits::{PageMessages, PageVisits, WaitOutcome};
use serde_json::json;
use zenterm_core::pages::PageVisit;

fn visit(url: &str, path: &str) -> PageVisit {
    PageVisit {
        url: url.into(),
        path: path.into(),
    }
}

#[test]
fn each_message_goes_to_the_oldest_wait_once() {
    let messages = PageMessages::default();
    assert!(
        !messages.deliver(json!(0)),
        "no wait holds a message sent before it"
    );
    let (_, first) = messages.wait();
    let (_, second) = messages.wait();
    assert!(messages.deliver(json!({"choice": "a"})));
    assert_eq!(
        first.try_recv(),
        Ok(WaitOutcome::Reached(json!({"choice": "a"})))
    );
    assert!(second.try_recv().is_err());
    assert!(messages.deliver(json!(2)));
    assert_eq!(second.try_recv(), Ok(WaitOutcome::Reached(json!(2))));
    assert!(!messages.deliver(json!(3)));
}

#[test]
fn a_wait_whose_caller_left_never_takes_a_message() {
    let messages = PageMessages::default();
    let (_, gone) = messages.wait();
    drop(gone);
    let (_, held) = messages.wait();
    assert!(messages.deliver(json!(1)));
    assert_eq!(held.try_recv(), Ok(WaitOutcome::Reached(json!(1))));
    let (_, gone) = messages.wait();
    drop(gone);
    assert!(!messages.deliver(json!(2)), "it goes to the agent instead");
}

#[test]
fn a_finished_wait_takes_nothing_and_answers_once() {
    let messages = PageMessages::default();
    let (id, timed) = messages.wait();
    messages.finish(id, WaitOutcome::TimedOut);
    messages.finish(id, WaitOutcome::Cancelled);
    assert_eq!(
        timed.try_iter().collect::<Vec<_>>(),
        [WaitOutcome::TimedOut]
    );
    assert!(!messages.deliver(json!(1)));
}

#[test]
fn ending_answers_waits_in_flight_and_every_later_one() {
    let messages = PageMessages::default();
    let (_, held) = messages.wait();
    messages.end_pending();
    assert_eq!(held.try_recv(), Ok(WaitOutcome::Ended));
    let (_, later) = messages.wait();
    assert!(later.try_recv().is_err(), "a new opener's wait stays open");
    messages.end();
    assert_eq!(later.try_recv(), Ok(WaitOutcome::Ended));
    assert_eq!(messages.wait().1.try_recv(), Ok(WaitOutcome::Ended));
    assert!(!messages.deliver(json!(1)));
}

#[test]
fn a_visit_wait_takes_an_earlier_visit_or_the_next_that_matches() {
    let visits = PageVisits::default();
    visits.record(visit("https://login.example.com/", "/"));
    visits.record(visit("http://localhost:8765/callback?code=1", "/callback"));
    let (_, early) = visits.wait("/callback", false);
    assert_eq!(
        early.try_recv(),
        Ok(WaitOutcome::Reached(
            "http://localhost:8765/callback?code=1".into()
        ))
    );
    let (_, exact) = visits.wait("/done", true);
    let (_, other) = visits.wait("/elsewhere", false);
    visits.record(visit("http://localhost:8765/done/not", "/done/not"));
    assert!(exact.try_recv().is_err());
    visits.record(visit("http://localhost:8765/done", "/done"));
    assert_eq!(
        exact.try_recv(),
        Ok(WaitOutcome::Reached("http://localhost:8765/done".into()))
    );
    assert!(other.try_recv().is_err());
    visits.end();
    assert_eq!(other.try_recv(), Ok(WaitOutcome::Ended));
    assert_eq!(
        visits.wait("/x", false).1.try_recv(),
        Ok(WaitOutcome::Ended)
    );
}

#[test]
fn a_finished_visit_wait_is_not_answered_by_a_later_visit() {
    let visits = PageVisits::default();
    let (id, cancelled) = visits.wait("/callback", false);
    visits.finish(id, WaitOutcome::Cancelled);
    visits.record(visit("https://example.com/callback", "/callback"));
    assert_eq!(
        cancelled.try_iter().collect::<Vec<_>>(),
        [WaitOutcome::Cancelled]
    );
    let (_, later) = visits.wait("/callback", false);
    assert_eq!(
        later.try_recv(),
        Ok(WaitOutcome::Reached("https://example.com/callback".into()))
    );
}
