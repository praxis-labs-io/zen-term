// The window that shows one live zenterm-server terminal, and the smoke run that proves one end to end.

use crate::client_server;
use crate::terminal_host::{HostEvent, TerminalHost, surface_config};
use gtk4::{glib, prelude::*};
use std::cell::{Cell, RefCell};
use std::path::Path;
use std::rc::Rc;
use std::time::{Duration, Instant};
use zenterm_core::config::GeneralConfig;
use zenterm_core::keymap::Platform;
use zenterm_core::theme::ThemeFile;
use zenterm_ghostty::SurfaceConfig;
use zenterm_server_client::{RunRequest, ServerClient, ServerLaunch, Stop, resolve_executable};

const SMOKE_COMMAND: &[u8] = b"echo ZT_$((40+2))_LIVE\r";
const SMOKE_MARKER: &str = "ZT_42_LIVE";
const SMOKE_PATIENCE: Duration = Duration::from_secs(30);
const CLOSE_PATIENCE: Duration = Duration::from_secs(10);

pub struct Options {
    /// The terminal to show. `None` starts a shell.
    pub attach: Option<String>,
    pub session: Option<String>,
    /// Where the smoke run saves its capture. `None` shows the terminal to a person.
    pub smoke: Option<String>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Step {
    Typing,
    Rendering,
    Restyling,
    Detaching,
    Replaying,
    Leaving,
}

struct Viewer {
    host: TerminalHost,
    sized: Rc<Cell<bool>>,
    stopped: Rc<RefCell<Option<Stop>>>,
}

impl Viewer {
    fn new(client: &ServerClient, address: &str, config: &SurfaceConfig) -> Result<Self, String> {
        let sized = Rc::new(Cell::new(false));
        let stopped = Rc::new(RefCell::new(None));
        let (is_sized, has_stopped) = (sized.clone(), stopped.clone());
        let host = TerminalHost::new(client, address, config, move |event| match event {
            HostEvent::Size(_) => is_sized.set(true),
            HostEvent::DrawFailed(reason) => eprintln!("{reason}"),
            HostEvent::Stopped(stop) => {
                has_stopped.replace(Some(stop));
            }
            _ => (),
        })?;
        Ok(Self {
            host,
            sized,
            stopped,
        })
    }

    fn shows_marker(&self) -> bool {
        let widget = self.host.widget();
        let text = widget.read_screen_text();
        widget.total_frames() > 0 && text.is_some_and(|text| text.contains(SMOKE_MARKER))
    }
}

struct Smoke {
    client: ServerClient,
    config: SurfaceConfig,
    window: gtk4::ApplicationWindow,
    path: String,
    viewer: RefCell<Viewer>,
    step: Cell<Step>,
    cell_height: Cell<u32>,
    capture_error: RefCell<Option<String>>,
    passed: Rc<Cell<bool>>,
}

impl Smoke {
    // A widget between an invalidation and its next frame has nothing to capture yet.
    fn captures(&self, viewer: &Viewer) -> bool {
        let captured = crate::smoke::capture(&self.window, viewer.host.widget(), &self.path);
        captured.unwrap_or_else(|error| {
            self.capture_error.replace(Some(error));
            false
        })
    }

    fn advance(&self) -> Result<bool, String> {
        let viewer = self.viewer.borrow();
        let stop = viewer.stopped.borrow().clone();
        let detached = stop == Some(Stop::Detached);
        if let Some(stop) = stop.filter(|_| !detached) {
            return Err(format!("the attachment stopped: {stop:?}"));
        }
        match self.step.get() {
            Step::Typing if viewer.sized.get() && viewer.host.write(SMOKE_COMMAND) => {
                let cells = viewer.host.widget().surface_size();
                self.cell_height.set(cells.cell_height_px);
                self.step.set(Step::Rendering);
            }
            Step::Rendering if viewer.shows_marker() && self.captures(&viewer) => {
                println!("live: the shell's output rendered {SMOKE_MARKER}");
                viewer.host.apply_config(&self.config);
                self.step.set(Step::Restyling);
            }
            Step::Restyling
                if viewer.host.widget().surface_size().cell_height_px > self.cell_height.get()
                    && viewer.shows_marker() =>
            {
                println!("live: a larger font redrew the terminal's grid");
                viewer.host.detach();
                self.step.set(Step::Detaching);
            }
            Step::Detaching if detached => {
                let address = viewer.host.address().unwrap_or_default();
                drop(viewer);
                let replay = Viewer::new(&self.client, &address, &self.config)?;
                self.window.set_child(Some(replay.host.widget()));
                self.viewer.replace(replay);
                self.step.set(Step::Replaying);
            }
            Step::Replaying if viewer.shows_marker() && self.captures(&viewer) => {
                println!("live: a second attachment replayed {SMOKE_MARKER}");
                viewer.host.detach();
                self.step.set(Step::Leaving);
            }
            Step::Leaving if detached => return Ok(true),
            _ => (),
        }
        Ok(false)
    }

