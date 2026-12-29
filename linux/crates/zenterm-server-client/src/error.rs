use std::fmt;

/// Why a call to zen-server failed.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum ServerError {
    /// The server speaks another protocol generation than this client.
    UnsupportedGeneration { client: u32, server: Option<u32> },
    /// `zenterm-server connect` did not start or ended before it answered hello.
    LaunchFailed(String),
    /// The connection dropped before the reply came.
    Disconnected,
    /// The connection was closed by its owner.
    Closed,
    /// The server gave no reply in time, so whether the call took effect is unknown.
    TimedOut { method: String, seconds: u64 },
    /// The request is over the protocol's 16 MiB frame limit.
    Oversized { bytes: usize },
    /// The server refused the call with its stable error `kind`, such as `not_found`.
    Refused {
        kind: String,
        message: String,
        removed: bool,
    },
    /// The server answered with something this client cannot read.
    MalformedReply(String),
}

impl fmt::Display for ServerError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::UnsupportedGeneration { client, server } => match server {
                Some(server) => write!(
                    f,
                    "zen-server speaks protocol generation {server}, and this client speaks generation {client}"
                ),
                None => write!(f, "zen-server does not speak protocol generation {client}"),
            },
            Self::LaunchFailed(detail) => write!(f, "zen-server did not start: {detail}"),
            Self::Disconnected => f.write_str("the connection to zen-server dropped"),
            Self::Closed => f.write_str("the connection to zen-server is closed"),
            Self::TimedOut { method, seconds } => {
                write!(
                    f,
                    "zen-server did not answer {method} within {seconds} seconds"
                )
            }
            Self::Oversized { bytes } => {
                write!(
                    f,
                    "the request is {bytes} bytes, over zen-server's 16 MiB limit"
                )
            }
            Self::Refused { kind, message, .. } => {
                write!(f, "zen-server refused the call ({kind}): {message}")
            }
            Self::MalformedReply(detail) => {
                write!(
                    f,
                    "zen-server sent a reply this client cannot read: {detail}"
                )
            }
        }
    }
}

impl std::error::Error for ServerError {}
