// Draws the sidebar: the machine tiles, the workspace rows and the Agents list.

use super::{attention::AgentState, spinner::spinner};
use super::{
    pane_view,
    sidebar::{self, AgentRow, MachineFilter},
    state::{Effect, Shell},
    window::{Scope, Window, button, clear, dot, icon_button, paint, scroll},
    workspace_order::Section,
};
use crate::sync::Reach;
use gtk4::{
    Orientation::{Horizontal, Vertical},
    prelude::*,
};
use std::rc::Rc;
use zenterm_core::{
    keymap::KeyAction as Action,
    tokens::{IconBadgeSize, Spacing},
};

// `ListRow.titleLineGap` on the Mac: a chip's gap to its title, and a nesting level's step past the chip.
const TITLE_LINE_GAP: i32 = Spacing::S6;
const NEST_STEP: i32 = IconBadgeSize::Small.side() + TITLE_LINE_GAP;
// `AgentStateGlyph.size` on the Mac, the slot a row's state mark centers in.
const STATE_SLOT: (i32, i32) = (14, 16);
const CURSOR: &str = "cursor";
// `SidebarMachineViews.columnLimit` on the Mac: five tiles to a row, or three when each shows its title.
const COLUMNS: usize = 5;
const TITLED_COLUMNS: usize = 3;

fn section(text: &str) -> gtk4::Label {
    let title = gtk4::Label::new(Some(text));
    title.add_css_class("section");
    title.set_ellipsize(gtk4::pango::EllipsizeMode::End);
    title.set_max_width_chars(1);
    title.set_hexpand(true);
    title.set_xalign(0.);
    title
}
fn state_slot(dot: &gtk4::Box, spinning: &gtk4::DrawingArea) -> gtk4::Box {
    let slot = gtk4::Box::new(Horizontal, 0);
    slot.set_size_request(STATE_SLOT.0, STATE_SLOT.1);
    slot.set_halign(gtk4::Align::End);
    for mark in [dot.upcast_ref::<gtk4::Widget>(), spinning.upcast_ref()] {
        mark.set_halign(gtk4::Align::Center);
        mark.set_hexpand(true);
        slot.append(mark);
    }
    spinning.add_css_class("working");
    spinning.set_visible(false);
    slot
}

/// Shows `state` in the state slot `dot` sits in: a spinner while working, else the dot.
pub(super) fn show_state(dot: &gtk4::Box, state: AgentState) {
    paint(dot, state);
    let working = state == AgentState::Working;
    if let Some(spinning) = dot.next_sibling() {
        spinning.set_visible(working);
        dot.set_visible(dot.is_visible() && !working)
    }
}
fn caption(text: &str) -> gtk4::Label {
    let label = gtk4::Label::new(Some(text));
    label.set_ellipsize(gtk4::pango::EllipsizeMode::End);
    label.set_hexpand(true);
    label.set_xalign(0.);
    label
}

