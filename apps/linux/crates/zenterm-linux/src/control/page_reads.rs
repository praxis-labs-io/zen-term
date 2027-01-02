// zen's page reads: page.read, page.eval, page.console and page.wait, run on the GTK thread's page and answered here.
// The Mac's are `PageResponder.readPage`, `evalPage`, `consolePage` and `waitPage`.

use super::{
    handler::{Handler, Main, Server},
    ops::Terminals,
    pages::{find_page, reach},
    scene::{At, Scene, error},
};
use crate::features::{
    pages::page_reads::{self, SCRIPT_WAIT},
    pages::page_surface::{PageSurface, SETTLE},
    pages::page_waits::{WaitId, WaitOutcome},
    pages::pages,
};
use serde::Serialize;
use serde_json::Value;
use std::{
    cell::RefCell,
    rc::Rc,
    sync::mpsc::{self, Receiver, RecvTimeoutError},
    time::{Duration, Instant},
};
use zenterm_core::{
    control::{
        ControlError, ControlErrorCode as Code, ControlRequest, ControlWire, ListPane,
        PageConsoleResult, PageEvalResult, PageResult, PaneAddress, WaitReason, WaitResult,
    },
    pages::{page_eval_failure_message, page_message_wait_refusal, page_read_failure_message},
};

// A read settles, then runs up to three scripts; the margin covers a tab that closed before it answered.
const READ_ANSWER: Duration = Duration::from_secs(SETTLE.as_secs() + 3 * SCRIPT_WAIT.as_secs() + 5);
// How often a wait looks for a caller that hung up, so the next message goes to the agent instead.
const HANGUP_CHECK: Duration = Duration::from_millis(250);

type Answer<T> = Receiver<Result<T, ControlError>>;

/// page.read: the page's address, title, status and text once it settles, and its links when asked.
pub fn read<S: Server, M: Main>(
    handler: &Handler<S, M>,
    req: &ControlRequest,
    facts: Terminals,
) -> Result<Value, ControlError> {
    let held = req.clone();
    let (token, answered) = handler
        .main
        .call(Box::new(move |sc| start_read(sc, &held, &facts)))??;
    encode(answer(token, &answered, READ_ANSWER)?)
}

/// page.eval: the JSON value of a script run in the page as the body of an async function.
pub fn eval<S: Server, M: Main>(
    handler: &Handler<S, M>,
    req: &ControlRequest,
    facts: Terminals,
) -> Result<Value, ControlError> {
    let Some(script) = req.args.script.clone() else {
        return Err(error(Code::BadRequest, "page.eval needs a script."));
    };
    if req.args.animate == Some(true) {
        return Err(error(
            Code::Refused,
            "ZenTerm for Linux does not animate a page while a script runs yet.",
        ));
    }
    let held = req.clone();
    let (token, answered) = handler
        .main
        .call(Box::new(move |sc| start_eval(sc, &held, &facts, script)))??;
    let within = Duration::from_secs(SETTLE.as_secs() + SCRIPT_WAIT.as_secs() + 5);
    encode(answer(token, &answered, within)?)
}

/// page.console: what the page has logged past `after`, at once.
pub fn console<S: Server, M: Main>(
    handler: &Handler<S, M>,
    req: &ControlRequest,
    facts: Terminals,
) -> Result<Value, ControlError> {
    let held = req.clone();
    let result = handler.main.call(Box::new(move |sc| {
        let (_, token, page) = shown(sc, &held, &facts, "read its console")?;
        let entries = page
            .bridge()
            .console_after(held.args.after.unwrap_or_default());
        Ok::<_, ControlError>(PageConsoleResult {
            pane: token,
            entries,
        })
    }))??;
    encode(result)
}

