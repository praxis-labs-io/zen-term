// What a page says to zen: `window.zen.send` and the console, and the waits `zen page wait` holds on them. The Mac's
// are `PageBridgeRelay` and `PageConsoleRelay`. WebKitGTK names no frame for a message, so a page's own world only
// raises an event, and a relay in a world of zen's own, in the main frame alone, posts it with the address it reads.

use super::page_waits::{PageMessages, PageVisits};
use gtk4::glib;
use serde::Deserialize;
use std::{
    cell::{Cell, RefCell},
    rc::Rc,
};
use webkit6::javascriptcore as jsc;
use zenterm_core::{
    control::{ControlWire, PageConsoleEntry, PageConsoleKind},
    pages::{
        BRIDGE_SCRIPT, CONSOLE_SCRIPT, PageConsoleLog, PageVisit, is_loopback_page,
        page_message_refusal,
    },
};

/// The content world the relay runs in, apart from the page's own scripts and the theme's world.
pub const BRIDGE_WORLD: &str = "zen-bridge";
const BRIDGE_HANDLER: &str = "zenBridge";
const CONSOLE_HANDLER: &str = "zenConsole";
/// What `window.zen.send` rejects with in a page that may not send.
pub const NOT_A_SENDER: &str = "Only a served or loopback main frame can send messages.";
// WebKit's patterns name no port, so each matches the host on any port.
const LOOPBACK: [&str; 10] = [
    "http://localhost/*",
    "https://localhost/*",
    "http://*.localhost/*",
    "https://*.localhost/*",
    "http://127.0.0.1/*",
    "https://127.0.0.1/*",
    "http://0.0.0.0/*",
    "https://0.0.0.0/*",
    "http://[::1]/*",
    "https://[::1]/*",
];

// Runs after `encodes` and `refused` are set. Each call carries its own id, and only strings cross between the worlds.
const SENDS: &str = r#"
    let calls = 0;
    window.zen = Object.freeze({
        async send(value) {
            const json = encodes(value);
            const id = `${Date.now()}.${++calls}.${Math.random()}`;
            return await new Promise((resolve, reject) => {
                const answered = (event) => {
                    let reply;
                    try { reply = JSON.parse(event.detail); } catch { return; }
                    if (!reply || reply.id !== id) return;
                    removeEventListener('zen-sent', answered);
                    if (typeof reply.error === 'string') reject(new Error(reply.error));
                    else resolve();
                };
                addEventListener('zen-sent', answered);
                const event = new CustomEvent('zen-send', { detail: JSON.stringify({ id, json }), cancelable: true });
                if (dispatchEvent(event)) {
                    removeEventListener('zen-sent', answered);
                    reject(new Error(refused));
                }
            });
        },
    });
"#;

const RELAYS_SENDS: &str = r#"(() => {
    const handler = window.webkit.messageHandlers.zenBridge;
    addEventListener('zen-send', (event) => {
        if (typeof event.detail !== 'string') return;
        let call;
        try { call = JSON.parse(event.detail); } catch { return; }
        if (!call || typeof call.id !== 'string' || typeof call.json !== 'string') return;
        event.preventDefault();
        const answer = (error) => dispatchEvent(
            new CustomEvent('zen-sent', { detail: JSON.stringify({ id: call.id, error }) }));
        const sent = JSON.stringify({ json: call.json, href: location.href, origin: self.origin });
        handler.postMessage(sent).then(
            () => answer(null),
            (error) => answer(String(error && error.message ? error.message : error)));
    });
})();"#;

const LOGS: &str = "(message) => dispatchEvent(new CustomEvent('zen-console', { detail: JSON.stringify(message) }))";

const RELAYS_LOGS: &str = r#"(() => {
    const handler = window.webkit.messageHandlers.zenConsole;
    addEventListener('zen-console', (event) => {
        if (typeof event.detail === 'string') handler.postMessage(event.detail);
    });
})();"#;

/// What the relay posts: the message's JSON, and the address and origin of the document that raised it.
#[derive(Debug, Deserialize)]
pub struct Posted {
    pub json: String,
    pub href: String,
    pub origin: String,
}

#[derive(Deserialize)]
struct Logged {
    kind: String,
    text: String,
    #[serde(default)]
    source: Option<String>,
}

/// Answers a page's `window.zen.send` with why the message did not arrive, or none once it did.
pub type Answer = Box<dyn FnOnce(Option<String>)>;
type Deliver = Rc<dyn Fn(String, Answer)>;

/// A page's messages, console and visits, and the scripts that carry them.
#[derive(Default)]
pub struct PageBridge {
    pub messages: PageMessages,
    pub visits: PageVisits,
    console: RefCell<PageConsoleLog>,
    deliver: RefCell<Option<Deliver>>,
    documents: Cell<u64>,
}