    fn poll(self: Rc<Self>) {
        let start = Instant::now();
        glib::timeout_add_local(Duration::from_millis(50), move || {
            match self.advance() {
                Ok(false) if start.elapsed() < SMOKE_PATIENCE => {
                    return glib::ControlFlow::Continue;
                }
                Ok(false) => eprintln!(
                    "live smoke timed out while {:?}: {}",
                    self.step.get(),
                    self.capture_error.take().unwrap_or_default()
                ),
                Ok(true) => self.passed.set(true),
                Err(error) => eprintln!("live smoke failed while {:?}: {error}", self.step.get()),
            }
            self.window.close();
            glib::ControlFlow::Break
        });
    }
}

fn show(app: &gtk4::Application, client: &ServerClient, address: &str) -> Result<(), String> {
    let config = surface_config(
        &ThemeFile::zen_ink(),
        &GeneralConfig::defaults(Platform::Linux),
    );
    let window = gtk4::ApplicationWindow::builder()
        .application(app)
        .title("ZenTerm")
        .default_width(900)
        .default_height(560)
        .build();
    let events = window.downgrade();
    let host = TerminalHost::new(client, address, &config, move |event| {
        let Some(window) = events.upgrade() else {
            return;
        };
        match event {
            HostEvent::Title(title) => window.set_title(Some(&title)),
            HostEvent::DrawFailed(reason) => eprintln!("{reason}"),
            HostEvent::Stopped(_) => window.close(),
            _ => (),
        }
    })?;
    window.set_child(Some(host.widget()));
    window.present();
    host.widget().grab_focus();
    window.connect_close_request(move |_| {
        host.detach();
        glib::Propagation::Proceed
    });
    Ok(())
}

fn smoke(
    app: &gtk4::Application,
    client: &ServerClient,
    address: &str,
    path: &str,
    passed: Rc<Cell<bool>>,
) -> Result<(), String> {
    let general = GeneralConfig::defaults(Platform::Linux);
    let viewer = Viewer::new(
        client,
        address,
        &surface_config(&ThemeFile::zen_ink(), &general),
    )?;
    let larger = GeneralConfig {
        font_size: general.font_size + 4.0,
        ..general
    };
    let config = surface_config(&ThemeFile::zen_paper(), &larger);
    let window = gtk4::ApplicationWindow::builder()
        .application(app)
        .title("ZenTerm")
        .default_width(900)
        .default_height(560)
        .child(viewer.host.widget())
        .build();
    window.present();
    let smoke = Rc::new(Smoke {
        client: client.clone(),
        config,
        window,
        path: path.to_string(),
        viewer: RefCell::new(viewer),
        step: Cell::new(Step::Typing),
        cell_height: Cell::new(0),
        capture_error: RefCell::default(),
        passed,
    });
    smoke.poll();
    Ok(())
}

fn has_no_children() -> bool {
    let reaped = unsafe { libc::waitpid(-1, std::ptr::null_mut(), libc::WNOHANG) };
    reaped == -1 && std::io::Error::last_os_error().raw_os_error() == Some(libc::ECHILD)
}

fn leave(
    client: &ServerClient,
    started: Option<&(String, Option<i64>)>,
    stop_server: bool,
) -> bool {
    let mut clean = true;
    if let Some((address, _)) = started
        && let Err(error) = client.kill(address, false)
    {
        eprintln!("ending {address}: {error}");
        clean = false;
    }
    if stop_server && let Err(error) = client.stop_server() {
        eprintln!("stopping the smoke session's server: {error}");
        clean = false;
    }
    client.close();
    if !client.wait_closed(CLOSE_PATIENCE) {
        eprintln!("zenterm-server connect did not exit");
        clean = false;
    }
    let program_gone = started
        .and_then(|(_, pid)| *pid)
        .is_none_or(|pid| !Path::new(&format!("/proc/{pid}")).exists());
    println!(
        "live: left with children={} program_gone={program_gone}",
        if has_no_children() { 0 } else { 1 }
    );
    clean && has_no_children() && program_gone
}

/// Shows one live terminal until its window closes, or with `smoke` proves one renders and replays.
pub fn run(options: Options) -> glib::ExitCode {
    let Some(executable) = resolve_executable() else {
        eprintln!("zenterm-server is not installed");
        return glib::ExitCode::FAILURE;
    };
    let session = match &options.smoke {
        Some(_) => Some(format!("zenterm-live-smoke-{}", std::process::id())),
        None => options.session,
    };
    let client = match ServerClient::connect(ServerLaunch {
        executable,
        session,
    }) {
        Ok(client) => client,
        Err(error) => {
            eprintln!("zenterm-server: {error}");
            return glib::ExitCode::FAILURE;
        }
    };
    let argv = match &options.smoke {
        Some(_) => vec!["/bin/sh".to_string()],
        None => Vec::new(),
    };
    let started = match &options.attach {
        Some(_) => None,
        None => match client_server::run(
            &client,
            &RunRequest {
                argv,
                ..RunRequest::default()
            },
        ) {
            Ok(terminal) => Some((terminal.address, terminal.pid)),
            Err(error) => {
                eprintln!("starting a shell: {error}");
                leave(&client, None, options.smoke.is_some());
                return glib::ExitCode::FAILURE;
            }
        },
    };
    let address = match (&options.attach, &started) {
        (Some(address), _) => address.clone(),
        (None, Some((address, _))) => address.clone(),
        (None, None) => unreachable!(),
    };

    let app = gtk4::Application::builder()
        .application_id("dev.zenterm.Linux")
        .flags(gtk4::gio::ApplicationFlags::NON_UNIQUE)
        .build();
    let passed = Rc::new(Cell::new(options.smoke.is_none()));
    let (viewed, result) = (client.clone(), passed.clone());
    let path = options.smoke.clone();
    app.connect_activate(move |app| {
        let opened = match &path {
            Some(path) => smoke(app, &viewed, &address, path, result.clone()),
            None => show(app, &viewed, &address),
        };
        if let Err(error) = opened {
            eprintln!("{error}");
            result.set(false);
            app.quit();
        }
    });
    let exit = app.run_with_args::<&str>(&[]);
    let clean = leave(&client, started.as_ref(), options.smoke.is_some());
    if passed.get() && clean {
        exit
    } else {
        glib::ExitCode::FAILURE
    }
}