/// page.wait: the first visit to an address holding `url`, or with none the next message the page sends. A message
/// wait is the parent's alone.
pub fn wait<S: Server, M: Main>(
    handler: &Handler<S, M>,
    req: &ControlRequest,
    facts: Terminals,
) -> Result<Value, ControlError> {
    if req.args.url.as_deref() == Some("") {
        return Err(error(
            Code::BadRequest,
            "page.wait needs a non-empty url to wait for.",
        ));
    }
    let seconds = req
        .args
        .timeout
        .unwrap_or(ControlWire::DEFAULT_PANE_WAIT)
        .clamp(1, ControlWire::LONGEST_PANE_WAIT);
    let held = req.clone();
    let waiting = handler
        .main
        .call(Box::new(move |sc| start_wait(sc, &held, &facts)))??;
    let deadline = Instant::now() + Duration::from_secs(seconds as u64);
    let outcome = loop {
        match waiting.answered.recv_timeout(HANGUP_CHECK) {
            Ok(outcome) => break outcome,
            Err(RecvTimeoutError::Disconnected) => break WaitOutcome::Ended,
            Err(RecvTimeoutError::Timeout) if super::hung_up() => {
                finish(handler, &waiting, true);
                return Err(error(Code::Failed, "The caller hung up."));
            }
            Err(RecvTimeoutError::Timeout) if Instant::now() >= deadline => {
                finish(handler, &waiting, false);
                break waiting
                    .answered
                    .recv_timeout(HANGUP_CHECK)
                    .unwrap_or(WaitOutcome::TimedOut);
            }
            Err(RecvTimeoutError::Timeout) => {}
        }
    };
    let token = waiting.token;
    let listed = handler.main.call(Box::new(move |sc| {
        let at = sc
            .find_pane(&PaneAddress::Token(token), &Terminals::new())
            .ok()?;
        Some(sc.list_pane(at, &Terminals::new()))
    }))?;
    let mut result = waited(listed.unwrap_or(waiting.listed));
    match outcome {
        WaitOutcome::Reached(Reached::Url(url)) => {
            result.reason = WaitReason::Url;
            result.url = Some(url)
        }
        WaitOutcome::Reached(Reached::Message(value)) => {
            result.reason = WaitReason::Message;
            result.value = Some(value)
        }
        WaitOutcome::Ended => result.reason = WaitReason::Closed,
        WaitOutcome::TimedOut | WaitOutcome::Cancelled => result.reason = WaitReason::Timeout,
    }
    encode(result)
}

fn encode(result: impl Serialize) -> Result<Value, ControlError> {
    serde_json::to_value(result).map_err(|e| error(Code::Failed, e.to_string()))
}

fn answer<T>(token: i64, answered: &Answer<T>, within: Duration) -> Result<T, ControlError> {
    answered.recv_timeout(within).map_err(|_| {
        error(
            Code::NotFound,
            format!("Page {token} closed before it answered."),
        )
    })?
}

fn shown(
    sc: &Scene,
    req: &ControlRequest,
    facts: &Terminals,
    act: &str,
) -> Result<(At, i64, Rc<PageSurface>), ControlError> {
    let (at, token) = located(sc, req, facts)?;
    Ok((at, token, loaded(at, token, act)?))
}

fn located(sc: &Scene, req: &ControlRequest, facts: &Terminals) -> Result<(At, i64), ControlError> {
    reach(sc, req, facts)?;
    find_page(sc, req, facts)
}

fn loaded(at: At, token: i64, act: &str) -> Result<Rc<PageSurface>, ControlError> {
    pages::shown(at.pane).ok_or_else(|| {
        error(
            Code::Refused,
            format!("Page {token} has not loaded yet. Show its tab, then {act}."),
        )
    })
}

// A failure covering the page answers its address and error, never the text of the page beneath it.
fn covered(page: &PageSurface, token: i64) -> Option<PageResult> {
    let load = page.load_state();
    load.error.as_ref()?;
    Some(PageResult {
        pane: token,
        url: load.url,
        title: load.title,
        status: load.status,
        error: load.error,
        text: None,
        links: None,
        downloads: None,
        overflow: None,
        bounds: None,
        viewport: None,
    })
}

fn start_read(
    sc: &mut Scene,
    req: &ControlRequest,
    facts: &Terminals,
) -> Result<(i64, Answer<PageResult>), ControlError> {
    let (_, token, page) = shown(sc, req, facts, "read it")?;
    let (done, answered) = mpsc::channel();
    let wants_links = req.args.links == Some(true);
    let settled = page.clone();
    page.when_settled(move |load| {
        if let Some(result) = covered(&settled, token) {
            _ = done.send(Ok(result));
            return;
        }
        let unreadable = |failure| error(Code::Refused, page_read_failure_message(failure));
        let result = Rc::new(RefCell::new(PageResult {
            pane: token,
            url: load.url,
            title: load.title,
            status: load.status,
            error: load.error,
            text: None,
            links: None,
            downloads: None,
            overflow: None,
            bounds: None,
            viewport: None,
        }));
        let page = settled.clone();
        page_reads::text(&settled, move |text| {
            let text = match text {
                Ok(text) => text,
                Err(failure) => {
                    _ = done.send(covered(&page, token).ok_or_else(|| unreadable(failure)));
                    return;
                }
            };
            result.borrow_mut().text = Some(text);
            let measure = {
                let (page, result, done) = (page.clone(), result.clone(), done.clone());
                move || {
                    let read = page.clone();
                    page_reads::overflow(&page, move |overflow| {
                        let answered = overflow.map(|overflow| {
                            let mut result = result.borrow().clone();
                            result.overflow = overflow;
                            result
                        });
                        let covered = covered(&read, token);
                        _ = done.send(match covered {
                            Some(covered) => Ok(covered),
                            None => answered.map_err(unreadable),
                        })
                    })
                }
            };
            if !wants_links {
                return measure();
            }
            page_reads::links(&page, move |links| match links {
                Ok(links) => {
                    result.borrow_mut().links = Some(links);
                    measure()
                }
                Err(failure) => _ = done.send(Err(unreadable(failure))),
            })
        })
    });
    Ok((token, answered))
}

