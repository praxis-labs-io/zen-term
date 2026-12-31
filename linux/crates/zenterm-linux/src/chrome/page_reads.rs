// The scripts an agent's reads run in a page, each raced against its deadline. The Mac's is `PageScriptReads`.

use super::page_surface::{PageSurface, READ_WORLD};
use gtk4::{gio, glib};
use serde::de::DeserializeOwned;
use std::{cell::RefCell, rc::Rc, time::Duration};
use webkit6::{javascriptcore as jsc, prelude::*};
use zenterm_core::{
    control::{PageLink, PageOverflow},
    pages::{LINKS_SCRIPT, PageScriptFailure, RETURNS_JSON_SCRIPT, WIDTHS_SCRIPT},
};

/// How long a read's script may run, as the Mac's `Waits.script`.
pub const SCRIPT_WAIT: Duration = Duration::from_secs(10);

type Done<T> = Box<dyn FnOnce(Result<T, PageScriptFailure>)>;

/// The text the page's body shows.
pub fn text(
    page: &Rc<PageSurface>,
    done: impl FnOnce(Result<String, PageScriptFailure>) + 'static,
) {
    let view = page.view().clone();
    race(page, Box::new(done), move |cancel, answer| {
        view.evaluate_javascript(
            "document.body ? document.body.innerText : ''",
            None,
            None,
            Some(&cancel),
            move |read| answer(read.map(|value| value.to_str().to_string()).map_err(threw)),
        )
    })
}

/// The links the page shows, read in zen's own world so a page that patches the DOM's prototypes cannot change them.
pub fn links(
    page: &Rc<PageSurface>,
    done: impl FnOnce(Result<Vec<PageLink>, PageScriptFailure>) + 'static,
) {
    call_for_json(
        page,
        LINKS_SCRIPT.to_string(),
        Some(READ_WORLD),
        Box::new(done),
    )
}

/// How much wider than its viewport the page's document is, none when it fits.
pub fn overflow(
    page: &Rc<PageSurface>,
    done: impl FnOnce(Result<Option<PageOverflow>, PageScriptFailure>) + 'static,
) {
    let measured = move |widths: Result<Vec<i64>, PageScriptFailure>| {
        done(widths.map(|widths| match widths[..] {
            [document, viewport] if document > viewport => {
                Some(PageOverflow { document, viewport })
            }
            _ => None,
        }))
    };
    call_for_json(
        page,
        WIDTHS_SCRIPT.to_string(),
        Some(READ_WORLD),
        Box::new(measured),
    )
}

/// Runs `script` in the page's own world as the body of an async function, and answers the JSON of its value.
pub fn evaluate(
    page: &Rc<PageSurface>,
    script: &str,
    done: impl FnOnce(Result<String, PageScriptFailure>) + 'static,
) {
    let body =
        format!("const value = await (async () => {{\n{script}\n}})();\n{RETURNS_JSON_SCRIPT}");
    let view = page.view().clone();
    race(page, Box::new(done), move |cancel, answer| {
        view.call_async_javascript_function(&body, None, None, None, Some(&cancel), move |ran| {
            answer(ran.map_err(threw).and_then(|value| json_of(&value)))
        })
    })
}

fn call_for_json<T: DeserializeOwned + 'static>(
    page: &Rc<PageSurface>,
    body: String,
    world: Option<&'static str>,
    done: Done<T>,
) {
    let view = page.view().clone();
    race(page, done, move |cancel, answer| {
        view.call_async_javascript_function(&body, None, world, None, Some(&cancel), move |ran| {
            let read = ran.map_err(threw).and_then(|value| {
                let json = value.to_json(0).map(String::from).unwrap_or_default();
                serde_json::from_str(&json).map_err(|error| PageScriptFailure::Unencodable {
                    reason: error.to_string(),
                })
            });
            answer(read)
        })
    })
}

fn json_of(value: &jsc::Value) -> Result<String, PageScriptFailure> {
    if value.is_string() {
        return Ok(value.to_str().to_string());
    }
    let reason = value
        .object_get_property("unencodable")
        .filter(|reason| reason.is_string())
        .map(|reason| reason.to_str().to_string());
    Err(PageScriptFailure::Unencodable {
        reason: reason.unwrap_or_default(),
    })
}

fn threw(error: glib::Error) -> PageScriptFailure {
    PageScriptFailure::Threw {
        message: error.message().to_string(),
    }
}

// A load that commits another document while the script runs ends the read, as the Mac's `PageScriptRaces` does.
fn race<T: 'static>(
    page: &Rc<PageSurface>,
    done: Done<T>,
    start: impl FnOnce(gio::Cancellable, Done<T>),
) {
    let once = Rc::new(RefCell::new(Some(done)));
    let cancel = gio::Cancellable::new();
    let late = (once.clone(), cancel.clone());
    glib::timeout_add_local_once(SCRIPT_WAIT, move || {
        if let Some(done) = late.0.take() {
            late.1.cancel();
            done(Err(PageScriptFailure::TimedOut {
                seconds: SCRIPT_WAIT.as_secs_f64(),
            }))
        }
    });
    let (document, weak) = (page.bridge().document(), Rc::downgrade(page));
    start(
        cancel,
        Box::new(move |answer| {
            let Some(done) = once.take() else { return };
            let replaced = weak
                .upgrade()
                .is_none_or(|page| page.bridge().document() != document);
            done(if replaced {
                Err(PageScriptFailure::Replaced)
            } else {
                answer
            })
        }),
    )
}