impl PageBridge {
    /// Adds the bridge's and the console's scripts to `scripts`, and their handlers in the relay's world.
    pub fn install(scripts: &webkit6::UserContentManager) {
        let limit = ControlWire::MAX_PAGE_MESSAGE_BYTES;
        let refused = serde_json::Value::from(NOT_A_SENDER);
        let sends = format!(
            "(() => {{\nconst encodes = ({BRIDGE_SCRIPT})({limit});\nconst refused = {refused};\n{SENDS}}})();"
        );
        let logs = format!("({CONSOLE_SCRIPT})({LOGS});");
        let top = webkit6::UserContentInjectedFrames::TopFrame;
        let start = webkit6::UserScriptInjectionTime::Start;
        let add = |source: &str, world: Option<&str>, allowed: &[&str]| {
            let script = match world {
                Some(world) => {
                    webkit6::UserScript::for_world(source, top, start, world, allowed, &[])
                }
                None => webkit6::UserScript::new(source, top, start, allowed, &[]),
            };
            scripts.add_script(&script)
        };
        add(&logs, None, &[]);
        add(RELAYS_LOGS, Some(BRIDGE_WORLD), &[]);
        add(&sends, None, &LOOPBACK);
        add(RELAYS_SENDS, Some(BRIDGE_WORLD), &LOOPBACK);
        scripts.register_script_message_handler_with_reply(BRIDGE_HANDLER, Some(BRIDGE_WORLD));
        scripts.register_script_message_handler(CONSOLE_HANDLER, Some(BRIDGE_WORLD));
    }

    /// Calls `sent` with each message the relay posts and its reply, and `logged` with each console entry.
    pub fn connect(
        scripts: &webkit6::UserContentManager,
        sent: impl Fn(String, Answer) + 'static,
        logged: impl Fn(String) + 'static,
    ) {
        scripts.connect_script_message_with_reply_received(
            Some(BRIDGE_HANDLER),
            move |_, body, reply| {
                let (reply, null) = (
                    reply.clone(),
                    body.context().map(|context| jsc::Value::new_null(&context)),
                );
                let answer = move |error: Option<String>| match error {
                    Some(error) => reply.return_error_message(&error),
                    None => reply.return_value(
                        &null.unwrap_or_else(|| jsc::Value::new_null(&jsc::Context::new())),
                    ),
                };
                sent(body.to_str().to_string(), Box::new(answer));
                true
            },
        );
        scripts.connect_script_message_received(Some(CONSOLE_HANDLER), move |_, body| {
            logged(body.to_str().to_string())
        });
    }

    /// Sends a message that no wait takes to `deliver`, which hands its callback why it did not arrive.
    pub fn on_message(&self, deliver: impl Fn(String, Answer) + 'static) {
        self.deliver.replace(Some(Rc::new(deliver)));
    }

    /// Answers a message the relay posted from the view showing `shown`, to a wait or the page's agent.
    pub fn received(
        &self,
        shown: Option<&str>,
        serves: &dyn Fn(&str) -> bool,
        body: &str,
        answer: Answer,
    ) {
        let Ok(posted) = serde_json::from_str::<Posted>(body) else {
            return answer(Some(NOT_A_SENDER.to_string()));
        };
        if !may_send(shown, &posted, serves) {
            return answer(Some(NOT_A_SENDER.to_string()));
        }
        if let Some(refusal) = page_message_refusal(&posted.json) {
            return answer(Some(refusal.message().to_string()));
        }
        let Ok(value) = serde_json::from_str(&posted.json) else {
            return answer(Some(NOT_A_SENDER.to_string()));
        };
        if self.messages.deliver(value) {
            return answer(None);
        }
        let deliver = self.deliver.borrow().clone();
        match deliver {
            Some(deliver) => deliver(posted.json, answer),
            None => answer(Some("This page has no parent pane.".to_string())),
        }
    }

    /// Keeps an entry the console script posted, dropping one of any other shape.
    pub fn logged(&self, body: &str) {
        let Ok(logged) = serde_json::from_str::<Logged>(body) else {
            return;
        };
        if let Some(kind) = PageConsoleKind::named(&logged.kind) {
            self.console
                .borrow_mut()
                .append(kind, &logged.text, logged.source.as_deref())
        }
    }

    /// The console entries past `seq`.
    pub fn console_after(&self, seq: i64) -> Vec<PageConsoleEntry> {
        self.console.borrow().after(seq)
    }

    /// Records the address the view went to.
    pub fn visited(&self, address: &str) {
        let Ok(uri) = glib::Uri::parse(address, glib::UriFlags::ENCODED) else {
            return;
        };
        self.visits.record(PageVisit {
            url: address.to_string(),
            path: uri.path().to_string(),
        })
    }

    /// Counts a document the view committed, so a script that outlives its document says so.
    pub fn committed(&self) {
        self.documents.set(self.documents.get() + 1)
    }

    /// The number of the document the view shows.
    pub fn document(&self) -> u64 {
        self.documents.get()
    }

    /// Answers every wait `Ended`, as a page that closed does.
    pub fn end(&self) {
        self.messages.end();
        self.visits.end();
    }
}

/// Whether a message may come from the view showing `shown`, raised in a document at `posted.href` of origin
/// `posted.origin`. Each must be under a served folder or on this machine's loopback, so a page that navigates away
/// while it sends, or a website the view's address does not show yet, is refused.
pub fn may_send(shown: Option<&str>, posted: &Posted, serves: &dyn Fn(&str) -> bool) -> bool {
    let allowed = |address: &str| serves(address) || on_loopback(address);
    shown.is_some_and(allowed) && allowed(&posted.href) && allowed(&posted.origin)
}

fn on_loopback(address: &str) -> bool {
    let Ok(uri) = glib::Uri::parse(address, glib::UriFlags::NONE) else {
        return false;
    };
    uri.host()
        .is_some_and(|host| is_loopback_page(uri.scheme().as_str(), host.as_str()))
}
