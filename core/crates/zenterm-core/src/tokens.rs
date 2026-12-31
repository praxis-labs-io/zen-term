//! The chrome's space, shape, type and motion tokens, ported from `ChromeMetrics.swift`, `ChromeType.swift` and `Motion*.swift`.

pub mod motion;

/// Gaps, insets and padding, in pixels.
pub struct Spacing;

impl Spacing {
    pub const S2: i32 = 2;
    pub const S4: i32 = 4;
    pub const S6: i32 = 6;
    pub const S8: i32 = 8;
    pub const S10: i32 = 10;
    pub const S12: i32 = 12;
    pub const S16: i32 = 16;
    pub const S20: i32 = 20;
    pub const S24: i32 = 24;
    pub const S32: i32 = 32;
    /// A control's horizontal padding.
    pub const CONTROL_INSET: i32 = Self::S10;
    /// The gap between a modal's sections.
    pub const MODAL_SECTION_GAP: i32 = Self::S12;
    /// The gap between sections in the main sidebar.
    pub const NAV_SECTION_GAP: i32 = Self::S24;
    /// The smaller gap before Machines and Support in Settings.
    pub const SETTINGS_NAV_SECTION_GAP: i32 = Self::S16;
    /// A modal's padding.
    pub const MODAL_INSETS: Insets = Insets {
        top: Self::S16,
        left: Self::S20,
        bottom: Self::S16,
        right: Self::S20,
    };
}

/// Fixed window layout.
pub struct WindowMetrics;

impl WindowMetrics {
    /// The margin between the window's edge and its sidebar, panes and footer.
    pub const WINDOW_GUTTER: i32 = Spacing::S8;
    pub const FOOTER_GAP: i32 = Spacing::S8;
}

/// Space on each edge of a box.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Insets {
    pub top: i32,
    pub left: i32,
    pub bottom: i32,
    pub right: i32,
}

/// Control and row heights. `CONTROL` is the standard control or row.
pub struct Height;

impl Height {
    pub const XS: i32 = 20;
    pub const SM: i32 = 24;
    pub const CONTROL: i32 = 28;
    pub const LG: i32 = 32;
    pub const XL: i32 = 48;
    /// The minimum height for a Settings row.
    pub const SETTINGS_ROW: i32 = 40;
    pub const SETTINGS_PREVIEW: i32 = 48;
}

/// Icon point sizes, and the box an icon sits in beside a label.
pub struct Icon;

impl Icon {
    pub const XS: i32 = 10;
    pub const SM: i32 = 12;
    pub const MD: i32 = 14;
    pub const SLOT: i32 = 18;
    pub const XL: i32 = 24;

    /// The side of the 24-unit Lucide box that draws the mark an SF Symbol at `point` draws on the Mac.
    pub const fn lucide_box(point: i32) -> i32 {
        (point * LUCIDE_BOX_PER_POINT_PERCENT + 50) / 100
    }
}

// The Mac's `plus` at 12 pt medium draws 9.8 pt and Lucide's covers 15.75 of 24 units, so a box of 1.25 per point draws the same mark.
const LUCIDE_BOX_PER_POINT_PERCENT: i32 = 125;

/// A Settings or form control's width, and a pane header's title and address bounds.
pub struct ControlWidth;

impl ControlWidth {
    pub const NUMBER: i32 = 64;
    pub const STEPPER_VALUE: i32 = 56;
    pub const STEPPER_MAX: i32 = 112;
    pub const TEXT: i32 = 200;
    pub const LIST: i32 = 220;
    pub const FONT_FAMILY: i32 = 260;
    pub const EMPTY_STATE_MESSAGE: i32 = 300;
    pub const PANE_TITLE_MIN: i32 = 48;
    pub const PANE_TITLE_MAX: i32 = 160;
    pub const PANE_ADDRESS_MIN: i32 = 120;
    /// A tab chip's widest, past which its name is cut off at the end: `TabChip.maxChipWidth` on the Mac.
    pub const TAB_TITLE_MAX: i32 = 220;
}

/// Where a state shown in place of a pane's content wraps its message.
pub struct PaneState;

impl PaneState {
    pub const MESSAGE_WIDTH: i32 = 280;
}

/// A modal's or palette's width, and the Settings card's height.
pub struct Modal;

