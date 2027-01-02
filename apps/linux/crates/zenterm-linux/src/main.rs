mod chrome;
mod client_server;
mod control;
#[cfg(test)]
mod design_lint;
mod features;
mod gtk_renderer;
#[cfg(test)]
mod icon_outline;
mod instance_lock;
mod live;
mod live_host;
mod media_plugins;
mod server_documents;
mod smoke;
mod sync;
mod terminal_host;
use gtk4::{glib, prelude::*};
use std::{cell::Cell, path::PathBuf, rc::Rc};

const USAGE: &str = "usage: zenterm-linux [--session NAME] [--socket PATH]\n       \
                     zenterm-linux [--smoke OUT.png | --chrome-smoke OUT.png | --live-smoke OUT.png]\n       \
                     zenterm-linux --live [--attach TERMINAL] [--session NAME]\n       \
                     zenterm-linux --media-check";

enum Mode {
    App(live_host::Options),
    Chrome(String),
    Fixture(String),
    Live(live::Options),
    MediaCheck,
}

type OpenWindow = Box<dyn Fn(&gtk4::Application, Rc<Cell<bool>>)>;

fn mode(args: &[String]) -> Option<Mode> {
    let mut live = live::Options {
        attach: None,
        session: None,
        smoke: None,
    };
    let mut socket = None;
    let mut viewer = false;
    match args {
        [flag] if flag == "--media-check" => return Some(Mode::MediaCheck),
        [flag, path] if flag == "--chrome-smoke" => return Some(Mode::Chrome(path.clone())),
        [flag, path] if flag == "--smoke" => return Some(Mode::Fixture(path.clone())),
        [flag, path] if flag == "--live-smoke" => {
            live.smoke = Some(path.clone());
            return Some(Mode::Live(live));
        }
        _ => {
            let mut rest = args;
            while let Some((flag, after)) = rest.split_first() {
                rest = match (flag.as_str(), after.split_first()) {
                    ("--live", _) => {
                        viewer = true;
                        after
                    }
                    ("--attach", Some((address, after))) => {
                        viewer = true;
                        live.attach = Some(address.clone());
                        after
                    }
                    ("--session", Some((name, after))) => {
                        live.session = Some(name.clone());
                        after
                    }
                    ("--socket", Some((path, after))) => {
                        socket = Some(PathBuf::from(path));
                        after
                    }
                    _ => return None,
                };
            }
        }
    }
    match (viewer, socket) {
        (true, Some(_)) => None,
        (true, None) => Some(Mode::Live(live)),
        (false, socket) => Some(Mode::App(live_host::Options {
            session: live.session,
            socket,
        })),
    }
}

#[test]
fn arguments_choose_one_mode() {
    let mode = |args: &[&str]| mode(&args.iter().map(|arg| arg.to_string()).collect::<Vec<_>>());
    assert!(
        matches!(mode(&[]), Some(Mode::App(app)) if app.session.is_none() && app.socket.is_none())
    );
    assert!(matches!(
        mode(&["--session", "s", "--socket", "/x.sock"]),
        Some(Mode::App(app)) if app.session.as_deref() == Some("s") && app.socket == Some(PathBuf::from("/x.sock"))
    ));
    assert!(
        matches!(mode(&["--chrome-smoke", "a.png"]), Some(Mode::Chrome(path)) if path == "a.png")
    );
    assert!(matches!(mode(&["--smoke", "a.png"]), Some(Mode::Fixture(path)) if path == "a.png"));
    assert!(matches!(
        mode(&["--live-smoke", "a.png"]),
        Some(Mode::Live(live)) if live.smoke.as_deref() == Some("a.png") && live.attach.is_none()
    ));
    assert!(matches!(
        mode(&["--live"]),
        Some(Mode::Live(live)) if live.smoke.is_none() && live.attach.is_none() && live.session.is_none()
    ));
    assert!(matches!(
        mode(&["--session", "s", "--attach", "t3"]),
        Some(Mode::Live(live)) if live.session.as_deref() == Some("s") && live.attach.as_deref() == Some("t3")
    ));
    assert!(matches!(
        mode(&["--live", "--session", "s"]),
        Some(Mode::Live(live)) if live.session.as_deref() == Some("s") && live.attach.is_none()
    ));
    assert!(matches!(mode(&["--media-check"]), Some(Mode::MediaCheck)));
    assert!(mode(&["--media-check", "--live"]).is_none());
    assert!(mode(&["--attach"]).is_none());
    assert!(mode(&["--live", "--socket", "/x.sock"]).is_none());
    assert!(mode(&["--smoke", "a.png", "--attach", "t3"]).is_none());
    assert!(mode(&["--verbose"]).is_none());
}

fn main() -> glib::ExitCode {
    let args: Vec<_> = std::env::args().skip(1).collect();
    let Some(mode) = mode(&args) else {
        eprintln!("{USAGE}");
        return glib::ExitCode::FAILURE;
    };
    if let Err(error) = zenterm_ghostty::init_ghostty() {
        eprintln!("{error}");
        return glib::ExitCode::FAILURE;
    }
    if !matches!(mode, Mode::MediaCheck) {
        if let Err(error) = gtk4::init() {
            eprintln!("{error}");
            return glib::ExitCode::FAILURE;
        }
        if let Some(display) = gtk4::gdk::Display::default() {
            gtk_renderer::prefer_gl(&display);
        }
    }
    let open: OpenWindow = match mode {
        Mode::App(options) => return live_host::run(options),
        Mode::Live(options) => return live::run(options),
        Mode::MediaCheck => {
            media_plugins::print_notice();
            return glib::ExitCode::SUCCESS;
        }
        Mode::Fixture(path) => Box::new(move |app, result| smoke::start(app, path.clone(), result)),
        Mode::Chrome(path) => Box::new(move |app, result| {
            if let Err(e) = chrome::Window::open(app, Some(path.clone()), result) {
                eprintln!("{e}");
                app.quit()
            }
        }),
    };
    let app = gtk4::Application::builder()
        .application_id("dev.zenterm.Linux")
        .flags(gtk4::gio::ApplicationFlags::NON_UNIQUE)
        .build();
    let success = Rc::new(Cell::new(false));
    let result = success.clone();
    app.connect_activate(move |app| open(app, result.clone()));
    let exit = app.run_with_args::<&str>(&[]);
    if success.get() {
        exit
    } else {
        glib::ExitCode::FAILURE
    }
}