impl Window {
    pub(super) fn rail(self: &Rc<Self>, s: &Shell, dots: &mut Vec<(Scope, gtk4::Box)>) {
        clear(&self.rail);
        let tiles = s.tiles();
        let mut buttons = self.tiles.borrow_mut();
        buttons.clear();
        if s.config.machine_tiles && tiles.len() > 2 {
            let titled = s.config.machine_tile_titles;
            let limit = if titled { TITLED_COLUMNS } else { COLUMNS };
            let grid = gtk4::Grid::new();
            grid.add_css_class("tiles");
            grid.set_column_homogeneous(true);
            grid.set_column_spacing(Spacing::S4 as u32);
            grid.set_row_spacing(Spacing::S4 as u32);
            for (n, tile) in tiles.iter().enumerate() {
                let cell = self.tile(tile, n, titled, tile.filter == s.filter, dots);
                grid.attach(&cell, (n % limit) as i32, (n / limit) as i32, 1, 1);
                buttons.push(cell);
            }
            self.rail.append(&grid);
        }
        let mut sections = s.sections();
        sections.retain(|listed| s.filter.includes(listed.id()));
        let grouped = sections.len() > 1;
        let heading = s.workspaces_heading(&sections);
        let header = gtk4::Box::new(Horizontal, 0);
        header.add_css_class("heading");
        header.append(&section(heading));
        if let [only] = sections.as_slice()
            && only.reach != Reach::Connected
            && only.id().is_some()
        {
            header.add_css_class("offline")
        }
        if let [only] = sections.as_slice()
            && let Some(trailing) = self.section_trailing(only)
        {
            header.append(&trailing);
        }
        self.rail.append(&header);
        let list = gtk4::Box::new(Vertical, 0);
        self.rail.append(&scroll(&list, false));
        let mut rows = self.rows.borrow_mut();
        rows.clear();
        let mut row_names = self.row_names.borrow_mut();
        row_names.clear();
        let mut at = 0;
        for (n, listed) in sections.iter().enumerate() {
            let offline = listed.id().is_some() && listed.reach != Reach::Connected;
            if grouped {
                let heading = gtk4::Box::new(Horizontal, 0);
                heading.add_css_class("heading");
                heading.add_css_class("machine");
                if n == 0 {
                    heading.add_css_class("first")
                }
                if offline {
                    heading.add_css_class("offline")
                }
                heading.append(&section(listed.name()));
                if let Some(trailing) = self.section_trailing(listed) {
                    heading.append(&trailing);
                }
                let filter = listed
                    .id()
                    .map_or(MachineFilter::Local, |id| MachineFilter::Peer(id.into()));
                self.on_right_click(&heading, move |ui, heading| {
                    ui.machine_menu(heading, &filter);
                });
                list.append(&heading);
            }
            for &i in &listed.rows {
                let space = &s.spaces[i];
                let name = self.named(|names| names.workspace(space));
                let row = button(self, "", &name, move |ui| {
                    let mut shell = ui.shell.borrow_mut();
                    shell.selected = i;
                    shell.sidebar_cursor = None;
                    drop(shell);
                    ui.refresh()
                });
                row.add_css_class("row");
                if offline {
                    row.add_css_class("offline")
                }
                let content = gtk4::Box::new(Horizontal, TITLE_LINE_GAP);
                content.append(&gtk4::Image::from_icon_name("zen-folder-symbolic"));
                let label = caption(&name);
                content.append(&label);
                row_names.push((i, row.clone(), label));
                let dot = dot();
                content.append(&state_slot(&dot, &spinner(self.dark.clone())));
                row.set_child(Some(&content));
                dots.push((Scope::Workspace(i), dot));
                if i == s.selected {
                    row.add_css_class("current")
                }
                if s.sidebar_cursor == Some(at) {
                    row.add_css_class(CURSOR)
                }
                self.on_right_click(&row, move |ui, row| {
                    if let Some(row) = row.downcast_ref::<gtk4::Button>() {
                        ui.workspace_menu(row, i);
                    }
                });
                rows.push(row.clone());
                list.append(&row);
                at += 1;
            }
        }
        if let Some(before) = self.agent_list.parent().and_downcast::<gtk4::Box>() {
            before.remove(&self.agent_list)
        }
        list.append(&self.agent_list);
        let agents = self.named(|names| sidebar::agents(s, names));
        self.draw_agents(agents, s.sidebar_cursor, rows.len());
    }

    /// Redraws the Agents list when a report changed what it shows.
    pub(super) fn list_agents(self: &Rc<Self>) {
        let Ok(shell) = self.shell.try_borrow() else {
            return;
        };
        let agents = self.named(|names| sidebar::agents(&shell, names));
        if *self.agents.borrow() == agents {
            return;
        }
        let before = sidebar::entries(&shell, &self.agents.borrow());
        let after = sidebar::entries(&shell, &agents);
        let cursor = shell.sidebar_cursor;
        let cursor = cursor.map(|cursor| sidebar::follow(cursor, &before, &after));
        drop(shell);
        if let Ok(mut shell) = self.shell.try_borrow_mut() {
            shell.sidebar_cursor = cursor
        }
        let focused = RootExt::focus(&self.window());
        let held = self.agent_rows.borrow().iter().any(|row| {
            let row = row.upcast_ref::<gtk4::Widget>();
            focused.as_ref() == Some(row)
        });
        let above = self.rows.borrow().len();
        self.draw_agents(agents, cursor, above);
        if held {
            self.grab()
        }
    }

