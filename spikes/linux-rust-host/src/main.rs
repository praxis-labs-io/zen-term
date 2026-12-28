mod ghostty_widget;
mod web_pane;

use ghostty_widget::{GhosttyWidget, init_ghostty};
use gtk4::glib;
use gtk4::prelude::*;
use std::cell::Cell;
use std::rc::Rc;
use std::time::Duration;

const FIXTURE_1: &[u8] = b"\x1b[?25l\x1b[38;2;0;255;0mRust gtk4-rs + Ghostty DMA-BUF\x1b[0m\r\n";
const FIXTURE_2: &[u8] = b"\x1b[38;2;0;255;255mAfter GtkStack hide and reshow\x1b[0m\r\n";

fn main() {
    let args: Vec<String> = std::env::args().collect();
    let smoke_out = if args.len() == 3 && args[1] == "--smoke" {
        Some(args[2].clone())
    } else if args.len() == 1 {
        None
    } else {
        eprintln!("usage: {} [--smoke OUT.png]", args[0]);
        std::process::exit(2);
    };

    init_ghostty().expect("init ghostty");

    let app = gtk4::Application::builder()
        .application_id("dev.zenterm.phase0.rusthost")
        .flags(gtk4::gio::ApplicationFlags::NON_UNIQUE)
        .build();

    let exit_code = Rc::new(Cell::new(0i32));
    let exit_code_clone = exit_code.clone();

    app.connect_activate(move |app| {
        let term = GhosttyWidget::new(FIXTURE_1).expect("create ghostty widget");
        term.set_hexpand(true);
        term.set_vexpand(true);

        let paned = gtk4::Paned::new(gtk4::Orientation::Horizontal);
        paned.set_position(450);
        paned.set_start_child(Some(&term));

        #[cfg(feature = "webkit")]
        let web_probe = {
            let tmp_dir = std::env::temp_dir().join(format!("zenterm-webkit-probe-{}", std::process::id()));
            let _ = std::fs::remove_dir_all(&tmp_dir);
            let probe = web_pane::enabled::create_probe(&tmp_dir);
            let web_box = gtk4::Box::new(gtk4::Orientation::Vertical, 0);
            web_box.append(&probe.primary_view);
            probe.isolated_view.set_size_request(100, 100);
            web_box.append(&probe.isolated_view);
            paned.set_end_child(Some(&web_box));
            Some((probe, tmp_dir))
        };

        #[cfg(not(feature = "webkit"))]
        {
            let placeholder = gtk4::Label::new(Some("WebKitGTK feature disabled"));
            paned.set_end_child(Some(&placeholder));
        }

        let stack = gtk4::Stack::new();
        stack.add_named(&paned, Some("panes"));
        stack.add_named(&gtk4::Label::new(Some("Hidden tab")), Some("other"));
        stack.set_visible_child_name("panes");

        let window = gtk4::ApplicationWindow::builder()
            .application(app)
            .title("ZenTerm Linux Phase 0 Rust Host")
            .default_width(900)
            .default_height(480)
            .child(&stack)
            .build();
        window.present();

        if let Some(out_path) = smoke_out.clone() {
            let term = term.clone();
            let stack = stack.clone();
            let window = window.clone();
            let exit_code = exit_code_clone.clone();
            let step = Rc::new(Cell::new(0u32));
            let ticks = Rc::new(Cell::new(0u32));
            let frames_before_hide = Rc::new(Cell::new(0u32));

            glib::timeout_add_local(Duration::from_millis(50), move || {
                ticks.set(ticks.get() + 1);
                if ticks.get() > 200 {
                    eprintln!("smoke timed out at step {}", step.get());
                    exit_code.set(1);
                    window.close();
                    return glib::ControlFlow::Break;
                }

                match step.get() {
                    0 => {
                        let term_ready = term.total_frames() > 0 && term.presented_dmabuf();
                        #[cfg(feature = "webkit")]
                        let web_ready = web_probe
                            .as_ref()
                            .map(|(p, _)| p.state.borrow().messages.len() >= 2)
                            .unwrap_or(false);
                        #[cfg(not(feature = "webkit"))]
                        let web_ready = true;

                        if term_ready && web_ready {
                            println!("step 0 passed: terminal DMA-BUF active (frames={})", term.total_frames());
                            #[cfg(feature = "webkit")]
                            if let Some((p, _)) = web_probe.as_ref() {
                                let msgs = p.state.borrow().messages.clone();
                                let has_a = msgs.iter().any(|m| m.contains("\"id\":\"machine-a\"") && m.contains("\"prior\":null"));
                                let has_b = msgs.iter().any(|m| m.contains("\"id\":\"machine-b\"") && m.contains("\"prior\":null"));
                                if !has_a || !has_b {
                                    eprintln!("isolation check failed: messages={msgs:?}");
                                    exit_code.set(1);
                                    window.close();
                                    return glib::ControlFlow::Break;
                                }
                                println!("webkit isolation passed: both sessions saw prior=null");
                            }
                            frames_before_hide.set(term.total_frames());
                            stack.set_visible_child_name("other");
                            step.set(1);
                        }
                    }
                    1 => {
                        // Stay hidden for a couple ticks, then switch back and feed fresh output.
                        step.set(2);
                    }
                    2 => {
                        stack.set_visible_child_name("panes");
                        term.feed_output(FIXTURE_2);
                        #[cfg(feature = "webkit")]
                        if let Some((p, _)) = web_probe.as_ref() {
                            web_pane::enabled::verify_live_js_token(&p.primary_view, p.state.clone());
                        }
                        step.set(3);
                    }
                    3 => {
                        let term_repainted = term.total_frames() > frames_before_hide.get();
                        #[cfg(feature = "webkit")]
                        let web_preserved = web_probe
                            .as_ref()
                            .and_then(|(p, _)| p.state.borrow().dom_counter_after_hide.clone())
                            .map(|s| s == "alive-machine-a:machine-a")
                            .unwrap_or(false);
                        #[cfg(not(feature = "webkit"))]
                        let web_preserved = true;

                        if term_repainted && web_preserved {
                            println!(
                                "step 3 passed: GtkStack hide/reshow preserved live terminal (frames={}) and web state",
                                term.total_frames()
                            );
                            let paintable = gtk4::WidgetPaintable::new(Some(&paned));
                            let w = paned.width().max(1) as f32;
                            let h = paned.height().max(1) as f32;
                            let snap = gtk4::Snapshot::new();
                            paintable.snapshot(&snap, w as f64, h as f64);
                            if let Some(node) = snap.to_node()
                                && let Some(renderer) = window.renderer()
                            {
                                let tex = renderer.render_texture(&node, None);
                                if let Err(err) = tex.save_to_png(&out_path) {
                                    eprintln!("save_to_png failed: {err}");
                                    exit_code.set(1);
                                } else {
                                    println!("saved rust host capture to {out_path} ({}x{})", tex.width(), tex.height());
                                }
                            }
                            #[cfg(feature = "webkit")]
                            if let Some((_, dir)) = web_probe.as_ref() {
                                let _ = std::fs::remove_dir_all(dir);
                            }
                            window.close();
                            return glib::ControlFlow::Break;
                        }
                    }
                    _ => {}
                }
                glib::ControlFlow::Continue
            });
        }
    });

    app.run_with_args::<&str>(&[]);
    std::process::exit(exit_code.get());
}
