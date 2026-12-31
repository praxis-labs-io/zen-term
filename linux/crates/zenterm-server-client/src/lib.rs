//! Client for `zenterm-server connect`: JSON-RPC on channel 0 and one byte stream per attached terminal.

mod attachment;
mod client;
mod display;
mod error;
mod events;
mod executable;
mod frame;
mod grids;
mod link;
mod state;
mod stream;

pub use attachment::{AttachRequest, AttachmentEvent, Ending, SizeOwner, Stop, TerminalAttachment};
pub use client::{
    Document, FolderStamp, Foreground, MachineInfo, RunRequest, STARTED_BY, ServerClient, ServerLaunch,
    Terminal,
};
pub use display::{Color, ViewerDisplay};
pub use error::ServerError;
pub use events::{EventSubscription, Notice, ServerEvent};
pub use executable::{EXECUTABLE_OVERRIDE, resolve_executable};
pub use frame::{MAX_HELLO_LINE, MAX_PAYLOAD};
pub use grids::{AttachmentGrids, FeedRefusal, Grid, GridGate, SurfaceGrid};

#[cfg(test)]
mod tests;
