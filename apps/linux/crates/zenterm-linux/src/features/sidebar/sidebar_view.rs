// Draws the sidebar: the machine tiles, the workspace rows and the Agents list.

use super::{
    sidebar::{self, AgentRow, MachineFilter},
    workspace_order::Section,
};
use crate::chrome::spinner::spinner;
use crate::chrome::{
    brand, chip,
    css::IconButtonSize,
    state::{Effect, Shell},
    window::{Scope, Window, button, clear, dot, icon_button, scroll},
};
use crate::features::agents::state_mark;
use crate::sync::Reach;
use gtk4::{
    Orientation::{Horizontal, Vertical},
    prelude::*,
};
use std::rc::Rc;
use zenterm_core::{
    commands::CommandId as C,
    keymap::KeyAction as Action,
    tokens::{IconBadgeSize, Spacing},
};

// `ListRow.titleLineGap` on the Mac: a chip's gap to its title, and a nesting level's step past the chip.
const TITLE_LINE_GAP: i32 = Spacing::S6;
// The Mac's `SidebarView.trailingColumnInset` inside the rail's padding: a heading's control centers on the agent rows'
// state marks, which sit `CONTROL_INSET` in from a row's edge, so the right edge reads as one column.
const TRAILING_COLUMN: i32 = Spacing::CONTROL_INSET + state_mark::SLOT.0 / 2;
pub(crate) const NEST_STEP: i32 = IconBadgeSize::Small.side() + TITLE_LINE_GAP;
const CURSOR: &str = "cursor";
// `SidebarMachineViews.columnLimit` on the Mac: five tiles to a row, or three when each shows its title.
const COLUMNS: usize = 5;
const TITLED_COLUMNS: usize = 3;
// `IconButton` with a title on the Mac: the glyph's center sits this far above the tile's, the title's this far below.
const TITLED_GLYPH_RISE: i32 = Spacing::S8;
const TITLED_TITLE_DROP: i32 = Spacing::S10;

fn section(text: &str) -> gtk4::Label {
    let title = gtk4::Label::new(Some(text));
    title.add_css_class("section");
    title.set_ellipsize(gtk4::pango::EllipsizeMode::End);
    title.set_max_width_chars(1);
    title.set_hexpand(true);
    title.set_xalign(0.);
    title
}
fn caption(text: &str) -> gtk4::Label {
    let label = gtk4::Label::new(Some(text));
    label.set_ellipsize(gtk4::pango::EllipsizeMode::End);
    label.set_hexpand(true);
    label.set_xalign(0.);
    label
}

impl Window {
    pub(crate) fn rail(self: &Rc<Self>, s: &Shell, dots: &mut Vec<(Scope, gtk4::Box)>) {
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
                let badge = chip::new(IconBadgeSize::Small);
                chip::show(&badge, IconBadgeSize::Small, brand::WORKSPACE);
                content.append(&badge);
                let label = caption(&name);
                content.append(&label);
                row_names.push((i, row.clone(), label));
                let (slot, dot) = state_mark::state_mark(self.spin.clone());
                content.append(&slot);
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
        self.draw_agents(agents, s.sidebar_cursor, rows.len(), s.page().focus);
    }

    /// Redraws the Agents list when a report changed what it shows.
    pub(crate) fn list_agents(self: &Rc<Self>) {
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
        let shown = shell.page().focus;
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
        self.draw_agents(agents, cursor, above, shown);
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
        crate::chrome::window::shortcut_tooltip(self, &button, move |_| sidebar::tile_shortcut(n));
        let mark: gtk4::Widget = if tile.reach == Reach::Connecting {
            button.set_sensitive(false);
            spinner(self.spin.clone()).upcast()
        } else {
            gtk4::Image::from_icon_name(&tile.icon).upcast()
        };
        mark.set_halign(gtk4::Align::Center);
        mark.set_valign(gtk4::Align::Center);
        let face = gtk4::Overlay::new();
        face.set_child(Some(&mark));
        if titled {
            mark.set_margin_bottom(2 * TITLED_GLYPH_RISE);
            let title = gtk4::Label::new(Some(&tile.name));
            title.add_css_class("title");
            title.set_ellipsize(gtk4::pango::EllipsizeMode::End);
            title.set_valign(gtk4::Align::Center);
            title.set_margin_top(2 * TITLED_TITLE_DROP);
            title.set_margin_start(Spacing::S4);
            title.set_margin_end(Spacing::S4);
            face.add_overlay(&title);
        }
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
            let add = self.add_button(listed);
            add.set_margin_end(TRAILING_COLUMN - IconButtonSize::Sm.side() / 2);
            return Some(add.upcast());
        }
        (listed.reach == Reach::Connecting).then(|| {
            let slot = gtk4::Box::new(Horizontal, 0);
            slot.set_size_request(state_mark::SLOT.0, state_mark::SLOT.1);
            slot.set_valign(gtk4::Align::Center);
            slot.set_margin_end(TRAILING_COLUMN - state_mark::SLOT.0 / 2);
            let spinning = spinner(self.spin.clone());
            spinning.set_halign(gtk4::Align::Center);
            slot.set_halign(gtk4::Align::End);
            slot.append(&spinning);
            slot.upcast()
        })
    }

    fn add_button(self: &Rc<Self>, listed: &Section) -> gtk4::Button {
        let machine = listed.id().map(str::to_string);
        let shortcut = machine
            .is_none()
            .then_some(Action::Command(C::NewWorkspace));
        icon_button(
            self,
            IconButtonSize::Sm,
            "zen-plus-symbolic",
            &listed.add_label(),
            move |_| shortcut.clone(),
            move |ui| {
                let opened = ui.shell.borrow_mut().open_workspace(machine.as_deref());
                ui.apply(opened.map_or_else(Effect::Refused, |()| Effect::Render))
            },
        )
    }

    fn draw_agents(
        self: &Rc<Self>,
        agents: Vec<AgentRow>,
        cursor: Option<usize>,
        above: usize,
        shown: i64,
    ) {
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
                (self.brand_of(pane, Some(&agent.app)), None)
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
            if agent.pane == shown {
                row.add_css_class("shown")
            }
            let mark = chip::new(IconBadgeSize::Small);
            chip::show(&mark, IconBadgeSize::Small, brand);
            let line = gtk4::Box::new(Horizontal, TITLE_LINE_GAP);
            line.append(&mark);
            line.append(&caption(name));
            let (slot, dot) = state_mark::state_mark(self.spin.clone());
            line.append(&slot);
            state_mark::show_agent(&dot, agent.state);
            let content = gtk4::Box::new(Vertical, Spacing::S2);
            content.set_valign(gtk4::Align::Center);
            content.set_margin_start(NEST_STEP * agent.level.min(sidebar::MAX_INDENT_LEVEL) as i32);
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
