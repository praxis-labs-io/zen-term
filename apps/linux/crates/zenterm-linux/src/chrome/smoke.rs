use super::{
    Window,
    brand::Brand,
    notify::{Recorder, Sent},
    state::{Machine, Shell, Slot},
    terminals::{Fact, Foreground},
};
use crate::features::{
    agents::attention::AgentState,
    agents::reports::Report,
    nav_drag::dnd::{BarDrop, Payload, Target},
    palette::palette::{self, Kind, Target as Run},
    panes::split_view,
    sidebar::sidebar::Key,
};
use gtk4::{gdk, glib, prelude::*};
use std::{
    cell::Cell,
    rc::Rc,
    time::{Duration, Instant},
};
use zenterm_core::{
    commands::CommandId as C,
    config::ToastDismissal,
    keymap::KeyAction,
    layout::Terminal,
    panes::{Direction, PaneFloor, PaneSlot},
    theme::{ZEN_INK_NAME, ZEN_PAPER_NAME},
};
use zenterm_ghostty::GhosttyWidget;

fn reported(state: &str, app: &str, message: &str, title: &str) -> Fact {
    Fact::Status(
        "smoke".into(),
        Report::server(state, "", app, message, title),
    )
}

fn active(ui: &Window) -> GhosttyWidget {
    let s = ui.shell.borrow();
    ui.views.borrow()[&s.space().active()].panes[&s.page().focus]
        .terminal()
        .expect("a terminal in focus")
        .clone()
}
// GTK holds no drawing of a window between a change and its next frame.
fn capture(window: &gtk4::ApplicationWindow, path: &str) -> Result<(), String> {
    let drawn = || {
        let snap = gtk4::Snapshot::new();
        gtk4::WidgetPaintable::new(Some(window)).snapshot(
            &snap,
            window.width().into(),
            window.height().into(),
        );
        snap.to_node()
    };
    let frame = |_| {
        glib::MainContext::default().iteration(true);
        drawn()
    };
    let node = drawn().or_else(|| (0..100).find_map(frame));
    let node = node.ok_or("empty window")?;
    window
        .renderer()
        .ok_or("no renderer")?
        .render_texture(&node, None)
        .save_to_png(path)
        .map_err(|e| e.to_string())
}
fn zoom_button(ui: &Window) -> (String, bool) {
    let s = ui.shell.borrow();
    let zoom = ui.views.borrow()[&s.space().active()].panes[&s.page().focus]
        .zoom
        .clone();
    let icon = zoom.icon_name().map(String::from).unwrap_or_default();
    (icon, zoom.has_css_class("current"))
}
fn role(dot: Option<gtk4::Box>) -> Option<&'static str> {
    let dot = dot.filter(|dot| dot.is_mapped())?;
    AgentState::ROLES
        .into_iter()
        .find(|role| dot.has_css_class(role))
}
fn pane_role(ui: &Window, pane: i64) -> Option<&'static str> {
    let tab = ui.shell.borrow().space().active();
    role(Some(ui.views.borrow()[&tab].panes[&pane].dot.clone()))
}
fn focused_in(window: &gtk4::ApplicationWindow, widget: &impl IsA<gtk4::Widget>) -> bool {
    let focus = gtk4::prelude::RootExt::focus(window);
    focus.is_some_and(|f| &f == widget.as_ref() || f.is_ancestor(widget))
}
fn display_name_field(ui: &Rc<Window>) -> Result<gtk4::Entry, String> {
    let tile = ui.tiles.borrow()[2].clone();
    let filter = ui.shell.borrow().tiles()[2].filter.clone();
    let menu = ui
        .machine_menu(tile.upcast_ref(), &filter)
        .ok_or("no machine menu")?;
    let items = menu.child().and_downcast::<gtk4::Box>().ok_or("no menu")?;
    let heading = items.first_child().and_downcast::<gtk4::Label>();
    let named = ui.shell.borrow().tiles()[2].name.clone();
    expect(
        "menu titled with the machine",
        heading.is_some_and(|h| h.text() == named),
    )?;
    let items: Vec<_> = std::iter::successors(items.first_child(), |w| w.next_sibling())
        .filter_map(|w| w.downcast::<gtk4::Button>().ok())
        .collect();
    let edit = items.last().ok_or("no menu items")?;
    expect(
        "machine menu",
        edit.label().as_deref() == Some("Edit Display Name"),
    )?;
    edit.emit_clicked();
    let entry = ui.renaming.borrow().clone().ok_or("no name field")?;
    let strip = tile.parent();
    let over = strip.is_some_and(|strip| entry.parent() == strip.parent() && !strip.is_visible());
    expect("field in place of the tiles", over)?;
    expect(
        "field placeholder",
        entry.placeholder_text().as_deref() == Some("peer"),
    )?;
    Ok(entry)
}
/// Whether a notice in the window says `words`.
fn says(widget: &impl IsA<gtk4::Widget>, words: &str) -> bool {
    let mut child = widget.as_ref().first_child();
    while let Some(widget) = child {
        let label = widget.downcast_ref::<gtk4::Label>();
        let here = widget.has_css_class("message") && label.is_some_and(|l| l.text() == words);
        if here || says(&widget, words) {
            return true;
        }
        child = widget.next_sibling()
    }
    false
}
fn expect(what: &str, holds: bool) -> Result<(), String> {
    if holds {
        Ok(())
    } else {
        Err(format!("{what} failed"))
    }
}
pub fn start(
    ui: Rc<Window>,
    window: gtk4::ApplicationWindow,
    path: String,
    recorder: Rc<Recorder>,
    success: Rc<Cell<bool>>,
) {
    let start = Instant::now();
    let first = active(&ui);
    let mut stage = 0;
    let mut frames = 0;
    let mut tiles = 0;
    let (mut left, mut right, mut home, mut away, mut remote) = (0, 0, 0, 0, 0);
    let mut jump = 0;
    let mut program = 0;
    let mut landing = None;
    let mut blocker = "";
    glib::timeout_add_local(Duration::from_millis(100), move || {
        let mut step = || -> Result<bool, String> {
            if start.elapsed() > Duration::from_secs(15) {
                return Err(format!("chrome smoke timed out at stage {stage}{blocker}"));
            }
            let widget = active(&ui);
            if !widget.is_mapped()
                || widget.total_frames() == 0
                || !widget
                    .read_screen_text()
                    .is_some_and(|s| s.contains("ZenTerm"))
            {
                return Ok(false);
            }
            let run = |cmd| ui.run(KeyAction::Command(cmd));
            match stage {
                0 => {
                    ui.shell.borrow_mut().config.attention_toast = ToastDismissal::Sticky;
                    run(C::SplitVertical)
                }
                1 => {
                    let leaves = ui.shell.borrow().page().tree.leaf_ids();
                    if widget == first || leaves.len() != 2 {
                        return Err("split missing".into());
                    }
                    (left, right) = (leaves[0], leaves[1]);
                    home = ui.shell.borrow().space().active();
                    frames = first.total_frames();
                    run(C::NewTab)
                }
                2 => {
                    if first.is_mapped() || !first.is_realized() || first.parent().is_none() {
                        return Err("stack lost terminal".into());
                    }
                    run(C::PrevTab);
                    first.feed_output(b"returned\r\n")
                }
                3 => {
                    if !first.is_mapped()
                        || first.total_frames() <= frames
                        || !first
                            .read_screen_text()
                            .is_some_and(|s| s.contains("returned"))
                    {
                        return Ok(false);
                    }
                    if !window.is_active() {
                        blocker =
                            ": the window is not active, so give the compositor's seat a keyboard";
                        return Ok(false);
                    }
                    first.feed_output(b"\x1b]7501;state=done:app=agent\x07");
                    widget.feed_output(b"\x1b]7501;state=working:app=agent\x07")
                }
                4 => {
                    let attention = ui.attention.borrow();
                    let shown = (attention.shown(left), attention.shown(right));
                    if shown != (AgentState::Done, AgentState::Working) {
                        return Ok(false);
                    }
                    drop(attention);
                    let quiet = || recorder.0.borrow().is_empty();
                    expect("no notice of a turn in view", quiet())?;
                    expect("done dot", pane_role(&ui, left) == Some("done"))?;
                    expect("working dot", pane_role(&ui, right) == Some("working"))?;
                    expect(
                        "tab done over working",
                        role(ui.dot_of(Some(home))) == Some("done"),
                    )?;
                    widget.feed_output(b"\x1b]7501;state=done:app=agent\x07");
                    first.feed_output(b"\x1b]7501;state=blocked:kind=permission:app=agent\x07")
                }
                5 => {
                    let attention = ui.attention.borrow();
                    let shown = (attention.shown(left), attention.shown(right));
                    if shown != (AgentState::Blocked, AgentState::Idle) {
                        return Ok(false);
                    }
                    drop(attention);
                    expect(
                        "no notice of an ask in view",
                        recorder.0.borrow().is_empty(),
                    )?;
                    expect("blocked dot", pane_role(&ui, left) == Some("blocked"))?;
                    expect("idle dot", pane_role(&ui, right).is_none())?;
                    expect(
                        "tab blocked",
                        role(ui.dot_of(Some(home))) == Some("blocked"),
                    )?;
                    ui.focus(left)
                }
                6 => {
                    expect(
                        "clear on focus",
                        recorder.0.borrow().last() == Some(&Sent::Close(left)),
                    )?;
                    expect("read", !ui.attention.borrow().unread(left))?;
                    let mut shell = ui.shell.borrow_mut();
                    let space = &mut shell.spaces[0];
                    away = *space.tabs.order().last().unwrap();
                    let page = space.pages.get_mut(&away).unwrap();
                    remote = page.focus;
                    page.terminals.get_mut(&remote).unwrap().terminal = Some("smoke".into());
                    drop(shell);
                    ui.server_facts(vec![reported("blocked", "agent", "Approve?", "")]);
                    expect("background tab card", says(&window, "Approve?"))?;
                    let desktop = recorder.0.borrow().contains(&Sent::Notice(remote));
                    expect("no desktop notice in the active window", !desktop)?
                }
                7 => {
                    expect(
                        "server tab blocked",
                        role(ui.dot_of(Some(away))) == Some("blocked"),
                    )?;
                    expect(
                        "workspace blocked",
                        role(ui.dot_of(None)) == Some("blocked"),
                    )?;
                    ui.drag.set(Some(Payload::Pane(left)));
                    let canvas = ui.rect();
                    let hover = ui
                        .hover(canvas.max_x() - 60., canvas.mid_y())
                        .ok_or("no drop target")?;
                    let side = Direction::Right;
                    let edge = Target::Slot(PaneSlot::Edge { pane: right, side });
                    expect("edge target", hover.target == edge && !hover.refused)?;
                    landing = Some(hover.rect)
                }
                8 => {
                    let tab = ui.shell.borrow().space().active();
                    let drawn = ui.views.borrow()[&tab].marked().ok_or("no drop overlay")?;
                    let want = landing.unwrap();
                    let near = |a: f64, b: f64| (a - b).abs() <= 1.;
                    let placed = near(drawn.x, want.x) && near(drawn.width, want.width);
                    expect("overlay frame", placed && near(drawn.height, want.height))?;
                    capture(&window, &path.replace(".png", "-drop.png"))?;
                    let canvas = ui.rect();
                    let dropped = ui.drop_pane(canvas.max_x() - 60., canvas.mid_y());
                    let leaves = ui.shell.borrow().page().tree.leaf_ids();
                    expect("pane drop", dropped && leaves == [right, left])?
                }
                9 => {
                    let tab = ui.shell.borrow().space().active();
                    let cleared = ui.views.borrow()[&tab].marked().is_none();
                    expect("overlay cleanup", cleared && ui.drag.get().is_none())?;
                    ui.drag.set(Some(Payload::Tab(home)));
                    let gap = BarDrop::Reorder { tab: home, gap: 2 };
                    expect("tab insertion", ui.bar_hover(Some(1e6)) == Some(gap))?;
                    let moved = ui.bar_drop(1e6);
                    let order = ui.shell.borrow().space().tabs.order().to_vec();
                    expect("tab reorder", moved && order == [away, home])?;
                    frames = first.total_frames();
                    ui.drag.set(Some(Payload::Pane(left)));
                    expect("pane to tab", ui.bar_drop(4.))?;
                    first.feed_output(b"moved\r\n")
                }
                10 => {
                    if !first.is_mapped()
                        || first.total_frames() <= frames
                        || !first
                            .read_screen_text()
                            .is_some_and(|s| s.contains("moved"))
                    {
                        return Ok(false);
                    }
                    let shell = ui.shell.borrow();
                    let page = shell.page();
                    let arrived = shell.space().active() == away && page.focus == left;
                    expect(
                        "pane moved",
                        arrived && page.tree.leaf_ids() == [remote, left],
                    )?;
                    let sent = recorder.0.borrow();
                    expect("clear on tab switch", sent.contains(&Sent::Close(remote)))?;
                    if says(&window, "Approve?") {
                        blocker = ": the card of the tab in front is still up";
                        return Ok(false);
                    }
                    drop((sent, shell));
                    ui.toggle(Slot::Bottom)
                }
                11 => ui.toggle(Slot::Right),
                12 => ui.toggle(Slot::Scratch),
                13 => {
                    let page_shown = |p: &super::state::Page| {
                        p.shown == [true; 2] && p.floating.is_some() && p.floating == p.panels[2]
                    };
                    if !page_shown(ui.shell.borrow().page()) {
                        return Err("panels missing".into());
                    }
                    let shell = ui.shell.borrow();
                    let page = shell.page();
                    let views = ui.views.borrow();
                    let view = &views[&shell.space().active()];
                    let bottom = page.panels[Slot::Bottom as usize].ok_or("no bottom drawer")?;
                    let want = split_view::frame(page, bottom, view.size()).ok_or("no frame")?;
                    let card = &view.panes[&bottom].card;
                    let got = card.compute_bounds(&view.root).ok_or("unplaced drawer")?;
                    let near = |a: f32, b: f64| (f64::from(a) - b).abs() <= 1.;
                    let placed = near(got.y(), want.y) && near(got.height(), want.height);
                    let under = want.y > view.canvas().max_y() && near(got.width(), want.width);
                    expect("bottom drawer under the canvas", placed && under)?;
                    drop((views, shell));
                    capture(&window, &path.replace(".png", "-panels.png"))?;
                    ui.theme(ZEN_PAPER_NAME)
                }
                14 => {
                    if ui.shell.borrow().theme.is_dark {
                        return Err("Paper did not apply".into());
                    }
                    capture(&window, &path.replace(".png", "-paper.png"))?;
                    ui.theme(ZEN_INK_NAME);
                    ui.toggle(Slot::Scratch)
                }
                15 => ui.run(KeyAction::Command(C::ToggleFocusMode)),
                16 => {
                    expect("Focus Mode", ui.shell.borrow().page().zoom)?;
                    expect(
                        "the Focus Mode button active in Focus Mode",
                        zoom_button(&ui) == ("zen-maximize-symbolic".into(), true),
                    )?;
                    capture(&window, &path.replace(".png", "-focus.png"))?;
                    ui.run(KeyAction::Command(C::ToggleFocusMode))
                }
                17 => {
                    expect(
                        "the Focus Mode button at rest out of Focus Mode",
                        zoom_button(&ui) == ("zen-maximize-symbolic".into(), false),
                    )?;
                    let canvas = ui.rect();
                    let unseen = KeyAction::Command(C::NewWorkspace);
                    ui.shell.borrow_mut().dispatch(unseen, canvas);
                    ui.shell.borrow_mut().selected = 0;
                    ui.refresh();
                    let row = ui.rows.borrow()[1].clone();
                    let menu = ui.workspace_menu(&row, 1);
                    let items = menu.child().and_downcast::<gtk4::Box>().ok_or("no menu")?;
                    let labels: Vec<_> =
                        std::iter::successors(items.first_child(), |w| w.next_sibling())
                            .filter_map(|w| w.downcast::<gtk4::Button>().ok())
                            .collect();
                    let rename = labels.first().ok_or("no menu items")?;
                    expect("workspace menu", labels.len() == 2 && menu.is_visible())?;
                    rename.emit_clicked();
                    let row = ui.rows.borrow()[1].clone();
                    let entry = ui.renaming.borrow().clone().ok_or("no rename entry")?;
                    let in_sidebar = entry.parent() == row.parent() && !row.is_visible();
                    expect("inline rename in the sidebar", in_sidebar)?;
                    entry.set_text("Renamed");
                    entry.emit_activate()
                }
                18 => {
                    let name = ui.shell.borrow().space().workspace.pinned_name.clone();
                    expect("workspace renamed", name.as_deref() == Some("Renamed"))?;
                    expect("rename closed", ui.renaming.borrow().is_none())?;
                    let mine = ui.shell.borrow().snapshot();
                    let kept = ui.kept.as_ref().ok_or("The window keeps no layout")?;
                    let saved = kept
                        .store
                        .save(&kept.base, &mine)
                        .map_err(|e| e.to_string())?;
                    let loaded = kept.store.load().map_err(|e| e.to_string())?;
                    if saved != mine
                        || Shell::load(loaded, String::new()).snapshot() != mine
                        || !ui.shell.borrow().theme.is_dark
                    {
                        return Err("layout or Ink mismatch".into());
                    }
                    let peer = Machine {
                        id: "core-peer".into(),
                        name: "peer".into(),
                    };
                    let mut theirs = mine.workspaces[0].clone();
                    theirs.key = glib::uuid_string_random().parse().unwrap();
                    theirs.pinned_name = Some("Peer Work".into());
                    theirs.tabs = (theirs.tabs.iter())
                        .map(|tab| {
                            tab.map_terminals(&mut |leaf| Terminal {
                                terminal: leaf.terminal.as_ref().map(|t| format!("peer/{t}")),
                                ..leaf.clone()
                            })
                        })
                        .collect();
                    ui.shell.borrow_mut().reconcile(Some(peer), vec![theirs]);
                    ui.refresh();
                    expect("peer workspace", ui.rows.borrow().len() == 3)?
                }
                19 => {
                    let tiles = ui.tiles.borrow().clone();
                    expect("machine tiles", tiles.len() == 3)?;
                    tiles[2].emit_clicked()
                }
                20 => {
                    let shell = ui.shell.borrow();
                    let machine = shell.space().machine.as_ref();
                    let on_peer = machine.is_some_and(|machine| machine.name == "peer");
                    expect("peer tile", on_peer && ui.rows.borrow().len() == 1)?;
                    expect("peer agents", ui.agent_rows.borrow().is_empty())?;
                    drop(shell);
                    capture(&window, &path.replace(".png", "-machine.png"))?;
                    display_name_field(&ui)?.set_text("  Peer Box ")
                }
                21 => {
                    capture(&window, &path.replace(".png", "-display-name.png"))?;
                    let saved =
                        crate::features::machines::machine_appearance::file(&ui.paths.state);
                    for (typed, shown) in [(None, "Peer Box"), (Some(""), "peer")] {
                        let entry = match typed {
                            Some(text) => {
                                let entry = display_name_field(&ui)?;
                                entry.set_text(text);
                                entry
                            }
                            None => ui.renaming.borrow().clone().ok_or("no name field")?,
                        };
                        entry.emit_activate();
                        expect("field closed", ui.renaming.borrow().is_none())?;
                        expect("tile name", ui.shell.borrow().tiles()[2].name == shown)?;
                        let file = std::fs::read_to_string(&saved).map_err(|e| e.to_string())?;
                        expect("saved name", file.contains("Peer Box") == typed.is_none())?;
                        let kept = ui
                            .shell
                            .borrow()
                            .space()
                            .machine
                            .as_ref()
                            .map(|m| m.name.clone());
                        expect("server name kept", kept.as_deref() == Some("peer"))?;
                    }
                    ui.run(KeyAction::SelectMachine(1));
                    let local = ui.rows.borrow().len() == 2 && ui.shell.borrow().selected == 0;
                    expect("this machine tile", local)?;
                    expect("agents listed", ui.agent_rows.borrow().len() == 3)?;
                    let blocked = ui.agents.borrow()[0].state == AgentState::Blocked;
                    expect("blocked agent leads", blocked)?;
                    ui.run(KeyAction::SelectMachine(0));
                    ui.run(KeyAction::SelectWorkspace(2))
                }
                22 => {
                    expect("workspace left", ui.shell.borrow().selected == 1)?;
                    jump = ui.agents.borrow()[0].pane;
                    let row = ui.agent_rows.borrow()[0].clone();
                    row.emit_clicked()
                }
                23 => {
                    let shell = ui.shell.borrow();
                    let there = shell.selected == 0 && shell.space().active() == away;
                    expect("agent jump", there && shell.page().focus == jump)?;
                    drop(shell);
                    let quiet = {
                        let attention = ui.attention.borrow();
                        let views = ui.views.borrow();
                        let mut panes: Vec<i64> = views[&away].panes.keys().copied().collect();
                        panes.sort();
                        panes
                            .into_iter()
                            .find(|&pane| attention.report(pane).is_none())
                    };
                    program = quiet.ok_or("no pane without an agent")?;
                    let mut shell = ui.shell.borrow_mut();
                    let page = shell.spaces[0].pages.get_mut(&away).unwrap();
                    page.terminals.get_mut(&program).unwrap().terminal = Some("program".into());
                    drop(shell);
                    let notes = glib::home_dir()
                        .join("notes")
                        .to_string_lossy()
                        .into_owned();
                    let nvim = Foreground {
                        name: "nvim".into(),
                        argv: vec!["nvim".into(), "notes.md".into()],
                        cwd: notes,
                        shell: false,
                        ..Foreground::default()
                    };
                    ui.server_facts(vec![
                        Fact::Foreground("program".into(), Some(nvim)),
                        reported("working", "claude", "", "Index the notes"),
                    ])
                }
                24 => {
                    let views = ui.views.borrow();
                    let icon = |pane: i64| {
                        let mark = &views[&away].panes[&pane].mark;
                        mark.icon_name().map(String::from)
                    };
                    expect(
                        "program brand",
                        icon(program) == Brand::of_program("nvim").map(|brand| brand.icon()),
                    )?;
                    let header = &views[&away].panes[&program];
                    let named = (header.name.text(), header.path.text());
                    expect("program header", named == ("nvim".into(), "~/notes".into()))?;
                    let folder = ui.shell.borrow().spaces[0].pages[&away].terminals[&program]
                        .cwd
                        .clone();
                    expect(
                        "followed folder",
                        folder.is_some_and(|f| f.ends_with("/notes")),
                    )?;
                    let claude = Some(Brand::of_agent("claude").icon());
                    expect("agent brand", icon(remote) == claude)?;
                    drop(views);
                    ui.run(KeyAction::Command(C::FocusSidebar))
                }
                25 => {
                    let row = ui.rows.borrow()[0].clone();
                    let focused = RootExt::focus(&window).is_some_and(|w| w == row);
                    expect("sidebar keyboard focus", focused)?;
                    capture(&window, &path.replace(".png", "-sidebar.png"))?;
                    ui.theme(ZEN_PAPER_NAME)
                }
                26 => {
                    capture(&window, &path.replace(".png", "-sidebar-paper.png"))?;
                    ui.theme(ZEN_INK_NAME);
                    ui.sidebar_key(Key::Down);
                    ui.sidebar_key(Key::Activate)
                }
                27 => {
                    let shell = ui.shell.borrow();
                    let moved = shell.selected == 1 && shell.sidebar_cursor.is_none();
                    expect("sidebar activation", moved)?;
                    drop(shell);
                    let terminal = RootExt::focus(&window)
                        .is_some_and(|w| w == widget || w.is_ancestor(&widget));
                    expect("keyboard back in the terminal", terminal)?;
                    ui.run(KeyAction::Command(C::ToggleSidebar))
                }
                28 => {
                    let collapsed = ui.reopen.is_mapped() && !ui.footer.is_mapped();
                    expect("collapsed sidebar toggle", collapsed)?;
                    capture(&window, &path.replace(".png", "-collapsed.png"))?;
                    ui.reopen.emit_clicked()
                }
                29 => {
                    let open = ui.footer.is_mapped() && !ui.reopen.is_mapped();
                    expect("sidebar footer", open)?;
                    ui.run(KeyAction::SelectWorkspace(1))
                }
                30 => {
                    let drawer = ui.shell.borrow().page().panels[Slot::Right as usize];
                    let drawer = drawer.ok_or("no right drawer")?;
                    let width = |ui: &Window| {
                        let shell = ui.shell.borrow();
                        let size = ui.views.borrow()[&shell.space().active()].size();
                        let frame = split_view::frame(shell.page(), drawer, size);
                        frame.map(|frame| (frame.width, size.width))
                    };
                    let (before, tab) = width(&ui).ok_or("right drawer hidden")?;
                    let near = |a: f64, b: f64| (a - b).abs() <= 1.;
                    let share = near(before, tab * 0.30) && before > PaneFloor::WIDTH;
                    expect("right drawer fraction", share)?;
                    ui.resize_right(-80.);
                    let (after, _) = width(&ui).ok_or("right drawer hidden")?;
                    expect("right drawer resize", near(after, before + 80.))?;
                    ui.toggle(Slot::Scratch)
                }
                31 => {
                    let page = ui.shell.borrow();
                    let open = page
                        .page()
                        .floating
                        .is_some_and(|id| page.page().slot(id) == Some(Slot::Scratch));
                    drop(page);
                    expect("Scratch open", open)?;
                    capture(&window, &path.replace(".png", "-scratch.png"))?;
                    ui.theme(ZEN_PAPER_NAME)
                }
                32 => {
                    capture(&window, &path.replace(".png", "-scratch-paper.png"))?;
                    ui.theme(ZEN_INK_NAME);
                    let tab = ui.shell.borrow().space().active();
                    let size = ui.views.borrow()[&tab].size();
                    let inside = ui.dismiss_scratch(size.width / 2., size.height / 2.);
                    expect("a press on Scratch keeps it", !inside)?;
                    expect("a press beside Scratch", ui.dismiss_scratch(4., 4.))?
                }
                33 => {
                    let shell = ui.shell.borrow();
                    let page = shell.page();
                    let kept = page.panels[2].is_some_and(|id| page.terminals.contains_key(&id));
                    expect(
                        "Scratch hidden with its shell",
                        page.floating.is_none() && kept,
                    )?;
                    drop(shell);
                    let commands = ui.footer.last_child().and_downcast::<gtk4::Button>();
                    commands.ok_or("no Commands button")?.emit_clicked();
                    expect(
                        "footer opens the palette",
                        ui.palette.kind() == Some(Kind::Commands),
                    )?;
                    ui.palette.entry().set_text("split horiz")
                }
                34 => {
                    let rows = ui.palette.rows();
                    let chosen = ui.palette.chosen().map(|item| item.target);
                    let split = Run::Action(KeyAction::Command(C::SplitHorizontal));
                    expect("palette filter", !rows.is_empty() && chosen == Some(split))?;
                    expect("palette focus", focused_in(&window, ui.palette.entry()))?;
                    capture(&window, &path.replace(".png", "-palette.png"))?;
                    tiles = ui.shell.borrow().page().tree.leaf_ids().len();
                    palette::key(&ui, gdk::Key::Return, gdk::ModifierType::empty());
                }
                35 => {
                    let leaves = ui.shell.borrow().page().tree.leaf_ids().len();
                    expect(
                        "palette run",
                        ui.palette.kind().is_none() && leaves == tiles + 1,
                    )?;
                    expect(
                        "palette gives focus back",
                        focused_in(&window, &active(&ui)),
                    )?;
                    ui.run(KeyAction::Command(C::ToggleWorkspacePicker));
                    ui.palette.entry().set_text("peer")
                }
                36 => {
                    let chosen = ui.palette.chosen().map(|item| (item.target, item.section));
                    let key = ui.shell.borrow().spaces[2].workspace.key.to_string();
                    let peer = Some((Run::Workspace(key), "peer".to_string()));
                    expect("workspace picker", chosen == peer)?;
                    capture(&window, &path.replace(".png", "-workspaces.png"))?;
                    ui.refresh();
                    let kept = focused_in(&window, ui.palette.entry());
                    expect("a refresh keeps the palette's focus", kept)?;
                    ui.palette.entry().set_text("");
                    palette::key(&ui, gdk::Key::n, gdk::ModifierType::CONTROL_MASK);
                    palette::key(&ui, gdk::Key::p, gdk::ModifierType::CONTROL_MASK);
                    palette::key(&ui, gdk::Key::Down, gdk::ModifierType::empty());
                    palette::key(&ui, gdk::Key::Down, gdk::ModifierType::empty());
                    palette::key(&ui, gdk::Key::Return, gdk::ModifierType::empty());
                }
                37 => {
                    expect("workspace switch", ui.shell.borrow().selected == 2)?;
                    ui.run(KeyAction::Command(C::ToggleAgentPicker))
                }
                38 => {
                    let item = ui.palette.chosen().ok_or("no agent")?;
                    let first =
                        matches!(item.target, Run::Pane(_)) && item.state == AgentState::Blocked;
                    expect("agent picker", first && ui.palette.rows().len() >= 2)?;
                    capture(&window, &path.replace(".png", "-agents.png"))?;
                    ui.theme(ZEN_PAPER_NAME)
                }
                39 => {
                    capture(&window, &path.replace(".png", "-agents-paper.png"))?;
                    ui.run(KeyAction::Command(C::ToggleCommandPalette));
                    expect("palette switch", ui.palette.kind() == Some(Kind::Commands))?
                }
                40 => {
                    capture(&window, &path.replace(".png", "-palette-paper.png"))?;
                    ui.run(KeyAction::Command(C::ToggleWorkspacePicker))
                }
                41 => {
                    capture(&window, &path.replace(".png", "-workspaces-paper.png"))?;
                    ui.run(KeyAction::Command(C::ToggleWorkspacePicker));
                    expect("picker toggles closed", ui.palette.kind().is_none())?;
                    ui.theme(ZEN_INK_NAME);
                    ui.run(KeyAction::Command(C::NextWaitingAgent));
                    let shell = ui.shell.borrow();
                    let focus = shell.page().focus;
                    let waiting = ui.attention.borrow().shown(focus) == AgentState::Blocked;
                    expect("jump to waiting agent", waiting)?
                }
                42 => {
                    capture(&window, &path)?;
                    let mut shell = ui.shell.borrow_mut();
                    let float = shell.ids.next();
                    let page = shell.page_mut();
                    page.add_float(float, super::state::terminal("/work"));
                    page.zoom = true;
                    drop(shell);
                    ui.dock(float);
                    let refusal = crate::features::panes::floats::DockRefusal::FocusMode.message();
                    expect("dock refusal notice", says(&window, &refusal))?;
                    let mut shell = ui.shell.borrow_mut();
                    let page = shell.page_mut();
                    page.zoom = false;
                    page.remove_float(float);
                    drop(shell);
                    ui.refresh();
                    let mut shell = ui.shell.borrow_mut();
                    let helper = shell.ids.next();
                    let page = shell.page_mut();
                    let attention = ui.attention.borrow();
                    let quiet = page.tree.root.leaf_ids().into_iter();
                    let agent = quiet
                        .into_iter()
                        .find(|&pane| attention.report(pane).is_none())
                        .ok_or("no pane without a status")?;
                    drop(attention);
                    let held = page.terminals.get_mut(&agent).ok_or("no agent pane")?;
                    held.terminal = Some("kept-agent".into());
                    held.pane = Some(901);
                    let record = zenterm_core::layout::Record {
                        name: Some("dev".into()),
                        parent: Some(901),
                        outlives_parent: false,
                    };
                    let float = Terminal {
                        record: Some(record),
                        pane: Some(902),
                        ..super::state::terminal("/work")
                    };
                    page.add_float(helper, float);
                    drop(shell);
                    let event = |seq: u64, kind: &str, data: serde_json::Value| {
                        let event = serde_json::json!({"method": "event", "params":
                            {"seq": seq, "terminal": "kept-agent", "type": kind, "data": data}});
                        super::terminals::read(
                            &zenterm_server_client::ServerEvent::Event(event),
                            &mut 0,
                        )
                    };
                    let kept = zenterm_server_client::ServerEvent::Snapshot(
                        serde_json::json!({"seq": 0, "terminals": [
                        {"address": "kept-agent", "state": "live",
                         "status": {"state": "working", "app": "claude"},
                         "foreground": {"name": "claude", "shell": false}}]}),
                    );
                    ui.server_facts(super::terminals::read(&kept, &mut 0));
                    ui.server_facts(event(1, "status", serde_json::json!({"status": null})));
                    let floated = |ui: &Window| ui.shell.borrow().page().is_float(helper);
                    expect("a kept agent keeps its float through a clear", floated(&ui))?;
                    let back = serde_json::json!({"name": "bash", "shell": true});
                    ui.server_facts(event(2, "foreground", back));
                    expect("a kept agent's exit closes its float", !floated(&ui))?;
                    println!(
                        "chrome split=2 tabs=2 preserved_frames={frames}->{} dmabuf={} status=working,done,blocked notices=card suppressed=in-view cleared=focus,tab overlay=edge drop=pane,tab,reorder drawers=2 scratch=ok focus_button=active,rest rename=menu,inline themes=paper,ink layout=roundtrip machines=tile,filter agents=list,jump brands=program,agent sidebar=keys,footer,collapsed right_drawer=fraction,resize scratch_dismiss=outside dock_refusal=notice kept_agent_float=clear,exit palette=commands,workspaces,agents,waiting saved={path}",
                        first.total_frames(),
                        first.presented_dmabuf()
                    );
                    return Ok(true);
                }
                _ => unreachable!(),
            }
            stage += 1;
            Ok(false)
        };
        match step() {
            Ok(false) => return glib::ControlFlow::Continue,
            Ok(true) => success.set(true),
            Err(e) => eprintln!("STAGE {stage}: {e}"),
        }
        let _ = std::fs::remove_dir_all(&ui.paths.state);
        window.close();
        glib::ControlFlow::Break
    });
}
