//! The values a setting accepts: a number's range, or the words a line may name.

use crate::theme::AccentSlot;

/// The numbers a setting takes. One outside is moved to the nearer end.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct ConfigRange {
    pub min: f64,
    pub max: f64,
}

const RANGES: [(&str, f64, f64); 12] = [
    ("font-size", 6.0, 32.0),
    ("cursor-thickness", 1.0, 12.0),
    ("scroll-multiplier", 0.1, 10.0),
    ("background-alpha", 0.0, 1.0),
    ("backdrop-alpha", 0.82, 1.0),
    ("pane-gap", 8.0, 24.0),
    ("bottom-drawer-fraction", 0.1, 0.9),
    ("right-drawer-fraction", 0.1, 0.9),
    ("drawer-resize-step", 4.0, 400.0),
    ("max-drawer-fraction", 0.3, 0.95),
    ("toast-duration", 1.0, 60.0),
    ("keep-awake-grace", 0.0, 600.0),
];

/// The range of the numeric setting `key`; None for any other key.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn config_range(key: &str) -> Option<ConfigRange> {
    RANGES
        .iter()
        .find(|(name, ..)| *name == key)
        .map(|&(_, min, max)| ConfigRange { min, max })
}

/// A setting that takes one of a few words, in the order Settings lists them.
pub(super) trait Words: Copy + PartialEq + 'static {
    const WORDS: &'static [(&'static str, Self)];

    fn named(word: &str) -> Option<Self> {
        Self::WORDS
            .iter()
            .find(|(name, _)| *name == word)
            .map(|(_, value)| *value)
    }

    fn word(self) -> &'static str {
        Self::WORDS
            .iter()
            .find(|(_, value)| *value == self)
            .map_or("", |(name, _)| name)
    }

    fn names() -> Vec<&'static str> {
        Self::WORDS.iter().map(|(name, _)| *name).collect()
    }
}

#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum CursorStyle {
    Block,
    Bar,
    Underline,
}

impl Words for CursorStyle {
    const WORDS: &'static [(&'static str, Self)] = &[
        ("block", Self::Block),
        ("bar", Self::Bar),
        ("underline", Self::Underline),
    ];
}

#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum TabBarPosition {
    Bottom,
    Top,
}

impl Words for TabBarPosition {
    const WORDS: &'static [(&'static str, Self)] = &[("bottom", Self::Bottom), ("top", Self::Top)];
}

/// How a process chip paints when its program has no brand colors.
#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum IconStyle {
    Solid,
    Tinted,
    Neutral,
}

impl Words for IconStyle {
    const WORDS: &'static [(&'static str, Self)] = &[
        ("solid", Self::Solid),
        ("tinted", Self::Tinted),
        ("neutral", Self::Neutral),
    ];
}

/// Whether the chrome animates: `System` follows the desktop's setting.
#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum ReduceMotion {
    System,
    On,
    Off,
}

impl Words for ReduceMotion {
    const WORDS: &'static [(&'static str, Self)] = &[
        ("system", Self::System),
        ("on", Self::On),
        ("off", Self::Off),
    ];
}

/// Whether a notice shows, and whether it leaves on its own.
#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum ToastDismissal {
    Off,
    Sticky,
    Auto,
}

impl Words for ToastDismissal {
    const WORDS: &'static [(&'static str, Self)] = &[
        ("off", Self::Off),
        ("sticky", Self::Sticky),
        ("auto", Self::Auto),
    ];
}

/// A button `hide-toolbar-buttons` can hide.
#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum ToolbarButton {
    NewTab,
    BottomDrawer,
    RightDrawer,
    Scratch,
    CommandPalette,
    KeepAwake,
    Settings,
}

impl Words for ToolbarButton {
    const WORDS: &'static [(&'static str, Self)] = &[
        ("new-tab", Self::NewTab),
        ("bottom-drawer", Self::BottomDrawer),
        ("right-drawer", Self::RightDrawer),
        ("scratch", Self::Scratch),
        ("command-palette", Self::CommandPalette),
        ("keep-awake", Self::KeepAwake),
        ("settings", Self::Settings),
    ];
}

macro_rules! export_tokens {
    ($($setting:ident),*) => {$(
        #[cfg_attr(feature = "ffi", uniffi::export)]
        impl $setting {
            /// The word a config line names this with.
            pub fn token(&self) -> String {
                self.word().to_string()
            }
        }
    )*};
}
export_tokens!(
    CursorStyle,
    TabBarPosition,
    IconStyle,
    ReduceMotion,
    ToastDismissal,
    ToolbarButton
);

const BATTERY_STOPS: [Option<u8>; 4] = [None, Some(5), Some(10), Some(20)];
const NEVER: &str = "never";

/// The battery percentages `keep-awake-battery-stop` takes, in the order Settings lists them. None is `never`.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn keep_awake_battery_stops() -> Vec<Option<u8>> {
    BATTERY_STOPS.to_vec()
}

pub(super) fn battery_stop(word: &str) -> Option<Option<u8>> {
    if word == NEVER {
        return Some(None);
    }
    let number: i64 = word.parse().ok()?;
    let stop = u8::try_from(number).ok().map(Some)?;
    BATTERY_STOPS.contains(&stop).then_some(stop)
}

/// The words a person reads for what a setting accepts.
pub(super) mod expected {
    use super::{AccentSlot, BATTERY_STOPS, NEVER, ToolbarButton, Words};

    pub const NUMBER: &str = "a number";
    pub const PALETTE_ACTION: &str = "an action in the command palette";

    pub fn boolean() -> String {
        one_of(&["true", "false"])
    }

    pub fn word<W: Words>() -> String {
        one_of(&W::names())
    }

    pub fn battery_stop() -> String {
        let stops = BATTERY_STOPS.map(|stop| stop.map_or(NEVER.to_string(), |n| n.to_string()));
        one_of(&stops.each_ref().map(String::as_str))
    }

    pub fn accent_slot() -> String {
        AccentSlot::ALL.map(AccentSlot::name).join(", ")
    }

    pub fn toolbar_button() -> String {
        ToolbarButton::names().join(", ")
    }

    fn one_of(words: &[&str]) -> String {
        match words {
            [first, second] => format!("{first} or {second}"),
            [first @ .., last] => format!("{}, or {last}", first.join(", ")),
            [] => String::new(),
        }
    }
}
