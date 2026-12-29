mod chrome;
mod smoke;
use gtk4::{glib, prelude::*};
use std::{cell::Cell, rc::Rc};

fn main() -> glib::ExitCode {
    let args: Vec<_> = std::env::args().skip(1).collect();
    let path = match args.as_slice() {
        [] => None,
        [flag, path] if matches!(flag.as_str(), "--smoke" | "--chrome-smoke") => Some(path.clone()),
        _ => {
            eprintln!("usage: zenterm-linux [--smoke OUT.png | --chrome-smoke OUT.png]");
            return glib::ExitCode::FAILURE;
        }
    };
    if let Err(error) = zenterm_ghostty::init_ghostty() {
        eprintln!("{error}");
        return glib::ExitCode::FAILURE;
    }
    let app = gtk4::Application::builder()
        .application_id("dev.zenterm.Linux")
        .flags(gtk4::gio::ApplicationFlags::NON_UNIQUE)
        .build();
    let success = Rc::new(Cell::new(false));
    let result = success.clone();
    app.connect_activate(move |app| {
        if args.first().is_some_and(|a| a == "--smoke") {
            smoke::start(app, path.clone().unwrap(), result.clone())
        } else if let Err(e) = chrome::Window::open(app, path.clone(), result.clone()) {
            eprintln!("{e}");
            app.quit()
        }
    });
    let exit = app.run_with_args::<&str>(&[]);
    if success.get() {
        exit
    } else {
        glib::ExitCode::FAILURE
    }
}
