use super::{
    state::{Effect, Machine, Reconciled, Shell, Slot},
    store::{LayoutStore, LocalStore, settings},
    terminals::{self, TerminalReports},
};
use crate::design_lint::sources;
use crate::features::{
    nav_drag::dnd::{BAR, BarDrop, Chip, Payload, REACH, Shape, Target, bar_drop},
    panes::floats::{Ending, LineageKeys},
    panes::pane_view::{close_tip, hide_tip},
    panes::split_view,
};
use std::fs;
use zenterm_core::{
    commands::CommandId as C,
    config::{GeneralConfig, TabBarPosition},
    keymap::{KeyAction as Action, Platform, SCRATCH_FLOAT_ID, parse_chord},
    layout::{LayoutDocument, Workspace},
    panes::{Direction, PaneFloor, PaneNode, PanePoint, PaneRect, PaneSize, PaneSlot, SplitAxis},
    theme::{AccentSlot, ChromeTheme, ThemeFile, ZEN_PAPER_SOURCE},
    xdg::XdgPaths,
};

const GAP: f64 = 8.;

fn shell() -> Shell {
    Shell::load(
        LayoutDocument {
            workspaces: vec![],
            core: None,
        },
        "/work".into(),
    )
}
fn rect() -> PaneRect {
    PaneRect::new(0., 0., 1200., 900.)
}
fn run(s: &mut Shell, cmd: C) {
    assert_eq!(s.dispatch(Action::Command(cmd), rect()), Effect::Render)
}
fn shortcut(s: &mut Shell, key: &str) -> Effect {
    let action = s
        .keymap
        .lookup(&parse_chord(key, Platform::Linux).unwrap())
        .unwrap()
        .clone();
    s.dispatch(action, rect())
}

#[test]
fn workspaces_keep_their_tabs_and_selection() {
    let mut s = shell();
    let first = s.space().active();
    run(&mut s, C::NewTab);
    let second = s.space().active();
    s.rename(false, "  build ").unwrap();
    s.rename(true, "  core ").unwrap();
    run(&mut s, C::MoveTabLeft);
    assert_eq!(s.space().tabs.order(), &[second, first]);
    assert_eq!(s.space().active(), second);
    run(&mut s, C::MoveTabRight);
    run(&mut s, C::NewWorkspace);
    let other = s.space().active();
    assert_ne!(other, first);
    run(&mut s, C::PrevWorkspace);
    assert_eq!(s.space().active(), second);
    assert_eq!(s.page().tab.name.as_deref(), Some("build"));
    assert_eq!(s.space().workspace.pinned_name.as_deref(), Some("core"));
    run(&mut s, C::NextWorkspace);
    assert_eq!(s.space().active(), other);
    s.dispatch(Action::SelectWorkspace(1), rect());
    shortcut(&mut s, "ctrl+1");
    assert_eq!(s.space().active(), first);
    run(&mut s, C::PrevTab);
    assert_eq!(s.space().active(), second);
    run(&mut s, C::NextTab);
    run(&mut s, C::CloseTab);
    assert_eq!(s.space().active(), second);
    run(&mut s, C::CloseWorkspace);
    assert_eq!(s.space().active(), other);
    run(&mut s, C::ClosePane);
    assert_ne!(s.space().active(), other);
    assert_eq!(s.spaces.len(), 1);
}

#[test]
fn splits_focus_move_and_close_without_losing_the_other_tab() {
    let mut s = shell();
    let left = s.page().focus;
    shortcut(&mut s, "ctrl+shift+d");
    let top = s.page().focus;
    shortcut(&mut s, "ctrl+shift+e");
    let bottom = s.page().focus;
    for (cmd, id) in [
        (C::NavUp, top),
        (C::NavDown, bottom),
        (C::NavLeft, left),
        (C::NavRight, top),
        (C::NextPane, bottom),
        (C::PrevPane, top),
    ] {
        run(&mut s, cmd);
        assert_eq!(s.page().focus, id)
    }
    run(&mut s, C::MovePaneDown);
    assert_eq!(s.page().tree.leaf_ids(), [left, bottom, top]);
    run(&mut s, C::FlipHorizontal);
    run(&mut s, C::FlipVertical);
    assert_eq!(s.page().tree.leaf_ids(), [top, bottom, left]);
    let tree = s.page().tree.clone();
    run(&mut s, C::NewTab);
    run(&mut s, C::SplitBestFit);
    assert_eq!(s.page().tree.leaf_ids().len(), 2);
    run(&mut s, C::PrevTab);
    assert_eq!(s.page().tree, tree);
    run(&mut s, C::ClosePane);
    assert_eq!(s.page().tree.leaf_ids(), [bottom, left]);
    assert!(!s.page().terminals.contains_key(&top));
}

#[test]
fn divider_clamps_and_equalizes_in_both_axes() {
    for (cmd, resize, vertical) in [
        (C::SplitVertical, C::ResizeRight, true),
        (C::SplitHorizontal, C::ResizeDown, false),
    ] {
        let mut s = shell();
        let small = PaneRect::new(0., 0., PaneFloor::WIDTH, PaneFloor::HEIGHT);
        s.dispatch(Action::Command(cmd), small);
        assert_eq!(s.page().tree.leaf_ids().len(), 1);
        let first = s.page().focus;
        run(&mut s, cmd);
        let PaneNode::Split { id, .. } = s.page().tree.root else {
            panic!()
        };
        run(&mut s, resize);
        assert!(s.page().tree.ratio(id).unwrap() > 0.5);
        for delta in [-5000., 5000.] {
            s.page_mut().resize(id, delta, rect());
            let frames = s.page().tree.root.frames(rect(), GAP).unwrap();
            let f = frames[&if delta < 0. { first } else { s.page().focus }];
            if vertical {
                assert!((f.width - PaneFloor::WIDTH).abs() < 1e-8)
            } else {
                assert!((f.height - PaneFloor::HEIGHT).abs() < 1e-8)
            }
        }
        run(&mut s, C::EqualizeAllPanes);
        let PaneNode::Split { ratio, .. } = s.page().tree.root else {
            panic!()
        };
        assert_eq!(ratio, 0.5)
    }
}

#[test]
fn nested_drag_moves_only_the_selected_divider() {
    let mut s = shell();
    run(&mut s, C::SplitVertical);
    run(&mut s, C::SplitHorizontal);
    run(&mut s, C::SplitVertical);
    let tree = &s.page().tree;
    let first = tree.root.first_leaf();
    let last = tree.focused_leaf;
    let id = tree
        .enclosing_split(last, zenterm_core::panes::SplitAxis::Vertical)
        .unwrap()
        .split;
    let before = tree.root.frames(rect(), GAP).unwrap();
    s.page_mut().resize(id, 20., rect());
    let after = s.page().tree.root.frames(rect(), GAP).unwrap();
    assert_eq!(before[&first], after[&first]);
    assert!((after[&last].x - before[&last].x - 20.).abs() < 1e-8);
}

#[test]
fn drawers_and_scratch_hide_without_closing_and_zoom_is_local() {
    let mut s = shell();
    let main = s.page().focus;
    run(&mut s, C::ToggleSidebar);
    assert!(!s.sidebar);
    run(&mut s, C::ToggleFocusMode);
    assert!(!s.page().zoom);
    for (key, slot) in [
        ("ctrl+shift+b", Slot::Bottom),
        ("ctrl+shift+\\", Slot::Right),
        ("ctrl+shift+;", Slot::Scratch),
    ] {
        shortcut(&mut s, key);
        let id = s.page().focus;
        assert_eq!(s.page().slot(id), Some(slot));
        assert!(s.page().visible(id));
        if slot != Slot::Scratch {
            run(&mut s, C::ToggleFocusMode);
            assert!(!s.page().visible(main));
            assert!(!s.page().shared());
            run(&mut s, C::ToggleFocusMode);
            assert!(s.page().shared())
        }
        shortcut(&mut s, key);
        assert!(!s.page().visible(id));
        assert_eq!(s.page().focus, main);
        shortcut(&mut s, key);
        assert_eq!(s.page().focus, id);
        run(&mut s, C::ClosePane);
        assert!(!s.page().terminals.contains_key(&id));
        assert_eq!(s.page().focus, main)
    }
}

fn moved_to(s: &mut Shell, address: &str, folder: &str) {
    let pane = s.page().focus;
    s.page_mut().terminals.get_mut(&pane).unwrap().terminal = Some(address.into());
    let event = zenterm_server_client::ServerEvent::Event(serde_json::json!({"jsonrpc": "2.0",
        "method": "event", "params": {"seq": 1, "terminal": address, "type": "foreground",
        "data": {"name": "zsh", "argv": ["-zsh"], "cwd": folder, "shell": true}}}));
    let mut reports = TerminalReports::default();
    reports.apply(terminals::read(&event, &mut 0));
    assert!(terminals::follow_folders(s, &reports));
}
fn focused_folder(s: &Shell) -> Option<&str> {
    s.page().terminals[&s.page().focus].cwd.as_deref()
}

#[test]
fn a_split_drawer_and_scratch_open_in_the_folder_the_focused_pane_moved_to() {
    let mut s = shell();
    moved_to(&mut s, "t1", "/work/api");
    run(&mut s, C::SplitVertical);
    assert_eq!(focused_folder(&s), Some("/work/api"));
    shortcut(&mut s, "ctrl+shift+b");
    assert_eq!(s.page().slot(s.page().focus), Some(Slot::Bottom));
    assert_eq!(focused_folder(&s), Some("/work/api"));
    moved_to(&mut s, "t2", "/tmp/logs");
    shortcut(&mut s, "ctrl+shift+\\");
    assert_eq!(
        focused_folder(&s),
        Some("/tmp/logs"),
        "a focused drawer leads"
    );
    shortcut(&mut s, "ctrl+shift+;");
    assert_eq!(s.page().slot(s.page().focus), Some(Slot::Scratch));
    assert_eq!(focused_folder(&s), Some("/tmp/logs"));
}

