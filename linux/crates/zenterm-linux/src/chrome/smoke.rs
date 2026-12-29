use super::{
    Window,
    state::{Shell, Slot},
};
use gtk4::{glib, prelude::*};
use std::{
    cell::Cell,
    rc::Rc,
    time::{Duration, Instant},
};
use zenterm_core::{
    commands::CommandId as C,
    keymap::KeyAction,
    theme::{ZEN_INK_NAME, ZEN_PAPER_NAME},
};
use zenterm_ghostty::GhosttyWidget;

fn active(ui: &Window) -> GhosttyWidget {
    let s = ui.shell.borrow();
    ui.views.borrow()[&s.space().active()].panes[&s.page().focus]
        .widget
        .clone()
}
fn capture(window: &gtk4::ApplicationWindow, path: &str) -> Result<(), String> {
    let snap = gtk4::Snapshot::new();
    gtk4::WidgetPaintable::new(Some(window)).snapshot(
        &snap,
        window.width().into(),
        window.height().into(),
    );
    let node = snap.to_node().ok_or("empty window")?;
    window
        .renderer()
        .ok_or("no renderer")?
        .render_texture(&node, None)
        .save_to_png(path)
        .map_err(|e| e.to_string())
}
pub fn start(
    ui: Rc<Window>,
    window: gtk4::ApplicationWindow,
    path: String,
    success: Rc<Cell<bool>>,
) {
    let start = Instant::now();
    let first = active(&ui);
    let mut stage = 0;
    let mut frames = 0;
    glib::timeout_add_local(Duration::from_millis(100), move || {
        let mut step = || -> Result<bool, String> {
            if start.elapsed() > Duration::from_secs(15) {
                return Err(format!("chrome smoke timed out at stage {stage}"));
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
                0 => run(C::SplitVertical),
                1 => {
                    if widget == first || ui.shell.borrow().page().tree.leaf_ids().len() != 2 {
                        return Err("split missing".into());
                    }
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
                    ui.toggle(Slot::Left)
                }
                4 => ui.toggle(Slot::Right),
                5 => ui.toggle(Slot::Scratch),
                6 => {
                    if ui.shell.borrow().page().shown != [true; 3] {
                        return Err("panels missing".into());
                    }
                    ui.theme(ZEN_PAPER_NAME)
                }
                7 => {
                    if ui.shell.borrow().theme.is_dark {
                        return Err("Paper did not apply".into());
                    }
                    ui.theme(ZEN_INK_NAME);
                    ui.toggle(Slot::Scratch)
                }
                8 => {
                    let mine = ui.shell.borrow().snapshot();
                    let saved = ui.store.save(&ui.base, &mine).map_err(|e| e.to_string())?;
                    let loaded = ui.store.load().map_err(|e| e.to_string())?;
                    if saved != mine
                        || Shell::load(loaded, String::new()).snapshot() != mine
                        || !ui.shell.borrow().theme.is_dark
                    {
                        return Err("layout or Ink mismatch".into());
                    }
                    capture(&window, &path)?;
                    println!(
                        "chrome split=2 tabs=2 preserved_frames={frames}->{} dmabuf={} drawers=2 scratch=ok themes=paper,ink layout=roundtrip saved={path}",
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
            Err(e) => eprintln!("{e}"),
        }
        let _ = std::fs::remove_dir_all(&ui.paths.state);
        window.close();
        glib::ControlFlow::Break
    });
}
