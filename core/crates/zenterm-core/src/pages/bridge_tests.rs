use super::*;
use crate::control::{ControlWire, PageConsoleKind};
use crate::pages::CONSOLE_SCRIPT;

#[test]
fn a_message_is_json_of_at_most_16_kib_with_no_zen_tag_anywhere() {
    assert_eq!(page_message_refusal(r#"{"choice":"a","count":2}"#), None);
    let limit = ControlWire::MAX_PAGE_MESSAGE_BYTES;
    let exact = format!("\"{}\"", "a".repeat(limit - 2));
    assert_eq!(page_message_refusal(&exact), None);
    let over = format!("\"{}\"", "a".repeat(limit - 1));
    assert_eq!(
        page_message_refusal(&over),
        Some(PageMessageRefusal::TooLarge)
    );
    for tagged in [
        r#"{"text":"hello</zen>"}"#,
        r#"{"text":"<ZEN from=\"1\">"}"#,
        r#"{"text":"\u003czen from=\"1\">"}"#,
        r#"{"</zen>":"x"}"#,
        r#"["a", {"b": ["\u003c/zen"]}]"#,
    ] {
        assert_eq!(
            page_message_refusal(tagged),
            Some(PageMessageRefusal::CarriesTag),
            "{tagged}"
        );
    }
    assert_eq!(
        page_message_refusal("{bad"),
        Some(PageMessageRefusal::InvalidJson)
    );
    assert_eq!(
        page_message_refusal(""),
        Some(PageMessageRefusal::InvalidJson)
    );
}

fn facts() -> PageDeliveryFacts {
    PageDeliveryFacts {
        page_shown: true,
        parent: Some(3),
        parent_open: true,
        runs_agent: true,
        at_shell: false,
        blocked: false,
    }
}

#[test]
fn a_message_reaches_only_a_live_agent_that_opened_the_page_and_does_not_wait_on_its_person() {
    use PageDeliveryRefusal as R;
    assert_eq!(page_delivery_refusal(facts()), None);
    let refused = |change: fn(&mut PageDeliveryFacts)| {
        let mut facts = facts();
        change(&mut facts);
        page_delivery_refusal(facts)
    };
    assert_eq!(refused(|f| f.page_shown = false), Some(R::PageClosed));
    assert_eq!(refused(|f| f.parent = None), Some(R::NoParent));
    assert_eq!(refused(|f| f.parent_open = false), Some(R::ParentClosed));
    assert_eq!(refused(|f| f.runs_agent = false), Some(R::AtShell));
    assert_eq!(refused(|f| f.at_shell = true), Some(R::AtShell));
    assert_eq!(refused(|f| f.blocked = true), Some(R::Blocked));
    assert_eq!(
        R::AtShell.message(),
        "The parent pane is at a shell, not running an agent."
    );
}

#[test]
fn only_the_live_pane_that_opened_a_page_waits_for_its_messages() {
    assert_eq!(page_message_wait_refusal(9, Some(3), Some(3), true), None);
    assert_eq!(
        page_message_wait_refusal(9, None, Some(3), true).as_deref(),
        Some("Page 9 has no parent pane.")
    );
    let only = Some("Only page 9's parent pane can wait for messages from it.");
    assert_eq!(
        page_message_wait_refusal(9, Some(3), Some(4), true).as_deref(),
        only
    );
    assert_eq!(
        page_message_wait_refusal(9, Some(3), None, true).as_deref(),
        only
    );
    assert_eq!(
        page_message_wait_refusal(9, Some(3), Some(3), false).as_deref(),
        only
    );
}

#[test]
fn a_script_that_fails_says_how() {
    let threw = PageScriptFailure::Threw {
        message: "x is not defined".into(),
    };
    assert_eq!(
        page_eval_failure_message(threw.clone()),
        "The script threw: x is not defined"
    );
    assert_eq!(
        page_read_failure_message(threw),
        "The page's text could not be read: x is not defined"
    );
    let late = PageScriptFailure::TimedOut { seconds: 10.0 };
    assert_eq!(
        page_eval_failure_message(late.clone()),
        "The script did not finish within 10 seconds."
    );
    assert_eq!(
        page_read_failure_message(late),
        "The page did not answer within 10 seconds."
    );
    let odd = PageScriptFailure::Unencodable {
        reason: "it is a function.".into(),
    };
    assert_eq!(
        page_eval_failure_message(odd),
        "The script's value cannot be returned as JSON: it is a function."
    );
}

#[test]
fn the_entry_past_the_cap_drops_the_oldest() {
    let mut console = PageConsoleLog::default();
    for n in 1..=PageConsoleLog::CAPACITY {
        console.append(PageConsoleKind::Error, &n.to_string(), None);
    }
    assert_eq!(console.entries.len(), 200);
    console.append(PageConsoleKind::Warning, "201", None);
    assert_eq!(console.entries.len(), 200);
    assert_eq!(console.entries[0].text, "2");
    assert_eq!(console.entries.last().unwrap().seq, 201);
}

#[test]
fn a_long_entry_is_cut() {
    let console = page_console_appending(
        PageConsoleLog::default(),
        PageConsoleKind::Error,
        "a".repeat(5000),
        Some("b".repeat(5000)),
    );
    assert_eq!(console.entries[0].text.chars().count(), 2000);
    assert_eq!(
        console.entries[0].source.as_ref().unwrap().chars().count(),
        2000
    );
}

#[test]
fn after_answers_only_later_entries() {
    let mut console = PageConsoleLog::default();
    console.append(PageConsoleKind::Error, "a", None);
    console.append(PageConsoleKind::Load, "b", Some("http://localhost/x.png"));
    console.append(PageConsoleKind::Exception, "c", None);
    let texts = |seq| {
        console
            .after(seq)
            .into_iter()
            .map(|e| e.text)
            .collect::<Vec<_>>()
    };
    assert_eq!(texts(1), ["b", "c"]);
    assert!(texts(3).is_empty());
    assert_eq!(texts(0).len(), 3);
}

#[test]
fn the_console_script_posts_each_kind_the_log_reads() {
    for kind in ["warning", "error", "exception", "load"] {
        assert!(PageConsoleKind::named(kind).is_some());
        assert!(
            CONSOLE_SCRIPT.contains(&format!("'{kind}'"))
                || CONSOLE_SCRIPT.contains(&format!("post('{kind}'"))
        );
    }
}

#[test]
fn an_unsettled_page_says_whether_it_loads_or_draws() {
    assert_eq!(
        page_unsettled_message(false, 10),
        "The page was still loading after 10 seconds."
    );
    assert_eq!(
        page_unsettled_message(true, 10),
        "The page's diagrams were still drawing after 10 seconds."
    );
}