#[test]
fn config_rebinds_base_keys_and_reloads_user_palette() {
    let mut s = shell();
    let dir = gtk4::glib::mkdtemp(std::env::temp_dir().join("zen-config-XXXXXX")).unwrap();
    let paths = XdgPaths::resolve(|_| None, &dir, 1);
    fs::create_dir_all(paths.config.join("themes")).unwrap();
    fs::write(paths.config.join("themes/custom.ghostty"), ZEN_PAPER_SOURCE).unwrap();
    fs::write(paths.config_file(),"theme = custom\npane-headers = false\ntab-bar-position = top\nkeybind = new_tab=ctrl+shift+1\nkeybind = close_tab=none\n").unwrap();
    let (cfg, theme, _) = settings(&paths).unwrap();
    s.configure(cfg, theme);
    assert_eq!(s.theme.background, ThemeFile::zen_paper().background);
    assert_eq!(s.config.tab_bar_position, TabBarPosition::Top);
    assert!(!s.config.pane_headers);
    assert!(
        s.keymap
            .lookup(&parse_chord("ctrl+shift+t", Platform::Linux).unwrap())
            .is_none()
    );
    assert!(
        s.keymap
            .lookup(&parse_chord("ctrl+alt+w", Platform::Linux).unwrap())
            .is_none()
    );
    shortcut(&mut s, "ctrl+shift+1");
    assert_eq!(s.space().tabs.order().len(), 2);
    assert_eq!(shortcut(&mut s, "ctrl+shift+,"), Effect::Reload);
    fs::remove_file(paths.config.join("themes/custom.ghostty")).unwrap();
    let (cfg, theme, _) = settings(&paths).unwrap();
    assert_eq!(cfg, s.config);
    assert_eq!(theme, ThemeFile::zen_ink());
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn tab_and_workspace_chords_follow_the_bracket_grammar() {
    let mut s = shell();
    let first = s.space().active();
    shortcut(&mut s, "ctrl+shift+t");
    let second = s.space().active();
    for (key, tab) in [
        ("ctrl+shift+[", first),
        ("ctrl+shift+]", second),
        ("ctrl+shift+tab", first),
        ("ctrl+tab", second),
        ("ctrl+page_up", first),
        ("ctrl+page_down", second),
        ("ctrl+1", first),
        ("ctrl+2", second),
    ] {
        assert_eq!(shortcut(&mut s, key), Effect::Render, "{key}");
        assert_eq!(s.space().active(), tab, "{key}");
    }
    shortcut(&mut s, "ctrl+alt+page_up");
    assert_eq!(s.space().tabs.order(), &[second, first]);
    shortcut(&mut s, "ctrl+alt+page_down");
    assert_eq!(s.space().tabs.order(), &[first, second]);
    shortcut(&mut s, "ctrl+shift+n");
    assert_eq!((s.spaces.len(), s.selected), (2, 1));
    for (key, selected) in [
        ("ctrl+alt+[", 0),
        ("ctrl+alt+]", 1),
        ("ctrl+shift+page_up", 0),
        ("ctrl+shift+page_down", 1),
        ("alt+1", 0),
        ("alt+2", 1),
    ] {
        assert_eq!(shortcut(&mut s, key), Effect::Render, "{key}");
        assert_eq!(s.selected, selected, "{key}");
    }
    shortcut(&mut s, "ctrl+alt+w");
    assert_eq!(s.spaces.len(), 1);
}

#[test]
fn keys_resolve_from_their_unshifted_level_zero_keyval() {
    use gtk4::gdk::Key;
    use zenterm_core::keymap::{Modifiers, default_keymap};
    let keymap = default_keymap(Platform::Linux);
    let held = |spec: &str| {
        parse_chord(&format!("{spec}+f1"), Platform::Linux)
            .unwrap()
            .modifiers
    };
    let none = Vec::<Key>::new;
    let resolve =
        |modifiers: Modifiers, base: Key| super::window::resolve(&keymap, modifiers, base, none);
    for (modifiers, base, token) in [
        ("alt+shift", Key::_1, "select_machine_1"),
        ("alt+shift", Key::_0, "select_machine_0"),
        ("ctrl+shift", Key::Tab, "prev_tab"),
        ("ctrl+shift", Key::ISO_Left_Tab, "prev_tab"),
        ("ctrl", Key::Tab, "next_tab"),
        ("ctrl", Key::Page_Down, "next_tab"),
        ("ctrl+shift", Key::Page_Up, "prev_workspace"),
        ("ctrl", Key::Insert, "copy_to_clipboard"),
        ("shift", Key::Insert, "paste_from_clipboard"),
        ("shift", Key::F2, "rename_workspace"),
        ("ctrl+shift", Key::semicolon, "toggle_float:scratch"),
        ("ctrl+shift", Key::bracketright, "next_tab"),
        ("ctrl+shift", Key::backslash, "toggle_right_drawer"),
        ("ctrl+shift", Key::Return, "toggle_focus_mode"),
        ("ctrl+shift", Key::comma, "reload_config"),
        ("ctrl", Key::equal, "increase_font_size"),
        ("ctrl", Key::minus, "decrease_font_size"),
        ("alt", Key::Left, "nav_left"),
        ("alt", Key::equal, "equalize_panes"),
    ] {
        assert_eq!(
            resolve(held(modifiers), base).map(|a| a.token()),
            Some(token.to_string()),
            "{modifiers}+{}",
            base.name().unwrap()
        );
    }
    assert_eq!(
        super::window::resolve(&keymap, Modifiers::default(), Key::F2, none),
        Some(Action::Command(C::RenameTab))
    );
    assert_eq!(resolve(held("alt+shift"), Key::exclam), None);
    assert_eq!(
        super::window::resolve(&keymap, held("ctrl+shift"), Key::Cyrillic_ve, || {
            vec![Key::Cyrillic_ve, Key::d]
        }),
        Some(Action::Command(C::SplitVertical))
    );
}

#[test]
fn a_chord_linux_has_no_handler_for_stays_with_the_terminal() {
    let mut s = shell();
    for key in ["ctrl+,", "ctrl+shift+f"] {
        assert!(shortcut(&mut s, key).unhandled(), "{key}");
    }
    for key in [
        "ctrl+shift+c",
        "shift+insert",
        "f2",
        "ctrl+shift+t",
        "ctrl+shift+;",
        "alt+shift+[",
        "alt+shift+1",
    ] {
        assert!(!shortcut(&mut s, key).unhandled(), "{key}");
    }
}

#[test]
fn dispatch_routes_host_and_window_actions() {
    let mut s = shell();
    assert_eq!(
        shortcut(&mut s, "ctrl+shift+c"),
        Effect::Host(Action::CopyToClipboard)
    );
    assert_eq!(
        shortcut(&mut s, "ctrl+shift+v"),
        Effect::Host(Action::PasteFromClipboard)
    );
    assert_eq!(
        shortcut(&mut s, "ctrl+insert"),
        Effect::Host(Action::CopyToClipboard)
    );
    assert_eq!(
        shortcut(&mut s, "shift+insert"),
        Effect::Host(Action::PasteFromClipboard)
    );
    assert_eq!(shortcut(&mut s, "f2"), Effect::Window(C::RenameTab));
    assert_eq!(
        shortcut(&mut s, "shift+f2"),
        Effect::Window(C::RenameWorkspace)
    );
    for (key, cmd) in [
        ("ctrl+shift+p", C::ToggleCommandPalette),
        ("ctrl+shift+k", C::ToggleWorkspacePicker),
        ("ctrl+shift+o", C::ToggleAgentPicker),
        ("ctrl+shift+a", C::NextWaitingAgent),
    ] {
        assert_eq!(shortcut(&mut s, key), Effect::Window(cmd), "{key}")
    }
    let tool = Action::ToggleFloat("tool".into());
    assert_eq!(s.dispatch(tool, rect()), Effect::ToolFloat("tool".into()));
    let search = Action::Command(C::ToggleSearch);
    assert_eq!(s.dispatch(search.clone(), rect()), Effect::Host(search))
}

#[test]
fn layout_merges_independent_edits_and_refuses_to_overwrite_damage() {
    let mut s = shell();
    let dir = gtk4::glib::mkdtemp(std::env::temp_dir().join("zen-layout-XXXXXX")).unwrap();
    let store = LocalStore(dir.clone());
    let empty = store.load().unwrap();
    run(&mut s, C::SplitVertical);
    run(&mut s, C::ToggleBottomDrawer);
    run(&mut s, C::ToggleRightDrawer);
    shortcut(&mut s, "ctrl+shift+;");
    run(&mut s, C::NewTab);
    let base = store.save(&empty, &s.snapshot()).unwrap();
    let mut other = Shell::load(store.load().unwrap(), "/work".into());
    assert_eq!(other.snapshot(), s.snapshot());
    other.rename(false, "remote").unwrap();
    store.save(&base, &other.snapshot()).unwrap();
    s.rename(false, "local").unwrap();
    let merged = store.save(&base, &s.snapshot()).unwrap();
    assert_eq!(store.load().unwrap(), merged);
    let tabs = &merged.workspaces[0].tabs;
    assert_eq!(tabs[0].name.as_deref(), Some("remote"));
    assert_eq!(tabs[1].name.as_deref(), Some("local"));
    assert_eq!(tabs[0].terminals().len(), 5);
    let fresh = store.initial(false);
    assert_eq!(fresh, empty);
    let second = Shell::load(fresh.clone(), "/work".into());
    let both = store.save(&fresh, &second.snapshot()).unwrap();
    assert_eq!(both.workspaces.len(), 2);
    assert!(both.workspaces.contains(&merged.workspaces[0]));
    let path = dir.join("layout.json");
    fs::write(&path, "bad").unwrap();
    assert_eq!(store.initial(true), empty);
    assert!(store.save(&base, &merged).is_err());
    assert_eq!(fs::read_to_string(path).unwrap(), "bad");
    fs::remove_dir_all(dir).unwrap()
}

#[test]
fn every_shipped_command_runs_in_the_chrome() {
    use zenterm_core::commands::{LinuxParity, PaletteOnlyCommand, RegistryCommand as R};
    for &cmd in R::ALL {
        let action = match cmd {
            R::PaletteOnly(PaletteOnlyCommand::OpenPage) => Action::Command(C::NewPageTab),
            R::SelectTab => Action::SelectTab(1),
            R::SelectWorkspace => Action::SelectWorkspace(1),
            R::SelectMachine => Action::SelectMachine(1),
            R::Plain(cmd) => Action::Command(cmd),
            R::ToggleToolFloat | R::PaletteOnly(_) => {
                assert_ne!(cmd.linux_parity(), LinuxParity::Shipped, "{cmd:?}");
                continue;
            }
        };
        let handled = !matches!(shell().dispatch(action, rect()), Effect::Host(_));
        assert_eq!(
            cmd.linux_parity() == LinuxParity::Shipped,
            handled && cmd != R::Plain(C::NewWindow),
            "{cmd:?}"
        );
    }
}

fn size() -> PaneSize {
    rect().size()
}
fn at(x: f64, y: f64) -> PanePoint {
    PanePoint { x, y }
}
fn edge(pane: i64, side: Direction) -> Target {
    Target::Slot(PaneSlot::Edge { pane, side })
}

#[test]
fn a_dragged_pane_resolves_and_lands_through_the_core_tree() {
    let mut s = shell();
    let left = s.page().focus;
    run(&mut s, C::SplitVertical);
    let mid = s.page().focus;
    run(&mut s, C::SplitVertical);
    let right = s.page().focus;
    assert_eq!(s.page().tree.leaf_ids(), [left, mid, right]);
    let frames = s.page().tree.root.frames(rect(), GAP).unwrap();
    let hover = |s: &Shell, x, y| s.page().hover(right, at(x, y), size(), rect());

    let onto = hover(&s, frames[&left].mid_x() - 120., 450.).unwrap();
    assert_eq!(onto.target, edge(left, Direction::Left));
    assert_eq!(
        (onto.shape, onto.refused, onto.label),
        (Shape::Area, false, "")
    );
    let lands = s.page().tree.drop(
        right,
        PaneSlot::Edge {
            pane: left,
            side: Direction::Left,
        },
        rect(),
        GAP,
    );
    assert_eq!(
        lands,
        Some(zenterm_core::panes::PaneDrop::Lands { frame: onto.rect })
    );

    let swap = hover(&s, frames[&left].mid_x(), 450.).unwrap();
    assert_eq!(swap.target, Target::Slot(PaneSlot::Swap { with: left }));
    assert_eq!((swap.rect, swap.label), (frames[&left], "Swap"));

    assert_eq!(hover(&s, frames[&right].mid_x(), 450.), None);
    assert_eq!(hover(&s, -4., 450.), None);

    let top = hover(&s, 600., BAR + 2.).unwrap();
    const { assert!(BAR + 2. < REACH) }
    assert_eq!(
        top.target,
        Target::Slot(PaneSlot::RootEdge {
            side: Direction::Up
        })
    );
    assert_eq!(
        (top.shape, top.rect),
        (Shape::Line, PaneRect::new(0., 0., 1200., GAP))
    );

    let between = hover(&s, frames[&left].max_x() + GAP / 2., 450.).unwrap();
    let Target::Slot(PaneSlot::Divider { split }) = between.target else {
        panic!("{between:?}")
    };
    assert_eq!(between.shape, Shape::Line);
    assert_eq!(
        between.rect,
        s.page().tree.divider_band(split, &frames).unwrap().band
    );
    assert!(s.land(right, between.target, rect()));
    assert_eq!(s.page().tree.leaf_ids(), [left, right, mid]);
    assert_eq!(s.page().focus, right);

    assert!(s.land(right, top.target, rect()));
    let PaneNode::Split { axis, .. } = s.page().tree.root else {
        panic!()
    };
    assert_eq!(axis, SplitAxis::Horizontal);
    assert_eq!(s.page().tree.leaf_ids(), [right, left, mid]);
    assert_eq!(s.page().tree.focused_leaf, right);
}

#[test]
fn a_drop_with_no_room_is_refused_and_changes_nothing() {
    let mut s = shell();
    let left = s.page().focus;
    run(&mut s, C::SplitVertical);
    let right = s.page().focus;
    let tight = PaneRect::new(
        0.,
        0.,
        2. * PaneFloor::WIDTH + GAP,
        PaneFloor::HEIGHT + 2. * REACH,
    );
    let frames = s.page().tree.root.frames(tight, GAP).unwrap();
    let point = at(frames[&left].mid_x(), tight.max_y() - REACH - 2.);
    let hover = s.page().hover(right, point, tight.size(), tight).unwrap();
    assert_eq!(hover.target, edge(left, Direction::Down));
    assert_eq!(
        (hover.refused, hover.label, hover.rect),
        (true, "No Room", frames[&left])
    );
    let before = s.page().tree.clone();
    assert!(!s.land(right, hover.target, tight));
    assert_eq!(s.page().tree, before);
}

#[test]
fn drawers_take_swap_and_release_dragged_panes() {
    let mut s = shell();
    let main = s.page().focus;
    let bar = |s: &Shell, pane, slot| {
        let point = if slot == Slot::Bottom {
            at(600., 900. - BAR / 2.)
        } else {
            at(1200. - BAR / 2., 450.)
        };
        s.page().hover(pane, point, size(), rect())
    };
    let alone = bar(&s, main, Slot::Bottom).unwrap();
    assert_eq!(
        (alone.target, alone.refused, alone.label),
        (Target::Drawer(Slot::Bottom), true, "No Room")
    );
    assert!(!s.land(main, alone.target, rect()));

    run(&mut s, C::SplitVertical);
    let other = s.page().focus;
    let empty = bar(&s, other, Slot::Right).unwrap();
    assert_eq!(
        (empty.refused, empty.label, empty.shape),
        (false, "", Shape::Area)
    );
    assert!(s.land(other, empty.target, rect()));
    assert_eq!(s.page().tree.leaf_ids(), [main]);
    assert_eq!(s.page().slot(other), Some(Slot::Right));
    assert!(s.page().visible(other));
    assert_eq!(s.page().focus, other);
    assert_eq!(bar(&s, other, Slot::Right), None);

    run(&mut s, C::ToggleBottomDrawer);
    let drawer = s.page().focus;
    let swap = bar(&s, drawer, Slot::Right).unwrap();
    assert_eq!((swap.refused, swap.label), (false, "Swap"));
    assert!(s.land(drawer, swap.target, rect()));
    assert_eq!(s.page().panels[..2], [Some(other), Some(drawer)]);
    assert_eq!(s.page().shown[..2], [true, true]);

    let trade = bar(&s, main, Slot::Bottom).unwrap();
    assert_eq!((trade.refused, trade.label), (false, "Swap"));
    assert!(s.land(main, trade.target, rect()));
    assert_eq!(s.page().tree.leaf_ids(), [other]);
    assert_eq!(s.page().panels[0], Some(main));

    let canvas = split_view::canvas(s.page(), size());
    let back = s
        .page()
        .hover(
            drawer,
            at(canvas.mid_x() + 100., canvas.mid_y()),
            size(),
            canvas,
        )
        .unwrap();
    assert_eq!(back.target, edge(other, Direction::Right));
    assert!(s.land(drawer, back.target, canvas));
    assert_eq!(s.page().tree.leaf_ids(), [other, drawer]);
    assert_eq!((s.page().panels[1], s.page().shown[1]), (None, false));
    assert_eq!(s.page().focus, drawer);
    assert_eq!(
        Shell::load(s.snapshot(), String::new()).snapshot(),
        s.snapshot()
    );

    shortcut(&mut s, "ctrl+shift+;");
    let scratch = s.page().focus;
    assert_eq!(
        s.page()
            .hover(scratch, at(canvas.mid_x(), 450.), size(), canvas),
        None
    );
    assert!(!s.land(scratch, back.target, canvas));
    shortcut(&mut s, "ctrl+shift+;");
    run(&mut s, C::ToggleFocusMode);
    assert!(s.page().zoom);
    assert_eq!(
        s.page()
            .hover(drawer, at(canvas.mid_x(), 450.), size(), canvas),
        None
    );
}

#[test]
fn a_dragged_tab_reorders_at_the_gap_under_the_pointer() {
    let mut s = shell();
    let a = s.space().active();
    run(&mut s, C::NewTab);
    let b = s.space().active();
    run(&mut s, C::NewTab);
    let c = s.space().active();
    let chips = [(a, 0., 50.), (b, 52., 100.), (c, 102., 150.)].map(|(tab, start, end)| Chip {
        tab,
        start,
        end,
    });
    let over = |payload, x| bar_drop(payload, &chips, c, x);
    assert_eq!(over(Payload::Tab(a), 10.), None);
    assert_eq!(over(Payload::Tab(a), 40.), None);
    assert_eq!(
        over(Payload::Tab(a), 120.),
        Some(BarDrop::Reorder { tab: a, gap: 2 })
    );
    assert_eq!(
        over(Payload::Tab(a), 900.),
        Some(BarDrop::Reorder { tab: a, gap: 3 })
    );
    assert_eq!(
        over(Payload::Tab(c), 60.),
        Some(BarDrop::Reorder { tab: c, gap: 1 })
    );
    assert_eq!(over(Payload::Tab(99), 60.), None);
    assert_eq!(
        over(Payload::Pane(7), 60.),
        Some(BarDrop::Send { pane: 7, tab: b })
    );
    assert_eq!(over(Payload::Pane(7), 51.), None);
    assert_eq!(over(Payload::Pane(7), 120.), None);

    assert!(s.reorder(a, 2));
    assert_eq!(s.space().tabs.order(), [b, a, c]);
    assert!(s.reorder(a, 3));
    assert_eq!(s.space().tabs.order(), [b, c, a]);
    assert!(!s.reorder(a, 3));
    assert!(s.reorder(c, 0));
    assert_eq!(s.space().tabs.order(), [c, b, a]);
    assert_eq!(s.space().active(), c);
    assert!(!s.reorder(99, 0));
}

#[test]
fn a_pane_dropped_on_a_tab_moves_there_with_its_terminal() {
    let mut s = shell();
    let home = s.space().active();
    let first = s.page().focus;
    s.page_mut().terminals.get_mut(&first).unwrap().terminal = Some("t1".into());
    run(&mut s, C::SplitVertical);
    let second = s.page().focus;
    run(&mut s, C::NewTab);
    let away = s.space().active();
    let guest = s.page().focus;
    run(&mut s, C::PrevTab);
    let floor = PaneRect::new(0., 0., PaneFloor::WIDTH, PaneFloor::HEIGHT);
    assert!(!s.send(second, away, floor));
    assert!(!s.send(second, home, rect()));
    assert!(!s.send(second, 99, rect()));
    assert_eq!(s.page().tree.leaf_ids(), [first, second]);

    assert!(s.send(second, away, rect()));
    assert_eq!(s.space().active(), away);
    assert_eq!(s.page().tree.leaf_ids(), [guest, second]);
    assert_eq!(s.page().focus, second);
    assert_eq!(s.space().pages[&home].tree.leaf_ids(), [first]);
    assert!(!s.space().pages[&home].terminals.contains_key(&second));
    assert_eq!(s.pane_at("t1"), Some(first));
    assert_eq!(s.pane_at("t2"), None);

    run(&mut s, C::PrevTab);
    run(&mut s, C::ToggleRightDrawer);
    let drawer = s.page().focus;
    assert!(!s.send(first, away, rect()));
    assert!(s.space().pages[&home].terminals.contains_key(&drawer));
    run(&mut s, C::ClosePane);
    assert!(s.send(first, away, rect()));
    assert_eq!(s.space().tabs.order(), [away]);
    assert!(!s.space().pages.contains_key(&home));
    assert_eq!(s.page().tree.leaf_ids(), [guest, second, first]);
    assert_eq!(s.pane_at("t1"), Some(first));
    assert!(s.holds(first) && !s.holds(99));
    assert_eq!(
        Shell::load(s.snapshot(), String::new()).snapshot(),
        s.snapshot()
    );
}

#[test]
fn revealing_a_pane_selects_its_workspace_tab_and_drawer() {
    let mut s = shell();
    let main = s.page().focus;
    run(&mut s, C::ToggleRightDrawer);
    let drawer = s.page().focus;
    run(&mut s, C::ToggleRightDrawer);
    run(&mut s, C::SplitVertical);
    run(&mut s, C::ToggleFocusMode);
    let tab = s.space().active();
    run(&mut s, C::NewTab);
    run(&mut s, C::NewWorkspace);
    assert!(!s.reveal(99));
    assert_eq!(s.selected, 1);
    assert!(s.reveal(drawer));
    assert_eq!((s.selected, s.space().active()), (0, tab));
    assert!(s.page().visible(drawer) && !s.page().zoom);
    assert_eq!(s.page().focus, drawer);
    assert!(s.reveal(main));
    assert_eq!(s.page().focus, main);
}

#[test]
fn the_bottom_drawer_docks_under_the_canvas_beside_the_right_drawer() {
    let mut s = shell();
    let main = s.page().focus;
    assert_eq!(s.page().gap, GAP);
    run(&mut s, C::ToggleBottomDrawer);
    let bottom = s.page().focus;
    assert_eq!(s.page().slot(bottom), Some(Slot::Bottom));
    let height = 252.;
    let canvas = PaneRect::new(0., 0., 1200., 900. - height - GAP);
    let near = |a: PaneRect, b: PaneRect| {
        [
            (a.x, b.x),
            (a.y, b.y),
            (a.width, b.width),
            (a.height, b.height),
        ]
        .iter()
        .all(|(p, q)| (p - q).abs() < 1e-9)
    };
    assert!(near(split_view::canvas(s.page(), size()), canvas));
    let docked = split_view::frame(s.page(), bottom, size()).unwrap();
    assert!(near(
        docked,
        PaneRect::new(0., canvas.max_y() + GAP, 1200., height)
    ));
    assert!(near(
        split_view::frame(s.page(), main, size()).unwrap(),
        canvas
    ));

    run(&mut s, C::ToggleRightDrawer);
    let right = s.page().focus;
    let drawer = 1200. * 0.30;
    let width = 1200. - drawer - GAP;
    assert_eq!(
        split_view::frame(s.page(), right, size()),
        Some(PaneRect::new(width + GAP, 0., drawer, 900.))
    );
    let under = split_view::frame(s.page(), bottom, size()).unwrap();
    assert!(near(
        under,
        PaneRect::new(0., canvas.max_y() + GAP, width, height)
    ));

    run(&mut s, C::ToggleBottomDrawer);
    assert_eq!(split_view::canvas(s.page(), size()).height, 900.);
}

#[test]
fn dragging_the_bottom_drawer_edge_resizes_it_within_the_tab() {
    let mut s = shell();
    run(&mut s, C::ToggleBottomDrawer);
    let bottom = s.page().focus;
    let height = |s: &Shell| split_view::frame(s.page(), bottom, size()).unwrap().height;
    s.page_mut().resize_bottom(-90., 900.);
    assert!((height(&s) - (252. + 90.)).abs() < 1e-9);
    s.page_mut().resize_bottom(180., 900.);
    assert!((height(&s) - (342. - 180.)).abs() < 1e-9);
    s.page_mut().resize_bottom(-5000., 900.);
    assert_eq!(s.page().bottom_ratio, 0.9);
    let room = 900. - GAP - PaneFloor::HEIGHT;
    assert_eq!(height(&s), room);
    s.page_mut().resize_bottom(5000., 900.);
    assert_eq!(height(&s), PaneFloor::HEIGHT.max(90.));
    s.page_mut().resize_bottom(10., 0.);
    assert_eq!(s.page().bottom_ratio, 0.1);
}

#[test]
fn the_right_drawer_opens_to_the_configured_fraction_and_resizes_from_its_left_edge() {
    let mut s = shell();
    let mut config = s.config.clone();
    config.right_drawer_fraction = 0.4;
    s.configure(config, ThemeFile::zen_ink());
    run(&mut s, C::ToggleRightDrawer);
    let right = s.page().focus;
    let width = |s: &Shell| split_view::frame(s.page(), right, size()).unwrap().width;
    assert_eq!(width(&s), 480.);
    assert_eq!(
        split_view::canvas(s.page(), size()).width,
        1200. - 480. - GAP
    );
    s.page_mut().resize_right(-120., 1200.);
    assert!((width(&s) - 600.).abs() < 1e-9);
    s.page_mut().resize_right(240., 1200.);
    assert!((width(&s) - 360.).abs() < 1e-9);
    s.page_mut().resize_right(-5000., 1200.);
    assert_eq!(s.page().right_ratio, Some(0.9));
    assert_eq!(width(&s), 1200. - GAP - PaneFloor::WIDTH);
    s.page_mut().resize_right(5000., 1200.);
    assert_eq!(s.page().right_ratio, Some(0.1));
    assert_eq!(width(&s), PaneFloor::WIDTH);
    s.page_mut().resize_right(10., 0.);
    assert_eq!(s.page().right_ratio, Some(0.1));

    let mut config = s.config.clone();
    config.right_drawer_fraction = 0.5;
    s.configure(config, ThemeFile::zen_ink());
    run(&mut s, C::ToggleRightDrawer);
    run(&mut s, C::ToggleRightDrawer);
    assert_eq!(s.page().right_ratio, Some(0.1));
    run(&mut s, C::NewTab);
    run(&mut s, C::ToggleRightDrawer);
    assert_eq!(s.page().right_ratio, Some(0.5));

    let saved = s.snapshot();
    let mut restored = Shell::load(saved, "/work".into());
    let mut config = restored.config.clone();
    config.right_drawer_fraction = 0.6;
    restored.configure(config, ThemeFile::zen_ink());
    assert_eq!(restored.page().right_ratio, None);
    restored.size_new_drawers();
    let sized = restored.spaces[0]
        .pages
        .values()
        .map(|page| page.right_ratio);
    assert_eq!(sized.collect::<Vec<_>>(), [Some(0.6), Some(0.6)]);
}

#[test]
fn a_press_beside_scratch_hides_it_and_keeps_its_terminal() {
    let mut s = shell();
    let main = s.page().focus;
    let inside = (600., 450.);
    assert!(!split_view::dismisses_scratch(s.page(), 10., 10., size()));
    s.dispatch(Action::ToggleFloat(SCRATCH_FLOAT_ID.into()), rect());
    let scratch = s.page().focus;
    let card = split_view::frame(s.page(), scratch, size()).unwrap();
    assert!(card.x >= 32. && card.y >= 32.);
    assert!(card.max_x() <= 1200. - 32. && card.max_y() <= 900. - 32.);
    assert!(!split_view::dismisses_scratch(
        s.page(),
        inside.0,
        inside.1,
        size()
    ));
    for (x, y) in [(10., 10.), (card.x - 1., 450.), (600., card.max_y() + 1.)] {
        assert!(split_view::dismisses_scratch(s.page(), x, y, size()))
    }
    s.dispatch(Action::ToggleFloat(SCRATCH_FLOAT_ID.into()), rect());
    assert!(!s.page().visible(scratch));
    assert_eq!(s.page().focus, main);
    assert!(s.page().terminals.contains_key(&scratch));
    assert!(!split_view::dismisses_scratch(s.page(), 10., 10., size()));
    let small = PaneSize {
        width: 300.,
        height: 200.,
    };
    s.dispatch(Action::ToggleFloat(SCRATCH_FLOAT_ID.into()), rect());
    let floor = split_view::frame(s.page(), scratch, small).unwrap();
    assert_eq!(
        (floor.width, floor.height),
        (PaneFloor::WIDTH, PaneFloor::HEIGHT)
    );
}

#[test]
fn the_chrome_takes_the_themes_accent_unless_the_config_names_one() {
    let ink = ThemeFile::zen_ink();
    let mint = ChromeTheme::derive(&ink, ink.accent).accent;
    assert_eq!(mint.hex(), "#6ee6b8");
    let mut s = shell();
    assert_eq!(s.theme.accent, mint);
    s.configure(GeneralConfig::defaults(Platform::Linux), ink.clone());
    assert_eq!(s.theme.accent, mint);
    assert_eq!(s.theme.accent_slot, AccentSlot::Green);
    let config = GeneralConfig {
        accent_color: Some(AccentSlot::Magenta),
        ..GeneralConfig::defaults(Platform::Linux)
    };
    s.configure(config, ink.clone());
    assert_eq!(s.theme.accent_slot, AccentSlot::Magenta);
    let paper = ThemeFile::zen_paper();
    s.configure(GeneralConfig::defaults(Platform::Linux), paper.clone());
    assert_eq!(s.theme.accent, ChromeTheme::derive(&paper, None).accent);
}

fn air() -> Machine {
    Machine {
        id: "core-air".into(),
        name: "air".into(),
    }
}

fn mac_workspace() -> serde_json::Value {
    serde_json::json!({"key": "00000000-0000-0000-0000-0000000000A1", "folder": "/Users/d/web", "configured": true,
        "pinnedName": "Home Page",
        "worktree": {"parentTitle": "web", "parentFolder": "/Users/d/web", "name": "film"},
        "tabs": [
            {"key": "00000000-0000-0000-0000-0000000000B1", "name": "showcase", "recipe": {"tab": 2},
             "drawers": {"bottom": {"terminal": "air/t9", "cwd": "/Users/d"}},
             "panes": {"split": {"axis": "vertical", "ratio": 0.5,
                "a": {"leaf": {"terminal": "air/t1", "cwd": "/Users/d/web"}},
                "b": {"leaf": {"page": {"url": "http://127.0.0.1:3010/", "token": 7, "sessionState": "AAEC"}}}}},
             "floats": [{"pane": {"terminal": "air/t146z", "record": {"name": "film-dev", "outlivesParent": false}}},
                        {"pane": {"page": {"url": "file:///tmp/notes.md", "token": 8}}}]},
            {"key": "00000000-0000-0000-0000-0000000000B2", "drawers": {}, "floats": [],
             "panes": {"leaf": {"terminal": "air/t2"}}}]})
}

fn workspace(value: serde_json::Value) -> Workspace {
    serde_json::from_value(value).unwrap()
}

fn page_pane(s: &Shell, token: i64) -> i64 {
    let mut pages = s.spaces.iter().flat_map(|space| space.pages.values());
    pages
        .find_map(|page| {
            let mut terminals = page.terminals.iter();
            terminals.find_map(|(&id, t)| {
                (t.page.as_ref().and_then(|p| p.token) == Some(token)).then_some(id)
            })
        })
        .unwrap()
}

#[test]
fn a_machines_workspaces_show_beside_this_servers_and_come_back_whole() {
    let mut s = shell();
    let own = s.page().focus;
    let shown = workspace(mac_workspace());
    let change = s.reconcile(Some(air()), vec![shown.clone()]);
    assert_eq!(change, Reconciled::default());
    assert_eq!(s.spaces.len(), 2);
    assert_eq!(s.selected, 0);
    assert_eq!(
        (s.spaces[0].machine.clone(), s.spaces[1].machine.clone()),
        (None, Some(air()))
    );
    assert_eq!(s.workspaces_of(Some("core-air")), [shown]);
    assert_eq!(s.workspaces_of(None).len(), 1);
    assert_eq!(s.machine_of(s.pane_at("air/t1").unwrap()), Some(&air()));
    assert_eq!(s.machine_of(own), None);
    assert_eq!(s.workspaces_of(Some("core-desk")), []);
}

#[test]
fn another_writers_change_keeps_the_pane_of_every_terminal_it_kept() {
    let mut s = shell();
    let own = (s.space().active(), s.page().focus);
    s.reconcile(Some(air()), vec![workspace(mac_workspace())]);
    let first_tab = s.spaces[1].tabs.order()[0];
    let before = ["air/t1", "air/t9", "air/t2"].map(|address| s.pane_at(address).unwrap());
    let page = page_pane(&s, 7);
    s.spaces[1].pages.get_mut(&first_tab).unwrap().shown[0] = true;
    let mut edited = mac_workspace();
    edited["pinnedName"] = "Film".into();
    edited["tabs"][0]["name"] = "renamed on the Mac".into();
    edited["tabs"][0]["panes"]["split"]["a"] = serde_json::json!({"split": {"axis": "horizontal", "ratio": 0.5,
        "a": {"leaf": {"terminal": "air/t1", "cwd": "/Users/d/web"}}, "b": {"leaf": {"terminal": "air/t3"}}}});
    edited["tabs"][1] = serde_json::json!({"key": "00000000-0000-0000-0000-0000000000B3", "drawers": {},
        "floats": [], "panes": {"leaf": {"terminal": "air/t4"}}});
    let change = s.reconcile(Some(air()), vec![workspace(edited.clone())]);
    assert_eq!(change.released, [before[2]]);
    assert!(change.displaced.is_empty());
    assert_eq!(s.pane_at("air/t1"), Some(before[0]));
    assert_eq!(s.pane_at("air/t9"), Some(before[1]));
    assert_eq!(page_pane(&s, 7), page);
    assert_eq!(s.pane_at("air/t2"), None);
    assert!(s.pane_at("air/t3").is_some() && s.pane_at("air/t4").is_some());
    let theirs = &s.spaces[1];
    assert_eq!(theirs.tabs.order()[0], first_tab);
    assert_eq!(theirs.tabs.order().len(), 2);
    assert!(theirs.pages[&first_tab].shown[0]);
    assert_eq!(theirs.workspace.pinned_name.as_deref(), Some("Film"));
    assert_eq!(
        s.workspaces_of(Some("core-air")),
        [workspace(edited.clone())]
    );
    assert_eq!((s.spaces[0].active(), s.spaces[0].pages[&own.0].focus), own);
    assert_eq!(
        s.reconcile(Some(air()), vec![workspace(edited)]),
        Reconciled::default()
    );
    assert_eq!(s.pane_at("air/t1"), Some(before[0]));
}

#[test]
fn a_shell_that_is_still_starting_keeps_its_pane_through_another_writers_change() {
    let mut s = shell();
    s.reconcile(Some(air()), vec![workspace(mac_workspace())]);
    s.selected = 1;
    s.spaces[1].tabs.select_index(1);
    run(&mut s, C::SplitVertical);
    let starting = s.page().focus;
    assert_eq!(s.page().terminals[&starting].terminal, None);
    let mut merged = serde_json::to_value(&s.workspaces_of(Some("core-air"))[0]).unwrap();
    merged["tabs"][0]["name"] = "renamed on the Mac".into();
    let change = s.reconcile(Some(air()), vec![workspace(merged)]);
    assert_eq!(change, Reconciled::default());
    assert!(s.page().terminals.contains_key(&starting));
    assert_eq!(s.selected, 1);
}

#[test]
fn a_machines_workspaces_keep_their_section_in_the_order_it_gives() {
    let mut s = shell();
    let mut second = mac_workspace();
    second["key"] = "00000000-0000-0000-0000-0000000000A2".into();
    second["tabs"] = serde_json::json!([{"key": "00000000-0000-0000-0000-0000000000B9", "drawers": {},
        "floats": [], "panes": {"leaf": {"terminal": "air/t50"}}}]);
    s.reconcile(Some(air()), vec![workspace(mac_workspace())]);
    run(&mut s, C::NewWorkspace);
    s.reconcile(
        Some(air()),
        vec![workspace(mac_workspace()), workspace(second.clone())],
    );
    let owners = |s: &Shell| -> Vec<bool> {
        let order = s.in_order().into_iter();
        order.map(|at| s.spaces[at].machine.is_some()).collect()
    };
    assert_eq!(owners(&s), [false, false, true, true]);
    assert_eq!(s.selected, s.in_order()[1]);
    let first = s.pane_at("air/t1");
    let change = s.reconcile(
        Some(air()),
        vec![workspace(second), workspace(mac_workspace())],
    );
    assert_eq!(change, Reconciled::default());
    assert_eq!(owners(&s), [false, false, true, true]);
    let third = &s.spaces[s.in_order()[2]];
    assert_eq!(third.workspace.folder, "/Users/d/web");
    assert_eq!(
        s.pane_at("air/t50").map(|pane| third
            .pages
            .values()
            .any(|p| p.terminals.contains_key(&pane))),
        Some(true)
    );
    assert_eq!(s.pane_at("air/t1"), first);
    assert_eq!(s.selected, s.in_order()[1]);
}

#[test]
fn a_machine_that_goes_away_takes_only_its_own_workspaces() {
    let mut s = shell();
    let own = s.page().focus;
    s.reconcile(Some(air()), vec![workspace(mac_workspace())]);
    s.selected = 1;
    let mut theirs: Vec<i64> = s.spaces[1]
        .pages
        .values()
        .flat_map(|p| p.terminals.keys().copied())
        .collect();
    let mut released = s.forget("core-air").released;
    theirs.sort();
    released.sort();
    assert_eq!(released, theirs);
    assert_eq!(s.spaces.len(), 1);
    assert_eq!(s.selected, 0);
    assert_eq!(s.page().focus, own);
    assert_eq!(s.forget("core-air"), Reconciled::default());
    s.reconcile(Some(air()), vec![workspace(mac_workspace())]);
    assert_eq!(s.reconcile(None, vec![]).released, [own]);
    assert_eq!(s.spaces.len(), 1);
    s.forget("core-air");
    assert_eq!(s.spaces.len(), 1);
    assert_eq!(s.space().machine, None);
    assert_eq!(s.space().workspace.folder, "/work");
}

#[test]
fn a_workspace_this_server_starts_to_hold_leaves_the_machine_that_showed_it() {
    let mut s = shell();
    s.reconcile(Some(air()), vec![workspace(mac_workspace())]);
    let theirs = s.pane_at("air/t1").unwrap();
    let mut own = s.workspaces_of(None);
    own.push(workspace(mac_workspace()));
    let change = s.reconcile(None, own);
    assert_eq!(change.displaced, [Some("core-air".to_string())]);
    assert!(change.released.contains(&theirs));
    assert_eq!(s.spaces.len(), 2);
    assert!(s.spaces.iter().all(|space| space.machine.is_none()));
    assert_eq!(s.workspaces_of(Some("core-air")), []);
}

#[test]
fn chrome_icons_are_bundled_lucide_strokes_and_no_system_icon_is_named() {
    let root = std::path::Path::new(env!("CARGO_MANIFEST_DIR"));
    let manifest = fs::read_to_string(root.join("icons.gresource.xml")).unwrap();
    let bundled: Vec<&str> = manifest
        .split("<file preprocess=\"xml-stripblanks\">")
        .skip(1)
        .map(|rest| rest.split_once("</file>").unwrap().0)
        .collect();
    let mut on_disk: Vec<String> = fs::read_dir(root.join("icons"))
        .unwrap()
        .map(|e| e.unwrap().file_name().into_string().unwrap())
        .collect();
    on_disk.sort();
    assert_eq!(
        bundled, on_disk,
        "every icon file is bundled, and only those"
    );
    for name in &bundled {
        let svg = fs::read_to_string(root.join("icons").join(name)).unwrap();
        for attr in [
            "viewBox=\"0 0 24 24\"",
            "fill=\"none\"",
            "stroke=\"currentColor\"",
            "stroke-width=\"1.75\"",
            "stroke-linecap=\"round\"",
            "stroke-linejoin=\"round\"",
        ] {
            assert!(svg.contains(attr), "{name} lacks {attr}");
        }
    }
    let quoted = concat!("-sym", "bolic\"");
    let mut named = Vec::new();
    let folders = ["src/chrome", "src/features"].map(|folder| root.join(folder));
    for path in folders.iter().flat_map(|folder| sources(folder)) {
        let source = fs::read_to_string(path).unwrap();
        for (at, _) in source.match_indices(quoted) {
            let start = source[..at].rfind('"').unwrap() + 1;
            named.push(source[start..at + quoted.len() - 1].to_string());
        }
    }
    assert!(named.len() >= bundled.len(), "{named:?}");
    for icon in named {
        assert!(
            bundled.contains(&format!("{icon}.svg").as_str()),
            "{icon} is not a bundled zen icon"
        );
    }
}

fn agent_tab() -> Workspace {
    workspace(
        serde_json::json!({"key": "00000000-0000-0000-0000-0000000000C1", "folder": "/work", "configured": true,
        "tabs": [{"key": "00000000-0000-0000-0000-0000000000D1", "drawers": {},
            "panes": {"leaf": {"terminal": "t1", "cwd": "/work"}},
            "floats": [{"pane": {"terminal": "t2", "cwd": "/work", "record": {"name": "dev", "parent": 1,
                            "outlivesParent": false}}},
                       {"pane": {"page": {"url": "file:///tmp/notes.md", "token": 8}}}]}]}),
    )
}

fn agent_shell() -> (Shell, i64, i64) {
    let shown = agent_tab();
    let mut s = Shell::load(
        LayoutDocument {
            workspaces: vec![shown],
            core: None,
        },
        "/work".into(),
    );
    let (agent, float) = (s.pane_at("t1").unwrap(), s.pane_at("t2").unwrap());
    let page = s.page_mut();
    page.terminals.get_mut(&agent).unwrap().pane = Some(1);
    page.terminals.get_mut(&float).unwrap().pane = Some(2);
    (s, agent, float)
}

#[test]
fn the_toolbar_toggles_take_the_active_fill_as_the_macs_dock_decides() {
    let (mut s, agent, float) = agent_shell();
    let lit = |s: &Shell| Slot::ALL.map(|slot| s.page().toggled(slot));
    assert_eq!(lit(&s), [false, false, false]);
    for slot in [Slot::Bottom, Slot::Right] {
        s.dispatch(slot.toggle_action(), rect());
    }
    assert_eq!(lit(&s), [true, true, false]);
    run(&mut s, C::ToggleFocusMode);
    assert_eq!(lit(&s), [false, true, false]);
    run(&mut s, C::ToggleFocusMode);
    s.page_mut().focus(agent);
    run(&mut s, C::ToggleFocusMode);
    assert_eq!(lit(&s), [false, false, false]);
    run(&mut s, C::ToggleFocusMode);
    s.dispatch(Slot::Scratch.toggle_action(), rect());
    assert_eq!(lit(&s), [false, false, true]);
    s.page_mut().show(float);
    assert_eq!(lit(&s), [false, false, false]);
    run(&mut s, C::ClosePane);
    assert_eq!(lit(&s), [true, true, false]);
}

#[test]
fn header_tooltips_use_the_macs_words_and_name_the_shortcut_that_does_the_same() {
    let (mut s, agent, float) = agent_shell();
    for slot in Slot::ALL {
        s.dispatch(slot.toggle_action(), rect());
    }
    let page = s.page();
    let [bottom, right, scratch] = Slot::ALL.map(|slot| page.panels[slot as usize].unwrap());
    let tips = |id| (hide_tip(page, id), close_tip(page, id));
    let close_pane = Some(Action::Command(C::ClosePane));
    for (id, slot) in [(bottom, Slot::Bottom), (right, Slot::Right)] {
        assert_eq!(
            tips(id),
            (
                ("Hide Drawer", Some(slot.toggle_action())),
                ("Close Pane", close_pane.clone())
            )
        );
    }
    assert_eq!(
        tips(scratch),
        (
            ("Hide Scratch", Some(Slot::Scratch.toggle_action())),
            ("Close", None)
        )
    );
    assert_eq!(
        tips(float),
        (("Minimize", close_pane.clone()), ("Close", None))
    );
    assert_eq!(close_tip(page, agent), ("Close Pane", close_pane));
}

#[test]
fn a_float_loads_hidden_and_shares_the_float_slot_with_scratch() {
    let (mut s, agent, float) = agent_shell();
    let page = s.page();
    assert!(page.is_float(float) && !page.visible(float));
    assert_eq!(page.tree.leaf_ids(), [agent]);
    assert_eq!(page.float_panes().collect::<Vec<_>>(), [float]);
    let written = |tabs: &[zenterm_core::layout::Tab]| serde_json::to_value(tabs).unwrap();
    assert_eq!(
        written(&s.workspaces_of(None)[0].tabs),
        written(&agent_tab().tabs)
    );
    s.page_mut().show(float);
    assert_eq!((s.page().floating, s.page().focus), (Some(float), float));
    assert!(s.page().visible(float));
    s.dispatch(Action::ToggleFloat(SCRATCH_FLOAT_ID.into()), rect());
    let scratch = s.page().panels[Slot::Scratch as usize].unwrap();
    assert_eq!(s.page().floating, Some(scratch));
    assert!(!s.page().visible(float) && s.page().terminals.contains_key(&float));
    s.page_mut().show(float);
    run(&mut s, C::ClosePane);
    assert_eq!(s.page().floating, None);
    assert!(s.page().is_float(float) && s.page().terminals.contains_key(&float));
    let floats = |w: &Workspace| serde_json::to_value(&w.tabs[0].floats).unwrap();
    assert_eq!(floats(&s.workspaces_of(None)[0]), floats(&agent_tab()));
}

#[test]
fn a_docked_float_tiles_at_the_layouts_end_and_outlives_its_parent() {
    let (mut s, agent, float) = agent_shell();
    let place = s.place_of(float).unwrap();
    s.page_mut().zoom = true;
    assert_eq!(
        s.dock(place, float, rect(), true),
        Err(crate::features::panes::floats::DockRefusal::FocusMode)
    );
    s.page_mut().zoom = false;
    assert_eq!(s.dock(place, float, rect(), true), Ok(()));
    let page = s.page();
    assert_eq!(page.tree.leaf_ids(), [agent, float]);
    assert_eq!(page.focus, float);
    assert!(!page.is_float(float));
    let record = page.terminals[&float].record.as_ref().unwrap();
    assert!(record.outlives_parent && record.parent == Some(1));
    assert_eq!(
        s.dock(place, float, rect(), true),
        Err(crate::features::panes::floats::DockRefusal::NotFloat)
    );
    assert_eq!(s.workspaces_of(None)[0].tabs[0].floats.len(), 1);
}

#[test]
fn a_float_closes_once_no_agent_runs_at_or_above_its_parent() {
    let (mut s, agent, float) = agent_shell();
    assert!(
        s.floats_without_agents(
            Ending::Agent(&(None, 1)),
            |pane| pane == agent,
            &keyed(&s, |_| None),
            |_| None
        )
        .is_empty()
    );
    assert_eq!(
        s.floats_without_agents(
            Ending::Agent(&(None, 1)),
            |_| false,
            &keyed(&s, |_| None),
            |_| None
        ),
        [float]
    );
    let elsewhere = std::collections::HashSet::from([(None, 9)]);
    assert!(
        s.floats_without_agents(
            Ending::Closed(&elsewhere),
            |_| false,
            &keyed(&s, |_| None),
            |_| None
        )
        .is_empty()
    );
    let parent = std::collections::HashSet::from([(None, 1)]);
    assert_eq!(
        s.floats_without_agents(
            Ending::Closed(&parent),
            |_| false,
            &keyed(&s, |_| None),
            |_| None
        ),
        [float]
    );
    s.close_floats(&[float]);
    assert!(!s.page().terminals.contains_key(&float));
    assert_eq!(s.workspaces_of(None)[0].tabs[0].floats.len(), 1);
}

#[test]
fn a_float_keeps_an_agent_that_cleared_its_status_and_closes_once_it_exits() {
    let (mut s, agent, float) = agent_shell();
    let mut live = crate::features::agents::lineage::LiveAgents::default();
    live.reported(agent);
    let unrelated = std::collections::HashSet::from([(None, 9)]);
    assert!(
        s.floats_without_agents(
            Ending::Closed(&unrelated),
            |pane| live.runs(pane),
            &keyed(&s, |_| None),
            |_| None
        )
        .is_empty()
    );
    assert!(live.exited(agent) && !live.exited(agent));
    let gone = s.floats_without_agents(
        Ending::Agent(&(None, 1)),
        |pane| live.runs(pane),
        &keyed(&s, |_| None),
        |_| None,
    );
    assert_eq!(gone, [float]);
    s.close_floats(&gone);
    assert!(!s.page().terminals.contains_key(&float));
}

#[test]
fn a_tab_that_never_showed_finds_its_floats_parent_by_the_labels_of_their_terminals() {
    let s = Shell::load(
        LayoutDocument {
            workspaces: vec![agent_tab()],
            core: None,
        },
        "/work".into(),
    );
    let (agent, float) = (s.pane_at("t1").unwrap(), s.pane_at("t2").unwrap());
    let ended = Ending::Agent(&(None, 1));
    assert!(
        s.floats_without_agents(ended, |_| false, &keyed(&s, |_| None), |_| None)
            .is_empty()
    );
    let labels = labeled(&[("t1", 1), ("t2", 2)]);
    assert_eq!(keyed(&s, &labels).get(agent), Some(&(None, 1)));
    assert_eq!(
        s.floats_without_agents(ended, |_| false, &keyed(&s, &labels), |_| None),
        [float]
    );
}

fn keyed(s: &Shell, label: impl Fn(&str) -> Option<i64>) -> LineageKeys {
    let mut keys = LineageKeys::default();
    keys.refresh(s, label);
    keys
}

fn labeled(pairs: &[(&str, i64)]) -> impl Fn(&str) -> Option<i64> {
    let labels: std::collections::HashMap<String, i64> = pairs
        .iter()
        .map(|(address, label)| (address.to_string(), *label))
        .collect();
    move |address| labels.get(address).copied()
}

fn shared_label_shell() -> (Shell, i64, i64, i64) {
    let mac = workspace(
        serde_json::json!({"key": "00000000-0000-0000-0000-0000000000C2", "folder": "/mac",
        "configured": false, "tabs": [{"key": "00000000-0000-0000-0000-0000000000D2", "drawers": {}, "floats": [],
            "panes": {"leaf": {"terminal": "t9", "cwd": "/mac"}}}]}),
    );
    let s = Shell::load(
        LayoutDocument {
            workspaces: vec![agent_tab(), mac],
            core: None,
        },
        "/work".into(),
    );
    let (agent, float, mac) = (
        s.pane_at("t1").unwrap(),
        s.pane_at("t2").unwrap(),
        s.pane_at("t9").unwrap(),
    );
    (s, agent, float, mac)
}

fn set_token(s: &mut Shell, pane: i64, token: i64) {
    let pages = s
        .spaces
        .iter_mut()
        .flat_map(|space| space.pages.values_mut());
    for page in pages {
        if let Some(terminal) = page.terminals.get_mut(&pane) {
            terminal.pane = Some(token)
        }
    }
}

#[test]
fn after_a_restart_a_mac_pane_mounting_first_on_the_same_label_never_closes_the_float_of_the_agent_still_running()
 {
    let (mut s, agent, float, mac) = shared_label_shell();
    let labels = labeled(&[("t1", 1), ("t2", 2), ("t9", 1)]);
    set_token(&mut s, mac, 1);
    set_token(&mut s, agent, 5);
    let keys = keyed(&s, &labels);
    assert_eq!(keys.get(agent), keys.get(mac));
    let ended = Ending::Agent(&(None, 1));
    assert!(
        s.floats_without_agents(ended, |pane| pane == agent, &keyed(&s, &labels), |_| None)
            .is_empty()
    );
    let mut keys = keys;
    s.spaces.retain(|space| space.workspace.folder != "/mac");
    assert!(keys.settle(&s, &labels).is_empty());
    assert_eq!(
        s.floats_without_agents(ended, |_| false, &keyed(&s, &labels), |_| None),
        [float]
    );
}

#[test]
fn a_float_stays_while_either_pane_on_its_parents_key_runs_an_agent_and_while_their_parents_disagree()
 {
    let (mut s, agent, float, mac) = shared_label_shell();
    let nested = s.ids.next();
    let record = zenterm_core::layout::Record {
        name: None,
        parent: Some(2),
        outlives_parent: false,
    };
    let helper = zenterm_core::layout::Terminal {
        record: Some(record),
        pane: Some(3),
        ..super::state::terminal("/work")
    };
    s.page_mut().add_float(nested, helper);
    let shared = labeled(&[("t1", 1), ("t2", 2), ("t9", 1)]);
    let ended = Ending::Agent(&(None, 1));
    assert!(
        s.floats_without_agents(ended, |pane| pane == mac, &keyed(&s, &shared), |_| None)
            .is_empty()
    );
    assert_eq!(
        s.floats_without_agents(ended, |_| false, &keyed(&s, &shared), |_| None)
            .len(),
        2
    );
    let disagreeing = labeled(&[("t1", 1), ("t2", 2), ("t9", 2)]);
    let below = Ending::Agent(&(None, 2));
    let gone = s.floats_without_agents(
        below,
        |pane| pane == agent,
        &keyed(&s, &disagreeing),
        |_| None,
    );
    assert!(gone.is_empty(), "{gone:?} under {float}");
}

fn peer_tab(machine: &str) -> Workspace {
    workspace(
        serde_json::json!({"key": "00000000-0000-0000-0000-0000000000E1", "folder": "/peer",
        "configured": true, "tabs": [{"key": "00000000-0000-0000-0000-0000000000F1", "drawers": {},
            "panes": {"leaf": {"terminal": format!("{machine}/t1"), "cwd": "/peer"}},
            "floats": [{"pane": {"terminal": format!("{machine}/t2"), "cwd": "/peer",
                "record": {"name": "dev", "parent": 1, "outlivesParent": false}}}]}]}),
    )
}

fn server_says(
    reports: &mut super::terminals::TerminalReports,
    seen: &mut u64,
    event: serde_json::Value,
) {
    let event = match event.get("terminals") {
        Some(_) => zenterm_server_client::ServerEvent::Snapshot(event),
        None => zenterm_server_client::ServerEvent::Event(serde_json::json!({"jsonrpc": "2.0",
            "method": "event", "params": event})),
    };
    reports.apply(super::terminals::read(&event, seen));
}

fn peer_agent_never_shown() -> (Shell, super::terminals::TerminalReports, u64, LineageKeys) {
    let mut s = shell();
    s.reconcile(Some(air()), vec![peer_tab("air")]);
    let mut reports = super::terminals::TerminalReports::default();
    let mut seen = 0;
    server_says(
        &mut reports,
        &mut seen,
        serde_json::json!({"seq": 1, "terminals": [
        {"address": "air/t1", "state": "live", "labels": {"zen.pane": "1"}},
        {"address": "air/t2", "state": "live", "labels": {"zen.pane": "2"}}]}),
    );
    let mut keys = LineageKeys::default();
    assert!(keys.settle(&s, |a| reports.label(a)).is_empty());
    (s, reports, seen, keys)
}

#[test]
fn a_machine_renamed_while_its_agents_tab_never_showed_closes_no_float_across_the_render_before_its_new_layout()
 {
    let (mut s, mut reports, mut seen, mut keys) = peer_agent_never_shown();
    for (seq, address) in [(2, "air/t1"), (3, "air/t2")] {
        let removed =
            serde_json::json!({"seq": seq, "terminal": address, "type": "removed", "data": {}});
        server_says(&mut reports, &mut seen, removed);
    }
    let closing = keys.settle(&s, |a| reports.label(a));
    assert!(closing.is_empty(), "{closing:?}");
    for (seq, address, label) in [(4, "book/t1", "1"), (5, "book/t2", "2")] {
        let created = serde_json::json!({"seq": seq, "terminal": address, "type": "created",
            "data": {"labels": {"zen.pane": label}}});
        server_says(&mut reports, &mut seen, created);
    }
    let book = Machine {
        id: "core-air".into(),
        name: "book".into(),
    };
    s.reconcile(Some(book), vec![peer_tab("book")]);
    let closing = keys.settle(&s, |a| reports.label(a));
    keys.refresh(&s, |a| reports.label(a));
    assert!(keys.uncarried(closing).is_empty());
    let float = s.pane_at("book/t2").unwrap();
    let ended = Ending::Agent(&(Some("core-air".into()), 1));
    assert_eq!(
        s.floats_without_agents(ended, |_| false, &keys, |_| None),
        [float]
    );
}

#[test]
fn a_closing_key_a_pane_carries_again_by_the_time_the_close_runs_closes_nothing() {
    let (mut s, mut reports, mut seen, mut keys) = peer_agent_never_shown();
    s.reconcile(Some(air()), vec![]);
    let closing = keys.settle(&s, |a| reports.label(a));
    assert!(closing.contains(&(Some("core-air".into()), 1)));
    s.reconcile(Some(air()), vec![peer_tab("book")]);
    let created = serde_json::json!({"seq": 9, "terminal": "book/t1", "type": "created",
        "data": {"labels": {"zen.pane": "1"}}});
    server_says(&mut reports, &mut seen, created);
    keys.refresh(&s, |a| reports.label(a));
    assert!(
        !keys
            .uncarried(closing)
            .contains(&(Some("core-air".into()), 1))
    );
}

#[test]
fn a_snapshot_that_leaves_out_a_machines_terminals_while_its_panes_show_closes_no_float_and_an_exit_then_finds_it()
 {
    let (s, mut reports, mut seen, mut keys) = peer_agent_never_shown();
    server_says(
        &mut reports,
        &mut seen,
        serde_json::json!({"seq": 7, "terminals": []}),
    );
    assert_eq!(reports.label("air/t1"), None);
    assert!(keys.settle(&s, |a| reports.label(a)).is_empty());
    let (agent, float) = (s.pane_at("air/t1").unwrap(), s.pane_at("air/t2").unwrap());
    let ended = keys.get(agent).cloned().unwrap();
    assert_eq!(ended, (Some("core-air".into()), 1));
    assert_eq!(
        s.floats_without_agents(Ending::Agent(&ended), |_| false, &keys, |_| None),
        [float]
    );
}

#[test]
fn a_display_name_set_or_cleared_on_a_floats_machine_closes_no_float_and_an_exit_still_finds_it() {
    let (mut s, reports, _, mut keys) = peer_agent_never_shown();
    let (agent, float) = (s.pane_at("air/t1").unwrap(), s.pane_at("air/t2").unwrap());
    let before = (keys.get(agent).cloned(), keys.get(float).cloned());
    for name in ["Air", ""] {
        s.appearances.set_name(Some("core-air"), name);
        s.appearances.set_name(None, name);
        assert!(keys.settle(&s, |a| reports.label(a)).is_empty());
        assert_eq!((keys.get(agent).cloned(), keys.get(float).cloned()), before);
        let pages = s.spaces.iter().flat_map(|space| space.pages.values());
        assert!(pages.filter(|page| page.is_float(float)).count() == 1);
    }
    s.appearances.set_name(Some("core-air"), "Air");
    let ended = keys.get(agent).cloned().unwrap();
    assert_eq!(ended, (Some("core-air".into()), 1));
    assert_eq!(
        s.floats_without_agents(Ending::Agent(&ended), |_| false, &keys, |_| None),
        [float]
    );
}

#[test]
fn a_write_or_an_editors_rename_over_the_config_saves_it() {
    use gtk4::gio::FileMonitorEvent as E;
    let paths = XdgPaths::resolve(|_| None, std::path::Path::new("/home/ada"), 1);
    let config = paths.config_file();
    let swap = paths.config.join(".config.swp");
    let saves = |event, file: &std::path::Path, other: Option<&std::path::Path>| {
        super::store::saves_config(&paths, event, file, other)
    };
    assert!(saves(E::ChangesDoneHint, &config, None));
    assert!(saves(E::MovedIn, &config, None));
    assert!(saves(E::Renamed, &swap, Some(&config)));
    assert!(!saves(E::Created, &config, None));
    assert!(!saves(E::Deleted, &config, None));
    assert!(!saves(E::MovedOut, &config, None));
    assert!(!saves(
        E::Renamed,
        &config,
        Some(&config.with_extension("bak"))
    ));
    assert!(!saves(E::Changed, &config, None));
    assert!(!saves(E::ChangesDoneHint, &swap, None));
    assert!(!saves(
        E::Renamed,
        &config.with_extension("bak"),
        Some(&swap)
    ));
}

#[test]
fn a_saved_icon_style_reaches_the_shell() {
    let mut s = shell();
    let dir = gtk4::glib::mkdtemp(std::env::temp_dir().join("zen-config-XXXXXX")).unwrap();
    let paths = XdgPaths::resolve(|_| None, &dir, 1);
    fs::create_dir_all(&paths.config).unwrap();
    fs::write(paths.config_file(), "icon-style = neutral\n").unwrap();
    let (cfg, theme, _) = settings(&paths).unwrap();
    s.configure(cfg, theme);
    assert_eq!(
        s.config.icon_style,
        zenterm_core::config::IconStyle::Neutral
    );
    fs::remove_dir_all(&dir).unwrap();
}

fn unrecorded_float() -> (Shell, super::terminals::TerminalReports, u64, i64) {
    let s = Shell::load(
        LayoutDocument {
            workspaces: vec![workspace(
                serde_json::json!({"key": "00000000-0000-0000-0000-0000000000C1", "folder": "/work",
                "configured": true, "tabs": [{"key": "00000000-0000-0000-0000-0000000000D1", "drawers": {},
                    "panes": {"leaf": {"terminal": "t1", "cwd": "/work"}},
                    "floats": [{"pane": {"terminal": "t2", "cwd": "/work"}}]}]}),
            )],
            core: None,
        },
        "/work".into(),
    );
    let mut reports = super::terminals::TerminalReports::default();
    let mut seen = 0;
    server_says(
        &mut reports,
        &mut seen,
        serde_json::json!({"seq": 1, "terminals": [
        {"address": "t1", "state": "live", "labels": {"zen.pane": "13594"}},
        {"address": "t2", "state": "live", "labels": {"zen.pane": "13695", "zen.parent": "t1"}}]}),
    );
    let float = s.pane_at("t2").unwrap();
    (s, reports, seen, float)
}

#[test]
fn a_float_whose_layout_has_no_record_closes_when_the_agent_its_parent_label_names_ends() {
    let (s, reports, _, float) = unrecorded_float();
    assert_eq!(s.page().terminals[&float].record, None);
    let keys = keyed(&s, |a| reports.label(a));
    let ended = Ending::Agent(&(None, 13594));
    let parents = |a: &str| reports.parent_label(a);
    assert_eq!(
        s.floats_without_agents(ended, |_| false, &keys, parents),
        [float]
    );
    let closed = std::collections::HashSet::from([(None, 13594)]);
    assert_eq!(
        s.floats_without_agents(Ending::Closed(&closed), |_| false, &keys, parents),
        [float]
    );
}

#[test]
fn a_float_whose_parent_label_goes_missing_in_a_snapshot_stays_open() {
    let (s, mut reports, mut seen, _) = unrecorded_float();
    let mut keys = keyed(&s, |a| reports.label(a));
    server_says(
        &mut reports,
        &mut seen,
        serde_json::json!({"seq": 2, "terminals": []}),
    );
    assert!(keys.settle(&s, |a| reports.label(a)).is_empty());
    let parents = |a: &str| reports.parent_label(a);
    let ended = Ending::Agent(&(None, 13594));
    assert!(
        s.floats_without_agents(ended, |_| false, &keys, parents)
            .is_empty()
    );
}
