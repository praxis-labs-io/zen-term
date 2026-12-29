use super::{
    state::{Effect, GAP, Shell, Slot},
    store::{LayoutStore, LocalStore, settings},
};
use std::fs;
use zenterm_core::{
    commands::CommandId as C,
    config::TabBarPosition,
    keymap::{KeyAction as Action, KeyChord},
    layout::LayoutDocument,
    panes::{PaneFloor, PaneNode, PaneRect},
    theme::{TerminalTheme, ZEN_PAPER_SOURCE},
    xdg::XdgPaths,
};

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
        .lookup(&KeyChord::parse(key).unwrap())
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
    s.rename(false, "  build ");
    s.rename(true, "  core ");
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
    shortcut(&mut s, "alt+1");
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
    shortcut(&mut s, "ctrl+shift+alt+d");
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
        ("ctrl+shift+b", Slot::Left),
        ("ctrl+shift+\\", Slot::Right),
        ("ctrl+shift+`", Slot::Scratch),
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

#[test]
fn config_rebinds_base_keys_and_reloads_user_palette() {
    let mut s = shell();
    let dir = gtk4::glib::mkdtemp(std::env::temp_dir().join("zen-config-XXXXXX")).unwrap();
    let paths = XdgPaths::resolve(|_| None, &dir, 1);
    fs::create_dir_all(paths.config.join("themes")).unwrap();
    fs::write(paths.config.join("themes/custom.ghostty"), ZEN_PAPER_SOURCE).unwrap();
    fs::write(paths.config_file(),"theme = custom\npane-headers = false\ntab-bar-position = top\nkeybind = new_tab=ctrl+shift+1\nkeybind = close_tab=none\n").unwrap();
    let (cfg, theme) = settings(&paths).unwrap();
    s.configure(cfg, theme);
    assert_eq!(s.theme.background, TerminalTheme::zen_paper().background);
    assert_eq!(s.config.tab_bar_position, TabBarPosition::Top);
    assert!(!s.config.pane_headers);
    assert!(
        s.keymap
            .lookup(&KeyChord::parse("ctrl+shift+t").unwrap())
            .is_none()
    );
    assert!(
        s.keymap
            .lookup(&KeyChord::parse("ctrl+shift+alt+w").unwrap())
            .is_none()
    );
    shortcut(&mut s, "ctrl+shift+1");
    assert_eq!(s.space().tabs.order().len(), 2);
    assert_eq!(shortcut(&mut s, "ctrl+shift+,"), Effect::Reload);
    fs::remove_file(paths.config.join("themes/custom.ghostty")).unwrap();
    let (cfg, theme) = settings(&paths).unwrap();
    assert_eq!(cfg, s.config);
    assert_eq!(theme, TerminalTheme::zen_ink());
    fs::remove_dir_all(dir).unwrap();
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
        shortcut(&mut s, "ctrl+shift+n"),
        Effect::Window(C::NewWindow)
    );
    for action in [
        Action::SelectMachine(2),
        Action::ToggleFloat("tool".into()),
        Action::Command(C::ToggleSearch),
    ] {
        assert_eq!(s.dispatch(action.clone(), rect()), Effect::Host(action))
    }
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
    shortcut(&mut s, "ctrl+shift+`");
    run(&mut s, C::NewTab);
    let base = store.save(&empty, &s.snapshot()).unwrap();
    let mut other = Shell::load(store.load().unwrap(), "/work".into());
    assert_eq!(other.snapshot(), s.snapshot());
    other.rename(false, "remote");
    store.save(&base, &other.snapshot()).unwrap();
    s.rename(false, "local");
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
    use zenterm_core::commands::LinuxParity;
    for &cmd in C::ALL {
        let action = match cmd {
            C::SelectTab => Action::SelectTab(1),
            C::SelectWorkspace => Action::SelectWorkspace(1),
            _ => Action::Command(cmd),
        };
        let handled = !matches!(shell().dispatch(action, rect()), Effect::Host(_));
        assert_eq!(
            cmd.linux_parity() == LinuxParity::Shipped,
            handled && cmd != C::NewWindow,
            "{cmd:?}"
        );
    }
}
