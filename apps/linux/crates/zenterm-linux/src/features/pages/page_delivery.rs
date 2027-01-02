// Where a page's message goes when no `zen page wait` takes it: to the agent in the pane that opened the page, through
// zen-server. The Mac's is `PageMessageDelivery`.

use super::page_folders::{PageServer, off_main};
use crate::chrome::window::Window;
use crate::features::agents::attention::AgentState;
use std::rc::Rc;
use zenterm_core::{
    control::{PaneSendRules, ZenEnvelope},
    layout::Terminal,
    pages::{PageDeliveryFacts, PageDeliveryRefusal, page_delivery_refusal},
};
use zenterm_server_client::ServerError;

struct Sender {
    token: i64,
    name: Option<String>,
}

struct Opener {
    address: Option<String>,
    agent: Option<String>,
    pid: Option<i64>,
}

/// Sends `json`, which page pane `page` posted, to the agent in the pane that opened the page, and hands `done` why
/// it did not arrive, or none once the agent's terminal took it.
pub fn deliver(
    ui: &Rc<Window>,
    page: i64,
    json: String,
    done: impl FnOnce(Option<String>) + 'static,
) {
    let refused = |refusal: PageDeliveryRefusal| Some(refusal.message().to_string());
    let (facts, sender, opener) = read(ui, page);
    if let Some(refusal) = page_delivery_refusal(facts) {
        return done(refused(refusal));
    }
    let (Some(sender), Some(opener)) = (sender, opener) else {
        return done(refused(PageDeliveryRefusal::ParentClosed));
    };
    let server = ui.host.page_folders().map(|folders| folders.server());
    let (Some(address), Some(server)) = (opener.address, server) else {
        return done(refused(PageDeliveryRefusal::NoServerTerminal));
    };
    let envelope = ZenEnvelope::wrap(&json, sender.token, sender.name.as_deref(), false);
    let set_aside = PaneSendRules::set_aside_key(&envelope, true, opener.agent.as_deref());
    off_main(
        move || send(&*server, &address, &envelope, set_aside, opener.pid),
        move |sent| done(sent.err()),
    )
}

/// Types `envelope` into the terminal at `address` while a program other than its shell is in front of it, and while
/// that program is still `expected_pid`, the one the app last saw there, as the Mac's `sendMessage(expectedPID:)`.
pub fn send(
    server: &dyn PageServer,
    address: &str,
    envelope: &str,
    set_aside: Option<&str>,
    expected_pid: Option<i64>,
) -> Result<(), String> {
    let refused = |refusal: PageDeliveryRefusal| refusal.message().to_string();
    let live = server.terminal(address).map_err(|e| e.to_string())?;
    let front = live.foreground.as_ref().map(|front| front.pid);
    if !live.is_busy() || expected_pid.is_some_and(|pid| front != Some(pid)) {
        return Err(refused(PageDeliveryRefusal::AtShell));
    }
    match server.send_message(address, envelope, set_aside) {
        Ok(()) => Ok(()),
        Err(ServerError::Refused { kind, .. }) if kind == "blocked" => {
            Err(refused(PageDeliveryRefusal::Blocked))
        }
        Err(e) => Err(e.to_string()),
    }
}

// An agent counts only once it reported from the pane, so a message never goes to a program that is not one.
fn read(ui: &Window, page: i64) -> (PageDeliveryFacts, Option<Sender>, Option<Opener>) {
    let shell = ui.shell.borrow();
    let terminals = || {
        let pages = shell.spaces.iter().flat_map(|space| space.pages.values());
        pages.flat_map(|page| page.terminals.iter())
    };
    let token = |terminal: &Terminal| {
        let label = || ui.label(terminal.terminal.as_deref()?);
        terminal.pane.or_else(label)
    };
    let shown = terminals()
        .find(|(id, _)| **id == page)
        .map(|(_, held)| held);
    let parent = shown.and_then(|held| held.record.as_ref()?.parent);
    let opener =
        parent.and_then(|parent| terminals().find(|(_, held)| token(held) == Some(parent)));
    let reports = ui.terminals.borrow();
    let attention = ui.attention.borrow();
    let front =
        opener.and_then(|(_, held)| reports.get(held.terminal.as_deref()?)?.foreground.clone());
    let status = opener.and_then(|(_, held)| reports.status(held.terminal.as_deref()?).cloned());
    let report = opener.and_then(|(id, _)| attention.report(*id).cloned());
    let facts = PageDeliveryFacts {
        page_shown: shown.is_some(),
        parent,
        parent_open: opener.is_some(),
        runs_agent: opener.is_some_and(|(id, _)| ui.live_agents.borrow().runs(*id)),
        at_shell: front.as_ref().is_some_and(|front| front.shell),
        blocked: status
            .as_ref()
            .or(report.as_ref())
            .is_some_and(|report| report.state == AgentState::Blocked),
    };
    let sender = shown.and_then(|held| {
        Some(Sender {
            token: token(held)?,
            name: held.record.as_ref().and_then(|record| record.name.clone()),
        })
    });
    let agent = report
        .map(|report| report.app)
        .filter(|app| !app.is_empty());
    let opener = opener.map(|(_, held)| Opener {
        address: held.terminal.clone(),
        pid: front.as_ref().map(|front| front.pid),
        agent: agent.or_else(|| front.map(|front| front.name)),
    });
    (facts, sender, opener)
}
