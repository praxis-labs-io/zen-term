use super::{
    dnd::{BAR, BarDrop, Chip, Payload, REACH, Shape, Target, bar_drop},
    split_view,
    state::{Effect, Shell, Slot},
    store::{LayoutStore, LocalStore, settings},
};
use std::fs;
use zenterm_core::{
    commands::CommandId as C,
    config::TabBarPosition,
    keymap::{KeyAction as Action, KeyChord},
    layout::LayoutDocument,
    panes::{Direction, PaneFloor, PaneNode, PanePoint, PaneRect, PaneSize, PaneSlot, SplitAxis},
    theme::{TerminalTheme, ZEN_PAPER_SOURCE},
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
        ("ctrl+shift+b", Slot::Bottom),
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

    shortcut(&mut s, "ctrl+shift+`");
    let scratch = s.page().focus;
    assert_eq!(
        s.page()
            .hover(scratch, at(canvas.mid_x(), 450.), size(), canvas),
        None
    );
    assert!(!s.land(scratch, back.target, canvas));
    shortcut(&mut s, "ctrl+shift+`");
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
    let width = 1200. - PaneFloor::WIDTH - GAP;
    assert_eq!(
        split_view::frame(s.page(), right, size()),
        Some(PaneRect::new(width + GAP, 0., PaneFloor::WIDTH, 900.))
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
