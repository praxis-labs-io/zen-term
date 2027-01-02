// Shows what a pane asks or finished: a card for its tab in the window, and the desktop when the core says so.

use super::attention::{AgentState, AttentionTracker, Signal};
use crate::chrome::{
    notices::{ASK_ICON, NoticeButton, NoticeCard, icon},
    notify,
    state::{Shell, Slot},
    window::Window,
};
use crate::features::{
    palette::palette::{agents, next_waiting},
    tabs::names::Names,
};
use std::{collections::HashMap, rc::Rc};
use zenterm_core::{
    config::ToastDismissal,
    keymap::{KeyAction as Action, KeyChord},
    notices::{
        Notice, NoticeCardCause, NoticeCardPlace, NoticeVariant, notice_card_dismissal,
        notice_card_tail, notice_card_title, notice_nothing_waiting, notice_reaches_desktop,
    },
};

/// The last pane each tab had news of, by tab, and the card that shows it.
#[derive(Default)]
pub struct AttentionCards(HashMap<i64, TabCard>);

struct TabCard {
    pane: i64,
    notice: Option<i64>,
}

fn asks(attention: &AttentionTracker, pane: i64) -> bool {
    matches!(
        attention.shown(pane),
        AgentState::Blocked | AgentState::Error
    )
}

fn title(shell: &Shell, names: &Names, pane: i64) -> Option<String> {
    let (space, tab) = shell.place_of(pane)?;
    let space = &shell.spaces[space];
    let count = shell.spaces.len() as u64;
    let tab = names.tab(&space.pages[&tab]);
    Some(notice_card_title(tab, names.workspace(space), count))
}

fn tail(shell: &Shell, pane: i64) -> Option<String> {
    let (space, tab) = shell.place_of(pane)?;
    notice_card_tail(match shell.spaces[space].pages[&tab].slot(pane) {
        None => NoticeCardPlace::Pane,
        Some(Slot::Bottom) => NoticeCardPlace::BottomDrawer,
        Some(Slot::Right) => NoticeCardPlace::RightDrawer,
        Some(Slot::Scratch) => NoticeCardPlace::ToolFloat {
            title: "Scratch".into(),
        },
    })
}

// What opens the place `pane` is in: its drawer or Scratch, else its tab, else its workspace when that shows the tab.
fn shortcut(shell: &Shell, pane: i64) -> Option<KeyChord> {
    let (index, tab) = shell.place_of(pane)?;
    let space = &shell.spaces[index];
    let nth = |at: Option<usize>| at.map(|at| at as u8 + 1).filter(|&n| n <= 9);
    let action = match space.pages[&tab].slot(pane) {
        Some(slot) => slot.toggle_action(),
        None if index == shell.selected => {
            let tabs = space.tabs.order();
            Action::SelectTab(nth(tabs.iter().position(|&id| id == tab))?)
        }
        None if space.active() == tab => {
            let listed = shell.visible();
            Action::SelectWorkspace(nth(listed.iter().position(|&at| at == index))?)
        }
        None => return None,
    };
    shell.keymap.chords(&action).first().map(|&c| c.clone())
}

impl Window {
    // A pane a person can see in a window they are not in has not been seen.
    fn in_view(&self, shell: &Shell, pane: i64) -> bool {
        let page = shell.page();
        self.is_active() && page.terminals.contains_key(&pane) && page.visible(pane)
    }

    /// Shows `signal`: an ask goes to the desktop and to its tab's card, and any other news to the card alone.
    pub(crate) fn signal(self: &Rc<Self>, signal: Option<Signal>) {
        match signal {
            Some(Signal::Card {
                pane,
                cause,
                variant,
                message,
            }) => {
                if cause == NoticeCardCause::Ask {
                    self.tell_desktop(pane, &message)
                }
                self.raise_card(pane, cause, variant, message)
            }
            Some(Signal::Words { pane, message }) => self.tell_desktop(pane, &message),
            Some(Signal::Close(pane)) => {
                self.notifier.close(pane);
                self.take_down_card(pane)
            }
            None => (),
        }
    }

    fn tell_desktop(&self, pane: i64, message: &str) {
        let shell = self.shell.borrow();
        if !notice_reaches_desktop(self.is_active(), shell.config.agent_notifications) {
            return;
        }
        if let Some(title) = self.named(|names| title(&shell, names, pane)) {
            self.notifier.notify(&notify::Notice {
                pane,
                summary: title + &tail(&shell, pane).unwrap_or_default(),
                body: message.into(),
            })
        }
    }

