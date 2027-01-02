use super::{Changes, named_page, typed_address};
use gtk4::glib;
use std::{cell::RefCell, rc::Rc};

fn turn_until(done: impl Fn() -> bool) {
    let context = glib::MainContext::ref_thread_default();
    for _ in 0..10_000 {
        if done() {
            return;
        }
        context.iteration(false);
    }
    panic!("the main loop never got there");
}

#[test]
fn a_change_reported_while_its_caller_holds_the_shell_is_heard_after_it_lets_go() {
    glib::MainContext::new()
        .with_thread_default(|| {
            let shell = Rc::new(RefCell::new(0));
            let changes = Rc::new(Changes::default());
            let read = shell.clone();
            let heard = Rc::new(RefCell::new(vec![]));
            let into = heard.clone();
            changes.listen(move || into.borrow_mut().push(*read.borrow()));
            {
                let mut held = shell.borrow_mut();
                *held = 1;
                changes.tell();
                changes.tell();
                *held = 2;
            }
            turn_until(|| !heard.borrow().is_empty());
            assert_eq!(
                *heard.borrow(),
                [2],
                "heard once, with what the caller left"
            );
        })
        .unwrap()
}

#[test]
fn text_that_would_only_run_a_search_names_no_page() {
    let linear = Some("https://linear.app".to_string());
    assert_eq!(named_page("linear.app", None), linear);
    assert_eq!(typed_address("linear.app", None).ok(), linear);
    assert_eq!(named_page("split pane", None), None);
    assert!(typed_address("split pane", None).is_ok());
}