impl Modal {
    pub const COMPACT: i32 = 380;
    pub const STANDARD: i32 = 460;
    pub const PALETTE: i32 = 560;
    pub const WIDE: i32 = 640;
    pub const SETTINGS_HEIGHT: i32 = 440;
}

/// Corner radii.
pub struct Radius;

impl Radius {
    /// A keycap, and inline code.
    pub const INLINE: i32 = 4;
    /// Controls, rows and tooltips.
    pub const CONTROL: i32 = 8;
    /// Cards, popovers and floats.
    pub const SURFACE: i32 = 12;
    pub const TILE: i32 = 16;

    /// A fully rounded end for a view `height` tall.
    pub fn capsule(height: f64) -> f64 {
        height / 2.0
    }

    /// A process chip's app-icon corner: a fixed radius rounds a 16px chip nearly into a circle.
    pub fn icon(side: f64) -> f64 {
        side * 0.225
    }
}

/// A scroller's lane and knob.
pub struct Scroller;

impl Scroller {
    pub const LANE: i32 = 12;
    pub const KNOB: i32 = 5;
    pub const KNOB_ENGAGED: i32 = 7;
    pub const END_INSET: i32 = Spacing::S2;
}

/// Border widths.
pub struct Border;

impl Border {
    /// Every border, edge and focus ring.
    pub const WIDTH: i32 = 1;
    /// A focused pane while another pane or drawer shares the screen.
    pub const PANE_FOCUS: i32 = 2;
}

/// A process chip's size: `IconBadge.Size` on the Mac.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum IconBadgeSize {
    Small,
    Regular,
    Large,
}

impl IconBadgeSize {
    pub const ALL: [IconBadgeSize; 3] = [Self::Small, Self::Regular, Self::Large];

    /// The chip's square side.
    pub const fn side(self) -> i32 {
        match self {
            Self::Small => 16,
            Self::Regular => 28,
            Self::Large => Height::XL,
        }
    }

    /// The glyph's square side inside the chip, before a process's own scale.
    pub const fn image_side(self) -> i32 {
        match self {
            Self::Small => 10,
            Self::Regular => 16,
            Self::Large => Height::CONTROL,
        }
    }

    pub fn radius(self) -> f64 {
        Radius::icon(f64::from(self.side()))
    }
}

/// A font weight, as CSS numbers it.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum Weight {
    Regular,
    Medium,
    Semibold,
}

impl Weight {
    pub const fn css(self) -> u16 {
        match self {
            Self::Regular => 400,
            Self::Medium => 500,
            Self::Semibold => 600,
        }
    }
}

/// A text role: `ChromeType.Role` on the Mac.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum TypeRole {
    /// The largest heading on a surface.
    Display,
    /// A card, modal or section title.
    Title,
    /// Default text.
    Body,
    /// Secondary text and button labels.
    Small,
    /// Details, notes and counts.
    Caption,
}

impl TypeRole {
    pub const ALL: [TypeRole; 5] = [
        Self::Display,
        Self::Title,
        Self::Body,
        Self::Small,
        Self::Caption,
    ];

    pub const fn size(self) -> i32 {
        match self {
            Self::Display => 22,
            Self::Title => 15,
            Self::Body => 13,
            Self::Small => 12,
            Self::Caption => 11,
        }
    }

    pub const fn weight(self) -> Weight {
        match self {
            Self::Display | Self::Title => Weight::Semibold,
            Self::Body | Self::Small | Self::Caption => Weight::Regular,
        }
    }
}

/// A section heading or field caption: caption size at medium weight.
pub const SECTION_LABEL: (TypeRole, Weight) = (TypeRole::Caption, Weight::Medium);

/// A rendered Markdown page's type and measures, which only a page's stylesheet reads.
pub struct Reading;

