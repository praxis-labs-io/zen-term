use super::page_bridge::{NOT_A_SENDER, PageBridge, Posted, may_send};
use serde_json::json;
use std::{cell::RefCell, rc::Rc};
use zenterm_core::control::PageConsoleKind;

const SERVED: &str = "http://127.0.0.1:4000/tok/";

fn posted(href: &str, origin: &str) -> Posted {
    Posted {
        json: "1".into(),
        href: href.into(),
        origin: origin.into(),
    }
}

fn serves(address: &str) -> bool {
    address.starts_with(SERVED)
}

#[test]
fn only_a_view_and_a_document_both_served_or_on_loopback_may_send() {
    let served = format!("{SERVED}tracker.html");
    let page = posted(&served, "http://127.0.0.1:4000");
    assert!(may_send(Some(&served), &page, &serves));
    let dev = posted("http://localhost:5173/", "http://localhost:5173");
    assert!(may_send(Some("http://localhost:5173/"), &dev, &serves));
    let site = posted("https://example.com/", "https://example.com");
    assert!(
        !may_send(Some("https://example.com/"), &site, &serves),
        "a website"
    );
    assert!(
        !may_send(Some(&served), &site, &serves),
        "a website that started a navigation to a served page and sent while it was pending"
    );
    assert!(
        !may_send(Some("https://example.com/"), &page, &serves),
        "a served document the view has navigated away from"
    );
    let left = posted("https://example.com/", "http://127.0.0.1:4000");
    assert!(
        !may_send(Some(&served), &left, &serves),
        "a document whose address left for a website"
    );
    let opaque = posted(&served, "null");
    assert!(
        !may_send(Some(&served), &opaque, &serves),
        "a sandboxed document"
    );
    assert!(!may_send(None, &page, &serves), "a view that shows nothing");
    let file = posted("file:///home/drew/a.html", "file://");
    assert!(
        !may_send(Some("file:///home/drew/a.html"), &file, &serves),
        "a file not served"
    );
}

fn received(bridge: &PageBridge, shown: &str, body: &str) -> Rc<RefCell<Vec<Option<String>>>> {
    let answers = Rc::new(RefCell::new(vec![]));
    let heard = answers.clone();
    bridge.received(
        Some(shown),
        &serves,
        body,
        Box::new(move |answer| heard.borrow_mut().push(answer)),
    );
    answers
}

fn body(json: &str, href: &str) -> String {
    json!({"json": json, "href": href, "origin": "http://127.0.0.1:4000"}).to_string()
}

#[test]
fn a_message_goes_to_a_wait_first_and_else_to_the_pages_agent() {
    let bridge = PageBridge::default();
    let delivered = Rc::new(RefCell::new(vec![]));
    let heard = delivered.clone();
    bridge.on_message(move |json, answer| {
        heard.borrow_mut().push(json);
        answer(Some("The parent pane is closed.".into()))
    });
    let page = format!("{SERVED}a.html");
    let (_, waited) = bridge.messages.wait();
    let first = received(&bridge, &page, &body(r#"{"choice":"a"}"#, &page));
    assert_eq!(*first.borrow(), [None]);
    assert_eq!(
        waited.try_recv(),
        Ok(super::page_waits::WaitOutcome::Reached(
            json!({"choice": "a"})
        ))
    );
    let second = received(&bridge, &page, &body("2", &page));
    assert_eq!(*delivered.borrow(), ["2"]);
    assert_eq!(
        *second.borrow(),
        [Some("The parent pane is closed.".into())]
    );
}

#[test]
fn a_refused_message_reaches_no_one() {
    let bridge = PageBridge::default();
    bridge.on_message(|_, _| panic!("a refused message reached the agent"));
    let page = format!("{SERVED}a.html");
    let site = "https://example.com/";
    let from_a_site = received(&bridge, &page, &body("1", site));
    assert_eq!(*from_a_site.borrow(), [Some(NOT_A_SENDER.into())]);
    let tagged = received(&bridge, &page, &body(r#""</zen>""#, &page));
    assert_eq!(
        *tagged.borrow(),
        [Some("Message cannot contain a <zen or </zen tag.".into())]
    );
    let shapeless = received(&bridge, &page, r#"{"json": 1}"#);
    assert_eq!(*shapeless.borrow(), [Some(NOT_A_SENDER.into())]);
    let unopened = PageBridge::default();
    let alone = received(&unopened, &page, &body("1", &page));
    assert_eq!(
        *alone.borrow(),
        [Some("This page has no parent pane.".into())]
    );
}

#[test]
fn the_console_keeps_each_kind_its_script_posts_and_drops_any_other() {
    let bridge = PageBridge::default();
    bridge.logged(r#"{"kind": "error", "text": "broke", "source": ""}"#);
    bridge.logged(
        r#"{"kind": "load", "text": "img did not load", "source": "http://localhost/x.png"}"#,
    );
    bridge.logged(r#"{"kind": "log", "text": "quiet"}"#);
    bridge.logged("not json");
    let entries = bridge.console_after(0);
    let kinds: Vec<_> = entries.iter().map(|entry| entry.kind).collect();
    assert_eq!(kinds, [PageConsoleKind::Error, PageConsoleKind::Load]);
    assert_eq!(entries[0].source, None);
    assert_eq!(bridge.console_after(1).len(), 1);
}

#[test]
fn a_visit_keeps_its_path_with_its_percent_encoding() {
    let bridge = PageBridge::default();
    bridge.visited("http://localhost:8765/a%20b/callback?code=1");
    let (_, exact) = bridge.visits.wait("/a%20b/callback", true);
    assert_eq!(
        exact.try_recv(),
        Ok(super::page_waits::WaitOutcome::Reached(
            "http://localhost:8765/a%20b/callback?code=1".into()
        ))
    );
}
