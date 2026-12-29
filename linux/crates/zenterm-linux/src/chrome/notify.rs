// Desktop notifications over org.freedesktop.Notifications, and the ids that tie each one to its pane.

use gtk4::{gio, glib, prelude::*};
use std::{
    cell::RefCell,
    collections::{BTreeMap, HashMap},
    rc::Rc,
};

const SERVICE: &str = "org.freedesktop.Notifications";
const PATH: &str = "/org/freedesktop/Notifications";
const NORMAL_URGENCY: u8 = 1;
const SERVER_DEFAULT_EXPIRY: i32 = -1;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Notice {
    /// The pane it opens when clicked. `None` tells something and opens nothing.
    pub pane: Option<i64>,
    pub summary: String,
    pub body: String,
}

pub trait NotificationSink {
    fn notify(&self, notice: &Notice);
    fn close(&self, pane: i64);
}

pub fn build_notify_params(replaces: u32, notice: &Notice, desktop_entry: &str) -> glib::Variant {
    let hints = BTreeMap::from([
        ("desktop-entry", desktop_entry.to_variant()),
        ("urgency", NORMAL_URGENCY.to_variant()),
    ]);
    (
        "ZenTerm",
        replaces,
        "utilities-terminal",
        notice.summary.as_str(),
        notice.body.as_str(),
        if notice.pane.is_some() {
            vec!["default", "Open"]
        } else {
            vec![]
        },
        hints,
        SERVER_DEFAULT_EXPIRY,
    )
        .to_variant()
}

#[derive(Default)]
pub struct Ledger {
    shown: HashMap<i64, u32>,
    sending: HashMap<i64, u64>,
    sends: u64,
}

impl Ledger {
    pub fn begin(&mut self, pane: i64) -> (u32, u64) {
        self.sends += 1;
        self.sending.insert(pane, self.sends);
        (self.shown.get(&pane).copied().unwrap_or(0), self.sends)
    }

    pub fn sent(&mut self, pane: i64, send: u64, id: u32) -> Option<u32> {
        if self.sending.get(&pane) == Some(&send) {
            self.sending.remove(&pane);
            self.shown.insert(pane, id);
            return None;
        }
        (self.shown.get(&pane) != Some(&id)).then_some(id)
    }

    pub fn failed(&mut self, pane: i64, send: u64) {
        if self.sending.get(&pane) == Some(&send) {
            self.sending.remove(&pane);
        }
    }

    pub fn close(&mut self, pane: i64) -> Option<u32> {
        self.sending.remove(&pane);
        self.shown.remove(&pane)
    }

    pub fn pane(&self, id: u32) -> Option<i64> {
        self.shown
            .iter()
            .find_map(|(&pane, &shown)| (shown == id).then_some(pane))
    }

    pub fn dismissed(&mut self, id: u32) -> Option<i64> {
        let pane = self.pane(id)?;
        self.shown.remove(&pane);
        Some(pane)
    }
}

struct Link {
    bus: gio::DBusConnection,
    desktop_entry: String,
    ledger: RefCell<Ledger>,
    signals: RefCell<Vec<gio::SignalSubscription>>,
}

impl Link {
    fn send(&self, params: glib::Variant, sent: impl FnOnce(Option<u32>) + 'static) {
        self.bus.call(
            Some(SERVICE),
            PATH,
            SERVICE,
            "Notify",
            Some(&params),
            Some(glib::VariantTy::new("(u)").unwrap()),
            gio::DBusCallFlags::NONE,
            -1,
            None::<&gio::Cancellable>,
            move |reply| {
                sent(match reply {
                    Ok(reply) => reply.child_value(0).get::<u32>(),
                    Err(error) => {
                        eprintln!("Notification not sent: {error}");
                        None
                    }
                })
            },
        );
    }
}

fn close_id(bus: &gio::DBusConnection, id: u32) {
    bus.call(
        Some(SERVICE),
        PATH,
        SERVICE,
        "CloseNotification",
        Some(&(id,).to_variant()),
        None,
        gio::DBusCallFlags::NONE,
        -1,
        None::<&gio::Cancellable>,
        |_| (),
    );
}

fn subscribe(
    link: &Rc<Link>,
    member: &str,
    handle: impl Fn(&Link, u32) + 'static,
) -> gio::SignalSubscription {
    let weak = Rc::downgrade(link);
    link.bus.subscribe_to_signal(
        Some(SERVICE),
        Some(SERVICE),
        Some(member),
        Some(PATH),
        None,
        gio::DBusSignalFlags::NONE,
        move |signal| {
            if let Some(link) = weak.upgrade()
                && let Some(id) = signal.parameters.child_value(0).get::<u32>()
            {
                handle(&link, id)
            }
        },
    )
}

pub struct DesktopNotifier(Option<Rc<Link>>);

impl DesktopNotifier {
    pub fn new(app: &gio::Application, open: impl Fn(i64) + 'static) -> Self {
        let Some(bus) = app.dbus_connection() else {
            return Self(None);
        };
        let link = Rc::new(Link {
            bus,
            desktop_entry: app.application_id().unwrap_or_default().into(),
            ledger: RefCell::default(),
            signals: RefCell::default(),
        });
        let invoked = subscribe(&link, "ActionInvoked", move |link, id| {
            let pane = link.ledger.borrow().pane(id);
            if let Some(pane) = pane {
                open(pane)
            }
        });
        let closed = subscribe(&link, "NotificationClosed", |link, id| {
            link.ledger.borrow_mut().dismissed(id);
        });
        link.signals.replace(vec![invoked, closed]);
        Self(Some(link))
    }
}

