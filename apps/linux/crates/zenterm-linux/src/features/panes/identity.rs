// What runs in a pane, for its header and its tab: the icon this app draws beside the name the core gives it.

use crate::chrome::{
    brand::{Brand, SHELL},
    terminals::Foreground,
};
use crate::features::tabs::names::foreground_facts;
use zenterm_core::naming::pane_program;

/// What runs in a pane: its chip and the name its header reads.
#[derive(Clone, Debug, PartialEq)]
pub struct Running {
    pub brand: Brand,
    pub name: String,
}

/// What runs where `front` is in front: a reporting agent by its own name, else the program by its arguments.
pub fn running(agent: Option<&str>, front: Option<&Foreground>) -> Running {
    let agent = agent.filter(|app| !app.is_empty());
    let argv = front.map_or(&[][..], |front| front.argv.as_slice());
    Running {
        brand: match agent {
            Some(app) => Brand::of_agent(app),
            None if argv.is_empty() => SHELL,
            None => Brand::of_command(argv),
        },
        name: pane_program(agent.map(str::to_string), front.map(foreground_facts)),
    }
}

#[cfg(test)]
#[path = "identity_tests.rs"]
mod tests;
