use crate::{Grid, ServerError};

/// The largest payload one frame carries.
pub const MAX_PAYLOAD: usize = 16 << 20;
/// The longest plain hello line the client reads before framed mode.
pub const MAX_HELLO_LINE: usize = 64 << 10;
pub(crate) const HEADER: usize = 9;

#[repr(u8)]
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum Kind {
    Data = 0,
    Credit = 1,
    Close = 2,
    Resize = 3,
    Focus = 4,
    Facts = 5,
    AutomaticInput = 6,
    Shown = 7,
    SizedBy = 8,
}

impl Kind {
    pub fn of(raw: u8) -> Option<Self> {
        Some(match raw {
            0 => Self::Data,
            1 => Self::Credit,
            2 => Self::Close,
            3 => Self::Resize,
            4 => Self::Focus,
            5 => Self::Facts,
            6 => Self::AutomaticInput,
            7 => Self::Shown,
            8 => Self::SizedBy,
            _ => return None,
        })
    }
}

// One framed-mode message: `u32le channel | u8 kind | u32le length | payload`.
#[derive(Clone, Debug, PartialEq, Eq)]
pub(crate) struct Frame {
    pub channel: u32,
    pub kind: u8,
    pub payload: Vec<u8>,
}

impl Frame {
    pub fn new(channel: u32, kind: Kind, payload: Vec<u8>) -> Self {
        Self {
            channel,
            kind: kind as u8,
            payload,
        }
    }

    pub fn credit(channel: u32, bytes: usize) -> Self {
        let bytes = u32::try_from(bytes).unwrap_or(u32::MAX);
        Self::new(channel, Kind::Credit, bytes.to_le_bytes().to_vec())
    }

    pub fn resize(channel: u32, grid: Grid) -> Self {
        let mut payload = grid.columns.to_le_bytes().to_vec();
        payload.extend(grid.rows.to_le_bytes());
        Self::new(channel, Kind::Resize, payload)
    }

    pub fn grid(&self) -> Option<Grid> {
        let &[c0, c1, r0, r1] = &self.payload[..] else {
            return None;
        };
        Some(Grid {
            columns: u16::from_le_bytes([c0, c1]),
            rows: u16::from_le_bytes([r0, r1]),
        })
    }

    pub fn encode(&self) -> Result<Vec<u8>, ServerError> {
        if self.payload.len() > MAX_PAYLOAD {
            return Err(ServerError::Oversized {
                bytes: self.payload.len(),
            });
        }
        let mut out = Vec::with_capacity(HEADER + self.payload.len());
        out.extend(self.channel.to_le_bytes());
        out.push(self.kind);
        out.extend((self.payload.len() as u32).to_le_bytes());
        out.extend(&self.payload);
        Ok(out)
    }

    pub fn decode(bytes: &[u8]) -> Result<Option<(Self, usize)>, ServerError> {
        if bytes.len() < HEADER {
            return Ok(None);
        }
        let channel = u32::from_le_bytes([bytes[0], bytes[1], bytes[2], bytes[3]]);
        let length = u32::from_le_bytes([bytes[5], bytes[6], bytes[7], bytes[8]]) as usize;
        if length > MAX_PAYLOAD {
            return Err(ServerError::MalformedReply(format!(
                "frame of {length} bytes"
            )));
        }
        let end = HEADER + length;
        if bytes.len() < end {
            return Ok(None);
        }
        let frame = Self {
            channel,
            kind: bytes[4],
            payload: bytes[HEADER..end].to_vec(),
        };
        Ok(Some((frame, end)))
    }
}

pub(crate) fn hello_line(bytes: &[u8]) -> Result<Option<usize>, ServerError> {
    let scan = &bytes[..bytes.len().min(MAX_HELLO_LINE)];
    match scan.iter().position(|&byte| byte == b'\n') {
        Some(length) => Ok(Some(length)),
        None if bytes.len() < MAX_HELLO_LINE => Ok(None),
        None => Err(ServerError::MalformedReply(
            "hello reply exceeds 64 KiB".to_string(),
        )),
    }
}
