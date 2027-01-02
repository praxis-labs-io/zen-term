// What typing, pointing and pressing beside the card do in an open palette.

use super::palette::{Category, Item, Kind, Target, close, point};
use crate::chrome::window::Window;
use crate::features::pages::{page_surface::named_page, pages};
use gtk4::{gio, glib, prelude::*};
use std::rc::Rc;
use zenterm_core::commands::CommandId as C;

// The Mac's `PagePlacement`: where each row opens its page, in the order the palette lists them.
const PLACEMENTS: [(C, &str); 5] = [
    (C::NewPageTab, "New Tab"),
    (C::NewPageLeft, "New Pane Left"),
    (C::NewPageRight, "New Pane Right"),
    (C::NewPageUp, "New Pane Up"),
    (C::NewPageDown, "New Pane Down"),
];

/// Wires the card's search field and backdrop to `ui`.
pub fn connect(ui: &Rc<Window>) {
    let weak = Rc::downgrade(ui);
    ui.palette.entry().connect_changed(move |entry| {
        let Some(ui) = weak.upgrade() else { return };
        let query = entry.text();
        let filtered = ui
            .palette
            .session
            .borrow_mut()
            .as_mut()
            .map(|s| s.filter(&query));
        if filtered.is_some() {
            ui.palette.rest_pointer();
            ui.palette.render(&ui);
            find_page(&ui, query.into())
        }
    });
    let click = gtk4::GestureClick::new();
    let weak = Rc::downgrade(ui);
    click.connect_pressed(move |_, _, _, _| {
        if let Some(ui) = weak.upgrade() {
            close(&ui)
        }
    });
    ui.palette.layer.add_controller(click);
    let motion = gtk4::EventControllerMotion::new();
    let weak = Rc::downgrade(ui);
    motion.connect_motion(move |_, x, y| {
        if let Some(ui) = weak.upgrade() {
            point(&ui, x, y)
        }
    });
    ui.palette.card.add_controller(motion);
}

// Another thread looks for the page, since a path may name a file on a disk that is slow to answer.
fn find_page(ui: &Rc<Window>, query: String) {
    let typed = query.trim().to_string();
    if typed.is_empty() || ui.palette.kind() != Some(Kind::Commands) {
        return;
    }
    let Some(folder) = pages::typing_folder(&ui.shell.borrow()) else {
        return;
    };
    let weak = Rc::downgrade(ui);
    glib::spawn_future_local(async move {
        let (look, start) = (typed.clone(), folder.clone());
        let found = gio::spawn_blocking(move || named_page(&look, Some(&start))).await;
        let (Ok(Some(address)), Some(ui)) = (found, weak.upgrade()) else {
            return;
        };
        if pages::typing_folder(&ui.shell.borrow()) != Some(folder) {
            return;
        }
        let leads = ui
            .palette
            .session
            .borrow_mut()
            .as_mut()
            .is_some_and(|session| session.lead_with(&query, page_rows(&typed, &address)));
        if leads {
            ui.palette.render(&ui)
        }
    });
}

/// A row for each place the page at `address` can open, named by what was `typed`.
pub(super) fn page_rows(typed: &str, address: &str) -> Vec<Item> {
    let row = |(placement, place)| {
        let address = address.to_string();
        let target = Target::Page { address, placement };
        let mut item = Item::new(format!("Open {typed} in {place}"), target);
        item.icon = Some(Category::Pages.icon());
        item.section = Category::Pages.title().into();
        item
    };
    PLACEMENTS.into_iter().map(row).collect()
}

#[cfg(test)]
mod tests {
    use super::{super::palette::Session, *};

    #[test]
    fn a_query_that_names_a_page_leads_with_a_row_for_each_place_until_the_next_query() {
        let command = Item::new("About linear.app", Target::PaneHeaders);
        let mut session = Session::new(Kind::Commands, vec![command]);
        let rows = || page_rows("linear.app", "https://linear.app");
        let listed = |session: &mut Session| {
            let titles = (0..7).map(|_| {
                let title = session.chosen().unwrap().title.clone();
                session.step(1);
                title
            });
            let mut titles: Vec<String> = titles.collect();
            titles.dedup();
            titles
        };
        let led = [
            "Open linear.app in New Tab",
            "Open linear.app in New Pane Left",
            "Open linear.app in New Pane Right",
            "Open linear.app in New Pane Up",
            "Open linear.app in New Pane Down",
            "About linear.app",
        ];
        session.filter("linear.app");
        assert!(session.lead_with("linear.app", rows()));
        assert_eq!(listed(&mut session), led);
        assert!(!session.lead_with("linear.app", rows()), "a second answer");
        session.filter("linear.app");
        assert_eq!(listed(&mut session), ["About linear.app"]);
        session.filter("linear.ap");
        assert!(!session.lead_with("linear.app", rows()), "a late answer");
        assert_eq!(listed(&mut session), ["About linear.app"]);
    }

    #[test]
    fn page_rows_that_arrive_late_keep_the_row_the_person_moved_to() {
        let commands = ["About linear.app", "Hide linear.app"];
        let items = commands.map(|title| Item::new(title, Target::PaneHeaders));
        let mut session = Session::new(Kind::Commands, items.into());
        session.filter("linear.app");
        session.step(1);
        let moved_to = session.chosen().unwrap().title.clone();
        assert!(session.lead_with("linear.app", page_rows("linear.app", "https://linear.app")));
        assert_eq!(session.chosen().unwrap().title, moved_to);
    }
}
