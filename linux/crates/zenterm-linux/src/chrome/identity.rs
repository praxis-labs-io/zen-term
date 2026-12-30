// How a pane is named in its header, as the Mac's `PaneIdentity`: what runs there, then where.

use super::{
    brand::{Brand, SHELL},
    terminals::Foreground,
};
use zenterm_core::naming::{self, abbreviating_home};

/// What runs in a pane: its chip and the name its header reads.
#[derive(Clone, Debug, PartialEq)]
pub struct Running {
    pub brand: Brand,
    pub name: String,
}

/// What runs where `front` is in front, as the Mac's `AgentPanes.running`: a reporting agent by its own name, since
/// some run under a runtime, else the program by its arguments.
pub fn running(agent: Option<&str>, front: Option<&Foreground>) -> Running {
    if let Some(app) = agent.filter(|app| !app.is_empty()) {
        return Running {
            brand: Brand::of_agent(app),
            name: app.to_string(),
        };
    }
    let argv = front.map_or(&[][..], |front| front.argv.as_slice());
    Running {
        brand: if argv.is_empty() {
            SHELL
        } else {
            Brand::of_command(argv)
        },
        name: program_name(front),
    }
}

fn program_name(front: Option<&Foreground>) -> String {
    let Some(front) = front else {
        return "shell".into();
    };
    let reported = naming::Foreground {
        name: &front.name,
        argv: &front.argv,
        at_shell: front.shell,
    };
    let first = front
        .argv
        .first()
        .and_then(|first| naming::program_name(first));
    naming::running_program(&reported)
        .or(first)
        .unwrap_or_else(|| if front.shell { "shell" } else { "program" }.into())
}

/// What a pane's header reads: its name, the one it was given or what runs there, then its folder with `home` as `~`.
#[derive(Clone, Debug, PartialEq)]
pub struct Header {
    pub name: String,
    pub path: Option<String>,
}

pub fn header(
    named: Option<&str>,
    running: &Running,
    folder: Option<&str>,
    home: Option<&str>,
) -> Header {
    Header {
        name: named
            .filter(|name| !name.is_empty())
            .map_or_else(|| running.name.clone(), str::to_string),
        path: folder.map(|folder| {
            home.map_or_else(
                || folder.to_string(),
                |home| abbreviating_home(folder, home),
            )
        }),
    }
}

#[cfg(test)]
#[path = "identity_tests.rs"]
mod tests;
