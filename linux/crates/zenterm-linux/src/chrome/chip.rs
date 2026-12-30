// A process chip: a program's mark on a rounded tile in its brand's colors, or the theme's in its icon style. Ported from `IconBadge.swift` and `ChipSheen.swift`.

use super::brand::{Brand, Look};
use gtk4::prelude::*;
use zenterm_core::{
    config::IconStyle,
    theme::{ChromeTheme, InkLevel, Rgb, Rgba, StructuralFill, WHITE_GLYPH},
    tokens::IconBadgeSize,
};

/// What a chip draws: its tile, its glyph's color (none for artwork, which keeps its own), its opacity and its edge.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Paint {
    pub fill: Rgba,
    pub glyph: Option<Rgba>,
    pub alpha: f64,
    /// The edge, for a tile that does not stand off the shell by itself or sits on a dark theme.
    pub edge: Option<Rgba>,
    /// The sheen's shade at the chip's foot.
    pub foot: f64,
}

// A light theme's foot shades. The full one reads as dirt there: most over a hue, less over a pale chip.
const CHIP_FOOT: f64 = 0.15;
const LIGHT_PALE_CHIP_FOOT: f64 = 0.1;
const LIGHT_HUE_CHIP_FOOT: f64 = 0.05;
const SHEEN_LIGHT: f64 = 0.15;
// Degrees the light leans left of straight above.
const SHEEN_TILT: f64 = 12.;
const SHEEN_STOPS: [f64; 4] = [0., 0.45, 0.5, 1.];

/// How `brand`'s chip paints in `style` on `theme`.
pub fn paint(brand: &Brand, style: IconStyle, theme: &ChromeTheme) -> Paint {
    let raised = theme.chip_raised;
    let tile = |fill: Rgb, glyph: Option<Rgba>, alpha| {
        lay(
            theme,
            fill.with_alpha(1.),
            glyph,
            alpha,
            theme.stands_off_shell(fill),
        )
    };
    let look = brand.look;
    match look {
        Look::Brand { fill, glyph } => return tile(fill, Some(glyph.with_alpha(1.)), 1.),
        Look::Artwork { fill } => return tile(fill, None, 1.),
        _ => {}
    }
    let alpha = if look == Look::Faint {
        theme.ink_alpha(InkLevel::Faint)
    } else {
        1.
    };
    let ink = theme.ink(if look == Look::Muted {
        InkLevel::Muted
    } else {
        InkLevel::Normal
    });
    let hue = match look {
        Look::Warning => Some(theme.warning),
        _ => look.hue(theme.accent_slot).map(|slot| theme.hue(slot)),
    };
    let pale = |fill: Rgba, glyph| lay(theme, fill, Some(glyph), alpha, false);
    match style {
        IconStyle::Neutral => {
            let kept = matches!(look, Look::Warning | Look::Accent)
                .then_some(hue)
                .flatten();
            return pale(
                raised.with_alpha(1.),
                kept.map_or(ink, |h| h.with_alpha(1.)),
            );
        }
        IconStyle::Solid => {
            let deep = match look {
                Look::Warning => Some(theme.deepened_warning),
                _ => brand
                    .solid_hue(theme.accent_slot)
                    .map(|s| theme.deepened(s)),
            };
            if let Some(deep) = deep {
                return tile(deep, Some(WHITE_GLYPH.with_alpha(1.)), alpha);
            }
        }
        IconStyle::Tinted => {}
    }
    match hue {
        Some(hue) => {
            let tint = theme.tint(hue, ChromeTheme::BADGE_TINT);
            pale(
                ChromeTheme::surface(tint, raised.with_alpha(1.)),
                hue.with_alpha(1.),
            )
        }
        None => pale(raised.with_alpha(1.), ink),
    }
}

fn lay(
    theme: &ChromeTheme,
    fill: Rgba,
    glyph: Option<Rgba>,
    alpha: f64,
    stands_alone: bool,
) -> Paint {
    let edged = theme.is_dark || !stands_alone;
    let foot = match (theme.is_dark, edged) {
        (true, _) => CHIP_FOOT,
        (false, true) => LIGHT_PALE_CHIP_FOOT,
        (false, false) => LIGHT_HUE_CHIP_FOOT,
    };
    Paint {
        fill,
        glyph,
        alpha,
        edge: edged.then(|| theme.structural(StructuralFill::Border)),
        foot,
    }
}

/// The sheen's CSS angle and its four stops, each a color and its share of the gradient line.
// CSS runs a square's gradient line corner to corner along the angle, longer than the Mac's side-long line.
pub fn sheen(foot: f64) -> (f64, [(Rgba, f64); 4]) {
    let tilt = SHEEN_TILT.to_radians();
    let colors = [
        Rgb::WHITE.with_alpha(SHEEN_LIGHT),
        Rgb::WHITE.with_alpha(0.),
        Rgb::BLACK.with_alpha(0.),
        Rgb::BLACK.with_alpha(foot),
    ];
    let reach = tilt.sin().abs() + tilt.cos().abs();
    let stops = SHEEN_STOPS.map(|t| 0.5 + (t - 0.5) / reach);
    (
        180. - SHEEN_TILT,
        [0, 1, 2, 3].map(|i| (colors[i], stops[i])),
    )
}

/// The class each size's stylesheet rule names.
pub fn size_class(size: IconBadgeSize) -> &'static str {
    match size {
        IconBadgeSize::Small => "small",
        IconBadgeSize::Regular => "regular",
        IconBadgeSize::Large => "large",
    }
}

/// A chip at `size` showing the shell's mark.
pub fn new(size: IconBadgeSize) -> gtk4::Image {
    let chip = gtk4::Image::new();
    chip.add_css_class("chip");
    chip.add_css_class(size_class(size));
    chip.set_halign(gtk4::Align::Center);
    chip.set_valign(gtk4::Align::Center);
    show(&chip, size, super::brand::SHELL);
    chip
}

/// Shows `brand` on `chip`, whose stylesheet class paints it in the configured style.
pub fn show(chip: &gtk4::Image, size: IconBadgeSize, brand: Brand) {
    let paint = format!("paint-{}", brand.paint());
    let icon = brand.icon();
    if chip.icon_name().as_deref() == Some(icon.as_str()) && chip.has_css_class(&paint) {
        return;
    }
    for class in chip.css_classes() {
        if class.starts_with("paint-") {
            chip.remove_css_class(&class)
        }
    }
    chip.add_css_class(&paint);
    chip.set_icon_name(Some(&icon));
    chip.set_pixel_size(glyph_side(size, &brand));
    chip.update_property(&[gtk4::accessible::Property::Label(brand.name)]);
}

/// The glyph's side in pixels: the size's glyph box at the mark's own scale.
pub fn glyph_side(size: IconBadgeSize, brand: &Brand) -> i32 {
    (f64::from(size.image_side()) * brand.scale()).round() as i32
}

#[cfg(test)]
#[path = "chip_tests.rs"]
mod tests;
