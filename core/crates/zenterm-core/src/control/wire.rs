use serde::Serialize;

use crate::control::request::ControlCommand;

/// Framing constants and canonical line encoding shared by the control socket and `zen`.
pub struct ControlWire;

#[derive(Debug, Clone, PartialEq, Eq)]
#[cfg_attr(feature = "ffi", derive(uniffi::Error))]
pub enum ControlCoreError {
    InvalidJson { message: String },
}

impl std::fmt::Display for ControlCoreError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Self::InvalidJson { message } => write!(f, "invalid control JSON: {message}"),
        }
    }
}

impl std::error::Error for ControlCoreError {}

impl ControlWire {
    pub const VERSION: i64 = 1;
    pub const MAX_LINE_LENGTH: usize = 64 * 1024;
    pub const MAX_PAGE_MESSAGE_BYTES: usize = 16 * 1024;
    pub const LONGEST_REPLY_WAIT: i64 = 300;
    pub const DEFAULT_PANE_WAIT: i64 = 90;
    pub const LONGEST_PANE_WAIT: i64 = 600;
    pub const EXIT_LINES: usize = 40;
    pub const ANSWER_MARGIN: i64 = 5;
    pub const LONGEST_LOGIN_ANSWER: i64 = 600;

    /// Returns whether `cmd` sets its own deadline past `LONGEST_REPLY_WAIT`.
    pub const fn sets_own_deadline(cmd: ControlCommand) -> bool {
        matches!(cmd, ControlCommand::SshAskpass | ControlCommand::PageWait)
    }

    /// Returns the maximum reply wait in seconds for `cmd`.
    pub const fn answer_wait(cmd: ControlCommand) -> i64 {
        match cmd {
            ControlCommand::SshAskpass => Self::LONGEST_LOGIN_ANSWER + Self::ANSWER_MARGIN,
            ControlCommand::PageWait => Self::LONGEST_PANE_WAIT + Self::ANSWER_MARGIN,
            _ => Self::LONGEST_REPLY_WAIT,
        }
    }

    /// Encodes `value` as one sorted-key, unescaped-slash UTF-8 JSON line terminated by `\n`.
    pub fn line<T: Serialize>(value: &T) -> Result<Vec<u8>, ControlCoreError> {
        let mut json_value =
            serde_json::to_value(value).map_err(|err| ControlCoreError::InvalidJson {
                message: err.to_string(),
            })?;
        normalize_whole_floats(&mut json_value);
        Self::encode_value(&json_value)
    }

    /// Canonicalizes arbitrary JSON bytes into a sorted-key newline-terminated wire line.
    pub fn canonical_line(json: &[u8]) -> Result<Vec<u8>, ControlCoreError> {
        let value = deserialize_value_unbounded(json)?;
        Self::encode_value(&value)
    }

    fn encode_value(value: &serde_json::Value) -> Result<Vec<u8>, ControlCoreError> {
        let mut bytes = serde_json::to_vec(value).map_err(|err| ControlCoreError::InvalidJson {
            message: err.to_string(),
        })?;
        bytes.push(b'\n');
        Ok(bytes)
    }
}

fn normalize_whole_floats(value: &mut serde_json::Value) {
    match value {
        serde_json::Value::Number(num) => {
            if let Some(f) = num.as_f64()
                && !num.is_i64()
                && !num.is_u64()
                && f.is_finite()
                && f.fract() == 0.0
                && f.abs() < 1e15
            {
                *num = serde_json::Number::from(f as i64);
            }
        }
        serde_json::Value::Array(items) => {
            for item in items {
                normalize_whole_floats(item);
            }
        }
        serde_json::Value::Object(map) => {
            for val in map.values_mut() {
                normalize_whole_floats(val);
            }
        }
        _ => {}
    }
}

pub(crate) fn deserialize_value_unbounded(
    json: &[u8],
) -> Result<serde_json::Value, ControlCoreError> {
    let mut de = serde_json::Deserializer::from_slice(json);
    de.disable_recursion_limit();
    serde::Deserialize::deserialize(&mut de).map_err(|err| ControlCoreError::InvalidJson {
        message: err.to_string(),
    })
}