fn start_eval(
    sc: &mut Scene,
    req: &ControlRequest,
    facts: &Terminals,
    script: String,
) -> Result<(i64, Answer<PageEvalResult>), ControlError> {
    let (_, token, page) = shown(sc, req, facts, "run script in it")?;
    let (done, answered) = mpsc::channel();
    let settled = page.clone();
    page.when_settled(move |load| {
        if let Some(failed) = load.error {
            _ = done.send(Err(error(Code::Refused, failed)));
            return;
        }
        page_reads::evaluate(&settled, &script, move |ran| {
            let result = ran
                .map_err(|failure| error(Code::Refused, page_eval_failure_message(failure)))
                .and_then(|json| {
                    serde_json::from_str(&json).map_err(|e| {
                        error(
                            Code::Refused,
                            format!("The script's value could not be read: {e}"),
                        )
                    })
                })
                .map(|value| PageEvalResult {
                    pane: token,
                    value,
                    animated: None,
                    error: None,
                });
            _ = done.send(result)
        })
    });
    Ok((token, answered))
}

enum Reached {
    Url(String),
    Message(Value),
}

enum Answered {
    Url(Receiver<WaitOutcome<String>>),
    Message(Receiver<WaitOutcome<Value>>),
}

impl Answered {
    fn recv_timeout(&self, within: Duration) -> Result<WaitOutcome<Reached>, RecvTimeoutError> {
        match self {
            Self::Url(answered) => answered
                .recv_timeout(within)
                .map(|outcome| reached(outcome, Reached::Url)),
            Self::Message(answered) => answered
                .recv_timeout(within)
                .map(|outcome| reached(outcome, Reached::Message)),
        }
    }
}

fn reached<T>(outcome: WaitOutcome<T>, as_reached: fn(T) -> Reached) -> WaitOutcome<Reached> {
    match outcome {
        WaitOutcome::Reached(value) => WaitOutcome::Reached(as_reached(value)),
        WaitOutcome::Ended => WaitOutcome::Ended,
        WaitOutcome::TimedOut => WaitOutcome::TimedOut,
        WaitOutcome::Cancelled => WaitOutcome::Cancelled,
    }
}

struct Waiting {
    token: i64,
    pane: i64,
    id: WaitId,
    listed: ListPane,
    answered: Answered,
}

fn start_wait(
    sc: &mut Scene,
    req: &ControlRequest,
    facts: &Terminals,
) -> Result<Waiting, ControlError> {
    let (at, token) = located(sc, req, facts)?;
    if req.args.url.is_none() {
        let parent = sc.page(at).terminals[&at.pane]
            .record
            .as_ref()
            .and_then(|record| record.parent);
        let caller = req.caller.as_ref().and_then(|caller| caller.pane);
        let parent_open =
            parent.is_some_and(|parent| sc.find_pane(&PaneAddress::Token(parent), facts).is_ok());
        if let Some(refusal) = page_message_wait_refusal(token, parent, caller, parent_open) {
            return Err(error(Code::Refused, refusal));
        }
    }
    let page = loaded(at, token, "wait on it")?;
    let listed = sc.list_pane(at, facts);
    let (id, answered) = match req.args.url.as_deref() {
        Some(text) => {
            let exact = req.args.exact_path == Some(true);
            let (id, visited) = page.bridge().visits.wait(text, exact);
            (id, Answered::Url(visited))
        }
        None => {
            let (id, sent) = page.bridge().messages.wait();
            (id, Answered::Message(sent))
        }
    };
    Ok(Waiting {
        token,
        pane: at.pane,
        id,
        listed,
        answered,
    })
}

// A wait that ends here leaves its page's waits, so a later message goes to the agent and not to a caller gone.
fn finish<S: Server, M: Main>(handler: &Handler<S, M>, waiting: &Waiting, cancelled: bool) {
    let (pane, id, url) = (
        waiting.pane,
        waiting.id,
        matches!(waiting.answered, Answered::Url(_)),
    );
    _ = handler.main.call(Box::new(move |_| {
        let Some(page) = pages::shown(pane) else {
            return;
        };
        let bridge = page.bridge();
        match (url, cancelled) {
            (true, true) => bridge.visits.finish(id, WaitOutcome::Cancelled),
            (true, false) => bridge.visits.finish(id, WaitOutcome::TimedOut),
            (false, true) => bridge.messages.finish(id, WaitOutcome::Cancelled),
            (false, false) => bridge.messages.finish(id, WaitOutcome::TimedOut),
        }
    }));
}

fn waited(pane: ListPane) -> WaitResult {
    WaitResult {
        reason: WaitReason::Timeout,
        exit_code: None,
        text: None,
        output_file: None,
        ended_by_user: None,
        pane: Some(pane),
        url: None,
        value: None,
        from: None,
        from_name: None,
        children: None,
        timeout_capped: None,
    }
}
