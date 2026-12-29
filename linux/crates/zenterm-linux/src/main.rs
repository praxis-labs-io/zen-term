mod chrome;
mod live;
mod smoke;
mod terminal_host;
use gtk4::{glib, prelude::*};
use std::{cell::Cell, rc::Rc};

const USAGE: &str = "usage: zenterm-linux [--smoke OUT.png | --chrome-smoke OUT.png | --live-smoke OUT.png]\n       \
                     zenterm-linux [--live] [--attach TERMINAL] [--session NAME]";

enum Mode {
    Chrome(Option<String>),
    Fixture(String),
    Live(live::Options),
}

type OpenWindow = Box<dyn Fn(&gtk4::Application, Rc<Cell<bool>>)>;

fn mode(args: &[String]) -> Option<Mode> {
    let mut live = live::Options {
        attach: None,
        session: None,
        smoke: None,
    };
    match args {
        [] => return Some(Mode::Chrome(None)),
        [flag, path] if flag == "--chrome-smoke" => return Some(Mode::Chrome(Some(path.clone()))),
        [flag, path] if flag == "--smoke" => return Some(Mode::Fixture(path.clone())),
        [flag, path] if flag == "--live-smoke" => live.smoke = Some(path.clone()),
        _ => {
            let mut rest = args;
            while let Some((flag, after)) = rest.split_first() {
                rest = match (flag.as_str(), after.split_first()) {
                    ("--live", _) => after,
                    ("--attach", Some((address, after))) => {
                        live.attach = Some(address.clone());
                        after
                    }
                    ("--session", Some((name, after))) => {
                        live.session = Some(name.clone());
                        after
                    }
                    _ => return None,
                };
            }
        }
    }
    Some(Mode::Live(live))
}

#[test]
fn arguments_choose_one_mode() {
    let mode = |args: &[&str]| mode(&args.iter().map(|arg| arg.to_string()).collect::<Vec<_>>());
    assert!(matches!(mode(&[]), Some(Mode::Chrome(None))));
    assert!(
        matches!(mode(&["--chrome-smoke", "a.png"]), Some(Mode::Chrome(Some(path))) if path == "a.png")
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
    assert!(mode(&["--attach"]).is_none());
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
    let open: OpenWindow = match mode {
        Mode::Live(options) => return live::run(options),
        Mode::Fixture(path) => Box::new(move |app, result| smoke::start(app, path.clone(), result)),
        Mode::Chrome(path) => Box::new(move |app, result| {
            if let Err(e) = chrome::Window::open(app, path.clone(), result) {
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
