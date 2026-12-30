use super::*;
use crate::chrome::brand::{self, Purpose};
use zenterm_core::theme::{AccentSlot, TerminalTheme};

fn ink() -> ChromeTheme {
    ChromeTheme::derive(&TerminalTheme::zen_ink(), None)
}

fn paper() -> ChromeTheme {
    ChromeTheme::derive(&TerminalTheme::zen_paper(), None)
}

fn look(look: Look) -> Brand {
    Brand::paints()
        .into_iter()
        .find(|brand| brand.look == look)
        .unwrap()
}

const STYLES: [IconStyle; 3] = [IconStyle::Solid, IconStyle::Tinted, IconStyle::Neutral];

#[test]
fn a_brand_keeps_its_own_colors_in_every_style_and_theme() {
    let claude = Brand::of_agent("claude");
    for theme in [ink(), paper()] {
        for style in STYLES {
            let paint = paint(&claude, style, &theme);
            assert_eq!(paint.fill, Rgb::new(0xD9, 0x77, 0x57).with_alpha(1.));
            assert_eq!(paint.glyph, Some(Rgb::WHITE.with_alpha(1.)));
        }
    }
    let gemini = paint(&Brand::of_agent("gemini"), IconStyle::Neutral, &ink());
    assert_eq!(gemini.glyph, None);
}

#[test]
fn solid_puts_a_white_glyph_on_the_deepened_hue() {
    let theme = ink();
    let tab = look(Look::Purpose(Purpose::Tab));
    let solid = paint(&tab, IconStyle::Solid, &theme);
    assert_eq!(solid.fill, theme.deepened(AccentSlot::Cyan).with_alpha(1.));
    assert_eq!(solid.glyph, Some(WHITE_GLYPH.with_alpha(1.)));
    let build = Brand::of_program("make").unwrap();
    let kind = paint(&build, IconStyle::Solid, &theme);
    assert_eq!(kind.fill, theme.deepened(AccentSlot::Yellow).with_alpha(1.));
    let warning = paint(&look(Look::Warning), IconStyle::Solid, &theme);
    assert_eq!(warning.fill, theme.deepened_warning.with_alpha(1.));
    let shell = paint(&brand::SHELL, IconStyle::Solid, &theme);
    assert_eq!(shell.fill, theme.chip_raised.with_alpha(1.));
    assert_eq!(shell.glyph, Some(theme.ink(InkLevel::Normal)));
}

#[test]
fn tinted_lays_a_soft_hue_under_the_full_hue_and_leaves_kinds_neutral() {
    let theme = paper();
    let tab = paint(
        &look(Look::Purpose(Purpose::Tab)),
        IconStyle::Tinted,
        &theme,
    );
    let cyan = theme.hue(AccentSlot::Cyan);
    let tint = theme.tint(cyan, ChromeTheme::BADGE_TINT);
    assert_eq!(
        tab.fill,
        ChromeTheme::surface(tint, theme.chip_raised.with_alpha(1.))
    );
    assert_eq!(tab.glyph, Some(cyan.with_alpha(1.)));
    let build = paint(
        &Brand::of_program("make").unwrap(),
        IconStyle::Tinted,
        &theme,
    );
    assert_eq!(build.fill, theme.chip_raised.with_alpha(1.));
    assert_eq!(build.glyph, Some(theme.ink(InkLevel::Normal)));
}

#[test]
fn neutral_drops_every_hue_but_a_warning_or_running_modes_glyph() {
    let theme = ink();
    let raised = theme.chip_raised.with_alpha(1.);
    for purpose in [
        Purpose::Workspace,
        Purpose::Tab,
        Purpose::Pane,
        Purpose::Window,
    ] {
        let chip = paint(&look(Look::Purpose(purpose)), IconStyle::Neutral, &theme);
        assert_eq!(
            (chip.fill, chip.glyph),
            (raised, Some(theme.ink(InkLevel::Normal)))
        );
    }
    let warning = paint(&look(Look::Warning), IconStyle::Neutral, &theme);
    assert_eq!(
        (warning.fill, warning.glyph),
        (raised, Some(theme.warning.with_alpha(1.)))
    );
    let accent = paint(&look(Look::Accent), IconStyle::Neutral, &theme);
    assert_eq!(accent.glyph, Some(theme.accent.with_alpha(1.)));
    let muted = paint(&look(Look::Muted), IconStyle::Neutral, &theme);
    assert_eq!(muted.glyph, Some(theme.ink(InkLevel::Muted)));
}