    fn tile(
        self: &Rc<Self>,
        tile: &sidebar::Tile,
        n: usize,
        titled: bool,
        current: bool,
        dots: &mut Vec<(Scope, gtk4::Box)>,
    ) -> gtk4::Button {
        let pick = Action::SelectMachine(n as u8);
        let button = button(self, "", &tile.tip, move |ui| ui.run(pick.clone()));
        button.add_css_class("tile");
        button.set_hexpand(true);
        button.update_property(&[gtk4::accessible::Property::Label(&tile.tip)]);
        let content = gtk4::Box::new(Vertical, Spacing::S2);
        content.set_valign(gtk4::Align::Center);
        content.set_halign(gtk4::Align::Fill);
        if tile.reach == Reach::Connecting {
            content.append(&spinner(self.dark.clone()));
            button.set_sensitive(false);
        } else {
            let mark = gtk4::Image::from_icon_name(&tile.icon);
            mark.set_halign(gtk4::Align::Center);
            content.append(&mark);
        }
        if titled {
            let title = gtk4::Label::new(Some(&tile.name));
            title.add_css_class("title");
            title.set_ellipsize(gtk4::pango::EllipsizeMode::End);
            title.set_max_width_chars(1);
            title.set_hexpand(true);
            content.append(&title);
        }
        let face = gtk4::Overlay::new();
        face.set_child(Some(&content));
        if tile.filter != MachineFilter::All && tile.reach == Reach::Connected {
            let dot = dot();
            dot.add_css_class("corner");
            dot.set_halign(gtk4::Align::End);
            dot.set_valign(gtk4::Align::Start);
            face.add_overlay(&dot);
            dots.push((Scope::Machine(tile.filter.clone()), dot));
        }
        button.set_child(Some(&face));
        button.add_css_class(if titled { "titled" } else { "plain" });
        if tile.reach == Reach::Offline {
            button.add_css_class("offline")
        }
        if current {
            button.add_css_class("current")
        }
        let filter = tile.filter.clone();
        self.on_right_click(&button, move |ui, tile| {
            ui.machine_menu(tile, &filter);
        });
        button
    }

    fn section_trailing(self: &Rc<Self>, listed: &Section) -> Option<gtk4::Widget> {
        if listed.opens {
            return Some(self.add_button(listed).upcast());
        }
        (listed.reach == Reach::Connecting).then(|| {
            let slot = gtk4::Box::new(Horizontal, 0);
            slot.set_size_request(STATE_SLOT.0, STATE_SLOT.1);
            slot.set_valign(gtk4::Align::Center);
            slot.set_margin_end(Spacing::CONTROL_INSET);
            let spinning = spinner(self.dark.clone());
            spinning.set_halign(gtk4::Align::Center);
            slot.set_halign(gtk4::Align::End);
            slot.append(&spinning);
            slot.upcast()
        })
    }

    fn add_button(self: &Rc<Self>, listed: &Section) -> gtk4::Button {
        let machine = listed.id().map(str::to_string);
        icon_button(self, "zen-plus-symbolic", &listed.add_label(), move |ui| {
            let opened = ui.shell.borrow_mut().open_workspace(machine.as_deref());
            ui.apply(opened.map_or_else(Effect::Refused, |()| Effect::Render))
        })
    }

    fn draw_agents(self: &Rc<Self>, agents: Vec<AgentRow>, cursor: Option<usize>, above: usize) {
        clear(&self.agent_list);
        self.agent_list.set_visible(!agents.is_empty());
        let title = section("Agents");
        let heading = gtk4::Box::new(Horizontal, 0);
        heading.add_css_class("heading");
        heading.add_css_class("agents");
        heading.append(&title);
        self.agent_list.append(&heading);
        let mut rows = self.agent_rows.borrow_mut();
        rows.clear();
        let last = (above + agents.len()).saturating_sub(1);
        for (at, agent) in agents.iter().enumerate() {
            let pane = agent.pane;
            let (brand, titled) = if agent.float {
                self.float_row(pane)
            } else {
                (self.brand_of(pane, &agent.app), None)
            };
            let name = match &titled {
                Some(title) if agent.title.is_empty() => title.as_str(),
                _ if agent.title.is_empty() => brand.name,
                _ => agent.title.as_str(),
            };
            let row = button(self, "", &format!("{}: {name}", brand.name), move |ui| {
                ui.toggle_row(pane)
            });
            row.add_css_class("row");
            row.add_css_class("agent");
            let mark = pane_view::mark();
            pane_view::show_brand(&mark, brand);
            let line = gtk4::Box::new(Horizontal, TITLE_LINE_GAP);
            line.append(&mark);
            line.append(&caption(name));
            let dot = dot();
            line.append(&state_slot(&dot, &spinner(self.dark.clone())));
            show_state(&dot, agent.state);
            let content = gtk4::Box::new(Vertical, Spacing::S2);
            content.set_valign(gtk4::Align::Center);
            content.set_margin_start(NEST_STEP * agent.level as i32);
            content.append(&line);
            if agent.level == 0 {
                row.add_css_class("tall");
                let place = caption(&agent.place);
                place.add_css_class("place");
                place.set_margin_start(IconBadgeSize::Small.side() + TITLE_LINE_GAP);
                content.append(&place);
            }
            row.set_child(Some(&content));
            if cursor.map(|cursor| cursor.min(last)) == Some(above + at) {
                row.add_css_class(CURSOR)
            }
            self.agent_list.append(&row);
            rows.push(row);
        }
        drop(rows);
        self.agents.replace(agents);
    }
}
