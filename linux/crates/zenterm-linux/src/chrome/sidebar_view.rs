// Draws the sidebar: the machine tiles, the workspace rows and the Agents list.

use super::{
    brand, chip,
    css::IconButtonSize,
    sidebar::{self, AgentRow, MachineFilter},
    state::{Effect, Shell},
    window::{Scope, Window, button, clear, dot, icon_button, paint, scroll},
    workspace_order::Section,
};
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

// The width one level of helper sits in from the agent that started it.
const HELPER_INDENT: i32 = Spacing::S20;
const CURSOR: &str = "cursor";

fn section(text: &str) -> gtk4::Label {
    let title = gtk4::Label::new(Some(text));
    title.add_css_class("section");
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
    pub(super) fn rail(self: &Rc<Self>, s: &Shell, dots: &mut Vec<(Scope, gtk4::Box)>) {
        clear(&self.rail);
        let tiles = s.tiles();
        let mut buttons = self.tiles.borrow_mut();
        buttons.clear();
        if tiles.len() > 2 {
            let row = gtk4::Box::new(Horizontal, Spacing::S4);
            row.add_css_class("tiles");
            for (n, tile) in tiles.iter().enumerate() {
                let pick = Action::SelectMachine(n as u8);
                let pill = button(self, "", &tile.name, move |ui| ui.run(pick.clone()));
                pill.add_css_class("tile");
                let content = gtk4::Box::new(Horizontal, Spacing::S6);
                content.append(&gtk4::Label::new(Some(&tile.name)));
                if tile.filter != MachineFilter::All {
                    let dot = dot();
                    content.append(&dot);
                    dots.push((Scope::Machine(tile.filter.clone()), dot));
                }
                pill.set_child(Some(&content));
                if tile.filter == s.filter {
                    pill.add_css_class("current")
                }
                let filter = tile.filter.clone();
                self.on_right_click(&pill, move |ui, pill| {
                    ui.machine_menu(pill, &filter);
                });
                row.append(&pill);
                buttons.push(pill);
            }
            let strip = scroll(&row, true);
            strip.set_hscrollbar_policy(gtk4::PolicyType::External);
            self.rail.append(&strip);
        }
        let mut sections = s.sections();
        sections.retain(|listed| s.filter.includes(listed.id()));
        let grouped = sections.len() > 1;
        let header = gtk4::Box::new(Horizontal, 0);
        header.append(&section("Workspaces"));
        if let [only] = sections.as_slice()
            && only.opens
        {
            header.append(&self.add_button(only));
        }
        self.rail.append(&header);
        let list = gtk4::Box::new(Vertical, Spacing::S2);
        self.rail.append(&scroll(&list, false));
        let mut rows = self.rows.borrow_mut();
        rows.clear();
        let mut row_names = self.row_names.borrow_mut();
        row_names.clear();
        let mut at = 0;
        for listed in &sections {
            if grouped {
                let heading = gtk4::Box::new(Horizontal, 0);
                heading.add_css_class("machine");
                heading.append(&section(listed.name()));
                if listed.opens {
                    heading.append(&self.add_button(listed));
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
                let content = gtk4::Box::new(Horizontal, Spacing::S8);
                let badge = chip::new(IconBadgeSize::Small);
                chip::show(&badge, IconBadgeSize::Small, brand::WORKSPACE);
                content.append(&badge);
                let label = caption(&name);
                content.append(&label);
                row_names.push((i, row.clone(), label));
                let dot = dot();
                content.append(&dot);
                let count = gtk4::Label::new(Some(&space.tabs.order().len().to_string()));
                count.add_css_class("count");
                content.append(&count);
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

    fn draw_agents(self: &Rc<Self>, agents: Vec<AgentRow>, cursor: Option<usize>, above: usize) {
        clear(&self.agent_list);
        self.agent_list.set_visible(!agents.is_empty());
        let title = section("Agents");
        title.add_css_class("machine");
        self.agent_list.append(&title);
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
            let content = gtk4::Box::new(Horizontal, Spacing::S8);
            content.set_margin_start(HELPER_INDENT * agent.level as i32);
            let mark = chip::new(IconBadgeSize::Small);
            chip::show(&mark, IconBadgeSize::Small, brand);
            mark.set_valign(gtk4::Align::Start);
            content.append(&mark);
            let text = gtk4::Box::new(Vertical, 0);
            text.set_valign(gtk4::Align::Center);
            text.append(&caption(name));
            if agent.level == 0 {
                let place = caption(&agent.place);
                place.add_css_class("place");
                text.append(&place);
            }
            content.append(&text);
            let dot = dot();
            paint(&dot, agent.state);
            content.append(&dot);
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