#[test]
fn a_group_hue_follows_a_themes_own_accent() {
    let terminal = TerminalTheme::zen_ink();
    let theme = ChromeTheme::derive(&terminal, Some(AccentSlot::Cyan));
    let tab = paint(&look(Look::Purpose(Purpose::Tab)), IconStyle::Solid, &theme);
    assert_eq!(tab.fill, theme.deepened(AccentSlot::Magenta).with_alpha(1.));
    let workspace = paint(
        &look(Look::Purpose(Purpose::Workspace)),
        IconStyle::Tinted,
        &theme,
    );
    assert_eq!(
        workspace.glyph,
        Some(theme.hue(AccentSlot::Cyan).with_alpha(1.))
    );
    let gray = ChromeTheme::derive(&terminal, Some(AccentSlot::White));
    let workspace = paint(
        &look(Look::Purpose(Purpose::Workspace)),
        IconStyle::Solid,
        &gray,
    );
    assert_eq!(workspace.fill, gray.chip_raised.with_alpha(1.));
}

#[test]
fn a_faint_chip_fades_to_the_faint_ink() {
    for theme in [ink(), paper()] {
        for style in STYLES {
            let faint = paint(&look(Look::Faint), style, &theme);
            assert_eq!(faint.alpha, theme.ink_alpha(InkLevel::Faint));
            assert_eq!(paint(&look(Look::Muted), style, &theme).alpha, 1.);
        }
    }
}

#[test]
fn a_light_theme_drops_the_edge_and_shade_under_a_tile_that_stands_off_the_shell() {
    let theme = paper();
    let claude = paint(&Brand::of_agent("claude"), IconStyle::Solid, &theme);
    assert_eq!((claude.edge, claude.foot), (None, LIGHT_HUE_CHIP_FOOT));
    let shell = paint(&brand::SHELL, IconStyle::Solid, &theme);
    let edge = Some(theme.structural(StructuralFill::Border));
    assert_eq!((shell.edge, shell.foot), (edge, LIGHT_PALE_CHIP_FOOT));
    let dark = ink();
    let claude = paint(&Brand::of_agent("claude"), IconStyle::Solid, &dark);
    let edge = Some(dark.structural(StructuralFill::Border));
    assert_eq!((claude.edge, claude.foot), (edge, CHIP_FOOT));
}

#[test]
fn the_sheen_leans_twelve_degrees_and_spans_the_macs_side_long_line() {
    let (angle, stops) = sheen(CHIP_FOOT);
    assert_eq!(angle, 168.);
    let reach = 12f64.to_radians().sin() + 12f64.to_radians().cos();
    assert!((stops[0].1 - (0.5 - 0.5 / reach)).abs() < 1e-9);
    assert_eq!(stops[2].1, 0.5);
    assert_eq!(stops[0].0, Rgb::WHITE.with_alpha(0.15));
    assert_eq!(stops[3].0, Rgb::BLACK.with_alpha(CHIP_FOOT));
}

#[test]
fn a_marks_scale_sizes_its_glyph_in_the_chip() {
    let small = IconBadgeSize::Small;
    assert_eq!(glyph_side(small, &brand::SHELL), 11);
    assert_eq!(glyph_side(small, &Brand::of_agent("claude")), 9);
    assert_eq!(glyph_side(small, &Brand::of_program("go").unwrap()), 11);
    assert_eq!(glyph_side(small, &Brand::of_program("pnpm").unwrap()), 8);
}