    fn raise_card(
        self: &Rc<Self>,
        pane: i64,
        cause: NoticeCardCause,
        variant: NoticeVariant,
        message: String,
    ) {
        let shell = self.shell.borrow();
        let Some((space, tab)) = shell.place_of(pane).filter(|_| !self.in_view(&shell, pane))
        else {
            return;
        };
        let attention = self.attention.borrow();
        let mut panes = shell.spaces[space].pages[&tab].terminals.keys();
        let completed = cause == NoticeCardCause::Completed;
        if completed && panes.any(|&pane| attention.unread(pane)) {
            return;
        }
        let mut cards = self.cards.borrow_mut();
        let last = cards.0.get(&tab);
        let asking = last.is_some_and(|last| asks(&attention, last.pane));
        let up = last.and_then(|last| last.notice);
        let up = up.filter(|&id| self.notices.holds(id));
        let config = &shell.config;
        let (attention_toast, completion_toast) = (config.attention_toast, config.completion_toast);
        let Some(leaves) = notice_card_dismissal(
            cause,
            attention_toast,
            completion_toast,
            asking,
            up.is_some(),
        ) else {
            return;
        };
        if leaves == ToastDismissal::Off {
            cards.0.insert(tab, TabCard { pane, notice: up });
            return;
        }
        if let Some(up) = up {
            self.notices.dismiss(up)
        }
        let on_card = |run: fn(&Rc<Window>, i64, i64)| -> Rc<dyn Fn()> {
            let ui = Rc::downgrade(self);
            Rc::new(move || {
                if let Some(ui) = ui.upgrade() {
                    run(&ui, tab, pane)
                }
            })
        };
        let dismiss = on_card(|ui, tab, pane| ui.answer_card(tab, pane));
        let switch = on_card(|ui, tab, pane| {
            ui.keep_cards(|of, _| of != tab);
            ui.reveal(pane)
        });
        let title = self.named(|names| title(&shell, names, pane));
        let notice = self.notices.show(NoticeCard {
            notice: Notice {
                variant,
                title: title.unwrap_or_default(),
                message,
            },
            tail: tail(&shell, pane),
            icon: if completed { icon(variant) } else { ASK_ICON },
            shortcut: shortcut(&shell, pane),
            buttons: vec![
                NoticeButton {
                    title: "Dismiss",
                    run: dismiss.clone(),
                },
                NoticeButton {
                    title: "Switch",
                    run: switch,
                },
            ],
            counts_down: leaves == ToastDismissal::Auto,
            dismiss: Some(dismiss),
        });
        let notice = Some(notice);
        cards.0.insert(tab, TabCard { pane, notice });
    }

    // Dismiss reads every pane of the tab, as the Mac's does, since a later pane's news may stand behind this card.
    fn answer_card(self: &Rc<Self>, tab: i64, pane: i64) {
        let shell = self.shell.borrow();
        let page = shell.spaces.iter().find_map(|space| space.pages.get(&tab));
        let mut panes: Vec<i64> =
            page.map_or_else(Vec::new, |p| p.terminals.keys().copied().collect());
        drop(shell);
        panes.push(pane);
        for pane in panes {
            let change = self.attention.borrow_mut().see(pane);
            self.signal(change.signal)
        }
        self.keep_cards(|of, _| of != tab);
        self.marks()
    }

    fn take_down_card(&self, pane: i64) {
        self.keep_cards(|_, card| card != pane)
    }

    fn keep_cards(&self, keep: impl Fn(i64, i64) -> bool) {
        self.cards.borrow_mut().0.retain(|&tab, card| {
            let kept = keep(tab, card.pane);
            if let Some(notice) = card.notice.filter(|_| !kept) {
                self.notices.dismiss(notice)
            }
            kept
        })
    }

    /// Takes down the card of each pane that is in view or gone.
    pub(crate) fn settle_cards(&self) {
        let shell = self.shell.borrow();
        self.keep_cards(|_, pane| shell.holds(pane) && !self.in_view(&shell, pane))
    }

    /// Shows the waiting agent after the focused pane, blocked before done, or says that no agent waits.
    pub(crate) fn jump_to_waiting(self: &Rc<Self>) {
        let shell = self.shell.borrow();
        let agents =
            self.named(|names| agents(&shell, names, |pane, app| self.brand_of(pane, Some(app))));
        let next = next_waiting(&agents, shell.page().focus);
        drop(shell);
        match next {
            Some(pane) => self.reveal(pane),
            None => self.notices.refuse(notice_nothing_waiting(false, false)),
        }
    }

    /// Keeps each card's title the name its tab has now.
    pub(crate) fn name_cards(&self, shell: &Shell, names: &Names) {
        for card in self.cards.borrow().0.values() {
            if let (Some(notice), Some(title)) = (card.notice, title(shell, names, card.pane)) {
                self.notices.retitle(notice, &title)
            }
        }
    }
}