impl Reading {
    pub const HEADING: i32 = 30;
    pub const SUBHEADING: i32 = 17;
    pub const TABLE: i32 = 14;
    /// Letter spacing, in em.
    pub const TRACKING: f64 = -0.02;
    pub const COLUMN: i32 = 700;
    pub const DIAGRAM: i32 = 1040;
    pub const SECTION_GAP: i32 = 40;
    pub const CELL: i32 = 160;
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn spacing_and_window_layout_match_chrome_metrics() {
        assert_eq!(
            [
                Spacing::S2,
                Spacing::S4,
                Spacing::S6,
                Spacing::S8,
                Spacing::S10,
                Spacing::S12,
                Spacing::S16,
                Spacing::S20,
                Spacing::S24,
                Spacing::S32
            ],
            [2, 4, 6, 8, 10, 12, 16, 20, 24, 32]
        );
        assert_eq!(
            [
                Spacing::CONTROL_INSET,
                Spacing::MODAL_SECTION_GAP,
                Spacing::NAV_SECTION_GAP,
                Spacing::SETTINGS_NAV_SECTION_GAP
            ],
            [10, 12, 24, 16]
        );
        assert_eq!(
            Spacing::MODAL_INSETS,
            Insets {
                top: 16,
                left: 20,
                bottom: 16,
                right: 20
            }
        );
        assert_eq!(
            [WindowMetrics::WINDOW_GUTTER, WindowMetrics::FOOTER_GAP],
            [8, 8]
        );
    }

    #[test]
    fn sizes_match_chrome_metrics() {
        assert_eq!(
            [
                Height::XS,
                Height::SM,
                Height::CONTROL,
                Height::LG,
                Height::XL,
                Height::SETTINGS_ROW,
                Height::SETTINGS_PREVIEW
            ],
            [20, 24, 28, 32, 48, 40, 48]
        );
        assert_eq!(
            [Icon::XS, Icon::SM, Icon::MD, Icon::SLOT, Icon::XL],
            [10, 12, 14, 18, 24]
        );
        assert_eq!(
            [Icon::XS, Icon::SM, Icon::MD].map(Icon::lucide_box),
            [13, 15, 18]
        );
        assert_eq!(
            [
                ControlWidth::NUMBER,
                ControlWidth::STEPPER_VALUE,
                ControlWidth::STEPPER_MAX,
                ControlWidth::TEXT,
                ControlWidth::LIST,
                ControlWidth::FONT_FAMILY,
                ControlWidth::EMPTY_STATE_MESSAGE,
                ControlWidth::PANE_TITLE_MIN,
                ControlWidth::PANE_TITLE_MAX,
                ControlWidth::PANE_ADDRESS_MIN
            ],
            [64, 56, 112, 200, 220, 260, 300, 48, 160, 120]
        );
        assert_eq!(
            [
                Modal::COMPACT,
                Modal::STANDARD,
                Modal::PALETTE,
                Modal::WIDE,
                Modal::SETTINGS_HEIGHT
            ],
            [380, 460, 560, 640, 440]
        );
        assert_eq!(PaneState::MESSAGE_WIDTH, 280);
        assert_eq!(
            [
                Scroller::LANE,
                Scroller::KNOB,
                Scroller::KNOB_ENGAGED,
                Scroller::END_INSET
            ],
            [12, 5, 7, 2]
        );
        assert_eq!([Border::WIDTH, Border::PANE_FOCUS], [1, 2]);
    }

    #[test]
    fn radii_match_chrome_metrics() {
        assert_eq!(
            [
                Radius::INLINE,
                Radius::CONTROL,
                Radius::SURFACE,
                Radius::TILE
            ],
            [4, 8, 12, 16]
        );
        assert_eq!(Radius::capsule(28.0), 14.0);
        assert_eq!(Radius::icon(16.0), 3.6);
    }

    #[test]
    fn icon_badges_match_the_mac_sizes() {
        assert_eq!(IconBadgeSize::ALL.map(IconBadgeSize::side), [16, 28, 48]);
        assert_eq!(
            IconBadgeSize::ALL.map(IconBadgeSize::image_side),
            [10, 16, 28]
        );
        let radii = IconBadgeSize::ALL.map(IconBadgeSize::radius);
        for (radius, mac) in radii.into_iter().zip([3.6, 6.3, 10.8]) {
            assert!((radius - mac).abs() < 1e-12, "{radius}");
        }
    }

    #[test]
    fn type_roles_match_chrome_type() {
        assert_eq!(TypeRole::ALL.map(TypeRole::size), [22, 15, 13, 12, 11]);
        assert_eq!(
            TypeRole::ALL.map(TypeRole::weight),
            [
                Weight::Semibold,
                Weight::Semibold,
                Weight::Regular,
                Weight::Regular,
                Weight::Regular
            ]
        );
        assert_eq!(
            [Weight::Regular, Weight::Medium, Weight::Semibold].map(Weight::css),
            [400, 500, 600]
        );
        assert_eq!(SECTION_LABEL, (TypeRole::Caption, Weight::Medium));
    }
}
