use gtk4::{glib, prelude::*};
use std::{
    cell::Cell,
    rc::Rc,
    time::{Duration, Instant},
};
use zenterm_ghostty::{Event, GhosttyWidget, State, init_ghostty};

mod live;
mod terminal_host;

const FIXTURE: &[u8] = b"\x1b[?25l\x1b]2;ZenTerm\x07\x1b]7501;state=working:app=fixture\x07\x1b[5n\x1b[1;36mZenTerm\x1b[0m\r\nGTK 4 + Ghostty\r\n";

#[derive(Default)]
struct FixtureEvents {
    resized: Cell<bool>,
    title: Cell<bool>,
    status: Cell<bool>,
    reply: Cell<bool>,
}

impl FixtureEvents {
    fn receive(&self, event: Event) {
        match event {
            Event::Resize { columns, rows, .. } if columns > 0 && rows > 0 => {
                self.resized.set(true)
            }
            Event::Title(title) if title == "ZenTerm" => self.title.set(true),
            Event::ProgramStatus {
                state: State::Working,
                app,
                ..
            } if app == "fixture" => self.status.set(true),
            Event::Automatic(bytes) if bytes == b"\x1b[0n" => self.reply.set(true),
            _ => (),
        }
    }

    fn ready(&self) -> bool {
        self.resized.get() && self.title.get() && self.status.get() && self.reply.get()
    }
}

fn capture(
    window: &gtk4::ApplicationWindow,
    term: &GhosttyWidget,
    path: &str,
) -> Result<bool, String> {
    let snap = gtk4::Snapshot::new();
    gtk4::WidgetPaintable::new(Some(term)).snapshot(
        &snap,
        term.width().into(),
        term.height().into(),
    );
    let node = snap.to_node().ok_or("empty widget snapshot")?;
    let renderer = window.renderer().ok_or("no GTK renderer")?;
    let texture = renderer.render_texture(&node, None);
    let stride = texture.width() as usize * 4;
    let mut pixels = vec![0; stride * texture.height() as usize];
    texture.download(&mut pixels, stride);
    if pixels.chunks_exact(4).all(|pixel| pixel == &pixels[..4]) {
        return Ok(false);
    }
    texture.save_to_png(path).map_err(|e| e.to_string())?;
    println!(
        "frames={} dmabuf={} core={} saved={path} ({}x{})",
        term.total_frames(),
        term.presented_dmabuf(),
        zenterm_core::core_version(),
        texture.width(),
        texture.height()
    );
    Ok(true)
}

const USAGE: &str = "usage: zenterm-linux [--attach TERMINAL] [--session NAME]\n       \
                     zenterm-linux --smoke OUT.png\n       \
                     zenterm-linux --live-smoke OUT.png";

enum Mode {
    Fixture(String),
    Live(live::Options),
}

fn mode(args: &[String]) -> Option<Mode> {
    let mut live = live::Options {
        attach: None,
        session: None,
        smoke: None,
    };
    match args {
        [flag, path] if flag == "--smoke" => return Some(Mode::Fixture(path.clone())),
        [flag, path] if flag == "--live-smoke" => live.smoke = Some(path.clone()),
        _ => {
            for pair in args.chunks(2) {
                match pair {
                    [flag, address] if flag == "--attach" => live.attach = Some(address.clone()),
                    [flag, name] if flag == "--session" => live.session = Some(name.clone()),
                    _ => return None,
                }
            }
        }
    }
    Some(Mode::Live(live))
}

#[test]
fn arguments_choose_one_mode() {
    let mode = |args: &[&str]| mode(&args.iter().map(|arg| arg.to_string()).collect::<Vec<_>>());
    assert!(matches!(mode(&["--smoke", "a.png"]), Some(Mode::Fixture(path)) if path == "a.png"));
    assert!(matches!(
        mode(&["--live-smoke", "a.png"]),
        Some(Mode::Live(live)) if live.smoke.as_deref() == Some("a.png") && live.attach.is_none()
    ));
    assert!(matches!(
        mode(&[]),
        Some(Mode::Live(live)) if live.smoke.is_none() && live.attach.is_none() && live.session.is_none()
    ));
    assert!(matches!(
        mode(&["--session", "s", "--attach", "t3"]),
        Some(Mode::Live(live)) if live.session.as_deref() == Some("s") && live.attach.as_deref() == Some("t3")
    ));
    assert!(mode(&["--attach"]).is_none());
    assert!(mode(&["--smoke", "a.png", "--attach", "t3"]).is_none());
    assert!(mode(&["--verbose", "yes"]).is_none());
}

fn main() -> glib::ExitCode {
    let args: Vec<_> = std::env::args().skip(1).collect();
    let Some(mode) = mode(&args) else {
        eprintln!("{USAGE}");
        return glib::ExitCode::FAILURE;
    };
    if let Err(error) = init_ghostty() {
        eprintln!("{error}");
        return glib::ExitCode::FAILURE;
    }
    let path = match mode {
        Mode::Fixture(path) => path,
        Mode::Live(options) => return live::run(options),
    };
    let app = gtk4::Application::builder()
        .application_id("dev.zenterm.Linux")
        .flags(gtk4::gio::ApplicationFlags::NON_UNIQUE)
        .build();
    let success = Rc::new(Cell::new(false));
    let result = success.clone();
    app.connect_activate(move |app| {
        let events = Rc::new(FixtureEvents::default());
        let sink = events.clone();
        let term = match GhosttyWidget::new(move |e| sink.receive(e)) {
            Ok(term) => term,
            Err(error) => {
                eprintln!("{error}");
                app.quit();
                return;
            }
        };
        let window = gtk4::ApplicationWindow::builder()
            .application(app)
            .title("ZenTerm")
            .default_width(640)
            .default_height(360)
            .child(&term)
            .build();
        window.present();
        term.grab_focus();
        term.add_tick_callback(|term, _| {
            if term.width() <= 0 {
                return glib::ControlFlow::Continue;
            }
            term.feed_output(FIXTURE);
            glib::ControlFlow::Break
        });
        let path = path.clone();
        let result = result.clone();
        let start = Instant::now();
        glib::timeout_add_local(Duration::from_millis(50), move || {
            if term.total_frames() > 0
                && events.ready()
                && term
                    .read_screen_text()
                    .is_some_and(|s| s.contains("ZenTerm"))
            {
                match capture(&window, &term, &path) {
                    Ok(true) => result.set(true),
                    Ok(false) if start.elapsed() < Duration::from_secs(10) => {
                        return glib::ControlFlow::Continue;
                    }
                    Ok(false) => eprintln!("smoke timed out waiting for visible text"),
                    Err(error) => eprintln!("{error}"),
                }
            } else if start.elapsed() > Duration::from_secs(10) {
                eprintln!(
                    "smoke timed out: frames={} resize={} title={} status={} reply={}",
                    term.total_frames(),
                    events.resized.get(),
                    events.title.get(),
                    events.status.get(),
                    events.reply.get()
                );
            } else {
                return glib::ControlFlow::Continue;
            }
            window.close();
            glib::ControlFlow::Break
        });
    });
    let exit = app.run_with_args::<&str>(&[]);
    if success.get() {
        exit
    } else {
        glib::ExitCode::FAILURE
    }
}