impl NotificationSink for DesktopNotifier {
    fn notify(&self, notice: &Notice) {
        let Some(link) = &self.0 else {
            return;
        };
        let Some(pane) = notice.pane else {
            return link.send(build_notify_params(0, notice, &link.desktop_entry), drop);
        };
        let (replaces, send) = link.ledger.borrow_mut().begin(pane);
        let weak = Rc::downgrade(link);
        let bus = link.bus.clone();
        link.send(
            build_notify_params(replaces, notice, &link.desktop_entry),
            move |id| {
                let stale = match (weak.upgrade(), id) {
                    (Some(link), Some(id)) => link.ledger.borrow_mut().sent(pane, send, id),
                    (Some(link), None) => {
                        link.ledger.borrow_mut().failed(pane, send);
                        None
                    }
                    (None, id) => id,
                };
                if let Some(id) = stale {
                    close_id(&bus, id)
                }
            },
        );
    }

    fn close(&self, pane: i64) {
        if let Some(link) = &self.0
            && let Some(id) = link.ledger.borrow_mut().close(pane)
        {
            close_id(&link.bus, id)
        }
    }
}

#[derive(Default)]
pub struct Recorder(pub RefCell<Vec<Sent>>);

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Sent {
    Notice(i64),
    /// A notice that names no pane, by its message.
    Told(String),
    Close(i64),
}

impl NotificationSink for Recorder {
    fn notify(&self, notice: &Notice) {
        let sent = match notice.pane {
            Some(pane) => Sent::Notice(pane),
            None => Sent::Told(notice.body.clone()),
        };
        self.0.borrow_mut().push(sent)
    }
    fn close(&self, pane: i64) {
        self.0.borrow_mut().push(Sent::Close(pane))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    impl Ledger {
        fn is_empty(&self) -> bool {
            self.shown.is_empty() && self.sending.is_empty()
        }
    }

    #[test]
    fn notify_parameters_match_the_desktop_specification() {
        let notice = Notice {
            pane: Some(4),
            summary: "claude: Waiting".into(),
            body: "Run the tests?".into(),
        };
        let params = build_notify_params(9, &notice, "dev.zenterm.Linux");
        assert_eq!(params.type_().as_str(), "(susssasa{sv}i)");
        type Fields = (
            String,
            u32,
            String,
            String,
            String,
            Vec<String>,
            HashMap<String, glib::Variant>,
            i32,
        );
        let (app, replaces, icon, summary, body, actions, hints, expiry) =
            params.get::<Fields>().unwrap();
        assert_eq!((app.as_str(), replaces, expiry), ("ZenTerm", 9, -1));
        assert_eq!(icon, "utilities-terminal");
        assert_eq!(
            (summary.as_str(), body.as_str()),
            ("claude: Waiting", "Run the tests?")
        );
        assert_eq!(actions, ["default", "Open"]);
        assert_eq!(hints.len(), 2);
        assert_eq!(hints["urgency"].get::<u8>(), Some(1));
        assert_eq!(
            hints["desktop-entry"].get::<String>().as_deref(),
            Some("dev.zenterm.Linux")
        );
    }

    #[test]
    fn ledger_replaces_closes_and_prunes_by_pane() {
        let mut ledger = Ledger::default();
        let (replaces, first) = ledger.begin(1);
        assert_eq!(replaces, 0);
        assert_eq!(ledger.sent(1, first, 40), None);
        assert_eq!(ledger.pane(40), Some(1));
        let (replaces, second) = ledger.begin(1);
        assert_eq!(replaces, 40);
        assert_eq!(ledger.sent(1, second, 40), None);
        assert_eq!(ledger.close(1), Some(40));
        assert_eq!(ledger.close(1), None);
        assert!(ledger.is_empty());
        let (_, third) = ledger.begin(2);
        ledger.sent(2, third, 41);
        assert_eq!(ledger.dismissed(41), Some(2));
        assert_eq!(ledger.dismissed(41), None);
        assert_eq!(ledger.pane(41), None);
        assert!(ledger.is_empty());
    }

    #[test]
    fn a_reply_that_lost_its_pane_is_closed() {
        let mut ledger = Ledger::default();
        let (_, closed) = ledger.begin(1);
        assert_eq!(ledger.close(1), None);
        assert_eq!(ledger.sent(1, closed, 50), Some(50));
        let (_, older) = ledger.begin(2);
        let (_, newer) = ledger.begin(2);
        assert_eq!(ledger.sent(2, older, 51), Some(51));
        assert_eq!(ledger.sent(2, newer, 52), None);
        assert_eq!(ledger.pane(52), Some(2));
        let (_, failed) = ledger.begin(3);
        ledger.failed(3, failed);
        ledger.close(2);
        assert!(ledger.is_empty());
    }

    #[test]
    fn recorder_keeps_the_order_sent() {
        let recorder = Recorder::default();
        recorder.notify(&Notice {
            pane: Some(3),
            summary: String::new(),
            body: String::new(),
        });
        recorder.close(3);
        assert_eq!(*recorder.0.borrow(), [Sent::Notice(3), Sent::Close(3)]);
    }
}
