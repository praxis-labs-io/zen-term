use zenterm_core::{
    config::GeneralConfig,
    theme::{ChromeTheme, FillLevel, InkLevel, Rgb, StructuralFill},
};

// `ChromeTheme.badgeTint` and `inkBoost` on the Mac, which zenterm-core does not export.
const BADGE_TINT: f64 = 0.15 * 1.15;
// The Mac's `ChromeMetrics` and `ChromeType` tokens the GTK chrome draws with.
pub const WINDOW_GUTTER: i32 = 8;
pub const SIDEBAR_WIDTH: i32 = 220;
pub const HEIGHT_CONTROL: u32 = 28;
// `ChromeMetrics.Spacing.s4`, between the footer's buttons and between the tab bar's trailing controls.
pub const CONTROL_SPACING: i32 = 4;
const RADIUS_CONTROL: u32 = 8;
const RADIUS_SURFACE: u32 = 12;
const TYPE_BODY: u32 = 13;
const TYPE_SMALL: u32 = 12;
const TYPE_CAPTION: u32 = 11;

fn tint(role: Rgb) -> String {
    role.with_alpha(BADGE_TINT).css()
}

// The design system's one literal color is `FloatShadow`'s black, with the Mac's float blur and drop.
fn float_shadow(theme: &ChromeTheme) -> String {
    let (drop, blur) = if theme.is_dark { (3, 8) } else { (8, 20) };
    let black = Rgb::BLACK.with_alpha(theme.float_shadow_alpha()).css();
    format!("0 {drop}px {blur}px {black}")
}

pub fn stylesheet(theme: &ChromeTheme, config: &GeneralConfig, scope: &str) -> String {
    let shell = theme.frame.with_alpha(config.backdrop_alpha).css();
    let pane = theme.background.with_alpha(config.background_alpha).css();
    let accent = theme.accent.hex();
    let on_accent = theme.on_accent.hex();
    let [working, done, blocked, refusal] =
        [theme.working, theme.done, theme.blocked, theme.destructive].map(Rgb::hex);
    let (landing, refused) = (tint(theme.accent), tint(theme.destructive));
    let [faint, muted, subtle, normal] = [
        InkLevel::Faint,
        InkLevel::Muted,
        InkLevel::Subtle,
        InkLevel::Normal,
    ]
    .map(|l| theme.ink(l).css());
    let [rest, hover, active] =
        [FillLevel::Rest, FillLevel::Hover, FillLevel::Active].map(|l| theme.fill(l).css());
    let edge = theme.structural(StructuralFill::Border).css();
    let line = theme.structural(StructuralFill::Hairline).css();
    let raised = theme.float_raised().hex();
    let shadow = float_shadow(theme);
    let [body, small, caption] = [TYPE_BODY, TYPE_SMALL, TYPE_CAPTION];
    let (control, radius, surface) = (HEIGHT_CONTROL, RADIUS_CONTROL, RADIUS_SURFACE);
    format!(
        r#"
.{scope} {{background:{shell};color:{normal};font-size:{body}px;}}
.{scope} .rail .section {{color:{muted};font-size:{caption}px;font-weight:500;padding:0 8px;}}
.{scope} .rail .machine {{padding-top:8px;}}
.{scope} .rail .count {{color:{faint};font-size:{caption}px;}}
.{scope} .rail .place {{color:{muted};font-size:{caption}px;}}
.{scope} .rail .tiles {{padding-bottom:4px;}}
.{scope} .bar {{min-height:{control}px;}}
.{scope} button {{background:none; color:{subtle}; border:none; box-shadow:none; text-shadow:none; padding:0 8px; min-width:16px; min-height:24px; border-radius:{radius}px; outline-color:{subtle}; font-size:{small}px;}}
.{scope} .rail button.row {{min-height:{control}px;font-size:{body}px;color:{normal};}}
.{scope} button.icon {{padding:0;min-width:{control}px;min-height:{control}px;-gtk-icon-size:16px;}}
.{scope} .header button.icon {{min-width:24px;min-height:24px;-gtk-icon-size:14px;}}
.{scope} .rail button.agent {{padding:4px 8px;}}
.{scope} .rail button.tile {{background:{rest};}}
.{scope} button.current, .{scope} .rail button.tile.current {{background:{active};color:{normal};}}
.{scope} button:hover, .{scope} button:active, .{scope} .rail button.tile:hover {{background:{hover};color:{normal};}}
.{scope} .rail button.cursor {{background:{hover};box-shadow:inset 0 0 0 1px {accent};}}
.{scope} .mark {{-gtk-icon-size:14px;color:{subtle};}}
.{scope} .rail .mark {{-gtk-icon-size:16px;margin-top:2px;}}
.{scope} button:disabled {{background:{rest};color:{faint};}}
.{scope} popover contents {{background:{raised};color:{normal};box-shadow:{shadow};border:1px solid {line};border-radius:{radius}px;padding:4px;}}
.{scope} popover button {{color:{normal};min-height:{control}px;}}
.{scope} .pane {{background:{pane};border:1px solid {line};border-radius:{surface}px;}}
.{scope} .pane.focused {{border-color:{accent};box-shadow:0 0 0 1px {accent};}}
.{scope} .pane.scratch {{background:{raised};box-shadow:{shadow};}}
.{scope} .pane.scratch .header {{min-height:24px;padding-top:2px;}}
.{scope} .pane.scratch .header .title {{color:{muted};}}
.{scope} .header {{min-height:{control}px;padding:0 4px 0 8px;font-size:{small}px;}}
.{scope} .header, .{scope} .header button, .{scope} .caption {{color:{muted};}}
.{scope} .header .title {{color:{subtle};}}
.{scope} .header button:hover {{color:{normal};}}
.{scope} .divider:hover {{background:{hover};}}
.{scope} entry {{background:{rest};color:{normal};caret-color:{accent};border-color:{edge};min-height:24px;}}
.{scope} .dot {{min-width:8px;min-height:8px;border-radius:4px;}}
.{scope} .header .dot {{margin:0 4px;}}
.{scope} .dot.working {{background:{working};}}
.{scope} .dot.done {{background:{done};}}
.{scope} .dot.blocked {{background:{blocked};}}
.{scope} :drop(active) {{box-shadow:none;}}
.{scope} .drop {{background:{landing};border:2px solid {accent};border-radius:{surface}px;color:{normal};}}
.{scope} .drop.refused {{background:{refused};border-color:{refusal};}}
.{scope} .drop.line {{background:{accent};border:none;border-radius:0;color:{on_accent};}}
.{scope} .drop.line.refused {{background:{refusal};}}
.{scope} button.drop {{background:{landing};box-shadow:inset 0 0 0 1px {accent};}}
.{scope} button.insert-before {{box-shadow:inset 2px 0 0 {accent};}}
.{scope} button.insert-after {{box-shadow:inset -2px 0 0 {accent};}}
.{scope} .palette {{background:{raised};color:{normal};border:1px solid {line};border-radius:{surface}px;box-shadow:{shadow};padding:4px;}}
.{scope} .palette .search {{min-height:{control}px;padding:4px 8px;margin:0 -4px 4px -4px;border-bottom:1px solid {line};color:{muted};}}
.{scope} .palette entry {{background:none;border:none;box-shadow:none;outline:none;font-size:{body}px;min-height:{control}px;padding:0;}}
.{scope} .palette button.item {{min-height:{control}px;padding:4px 8px;color:{normal};font-size:{body}px;}}
.{scope} .palette button.item.selected {{background:{active};}}
.{scope} .palette .subtitle, .{scope} .palette .detail, .{scope} .palette .note {{color:{muted};font-size:{small}px;}}
.{scope} .palette .keycap {{background:{rest};border:1px solid {line};border-radius:{radius}px;padding:0 6px;font-size:{caption}px;}}
.{scope} .palette .empty {{color:{muted};padding:16px;}}
.{scope} .palette .heading {{color:{muted};font-size:{caption}px;font-weight:500;padding:8px 8px 2px 8px;}}
"#
    )
}

#[cfg(test)]
fn sheets() -> Vec<(ChromeTheme, String)> {
    use zenterm_core::theme::TerminalTheme;
    [TerminalTheme::zen_ink(), TerminalTheme::zen_paper()]
        .iter()
        .map(|palette| {
            let theme = ChromeTheme::derive(palette, None);
            let css = stylesheet(&theme, &GeneralConfig::default(), "zen");
            (theme, css)
        })
        .collect()
}

#[test]
fn both_palettes_drive_the_sheet() {
    for (theme, css) in sheets() {
        for color in [
            theme.accent.hex(),
            theme.background.with_alpha(1.0).css(),
            theme.frame.with_alpha(0.82).css(),
            theme.ink(InkLevel::Muted).css(),
            theme.fill(FillLevel::Hover).css(),
        ] {
            assert!(css.contains(&color), "{color}")
        }
    }
}

#[test]
fn the_shell_takes_the_backdrop_alpha_and_panes_the_background_alpha() {
    let theme = ChromeTheme::derive(&zenterm_core::theme::TerminalTheme::zen_ink(), None);
    let config = GeneralConfig {
        backdrop_alpha: 0.9,
        background_alpha: 0.5,
        ..GeneralConfig::default()
    };
    let css = stylesheet(&theme, &config, "zen");
    let shell = theme.frame.with_alpha(0.9).css();
    let pane = theme.background.with_alpha(0.5).css();
    assert!(css.contains(&format!(".zen {{background:{shell};")));
    assert!(css.contains(&format!(".pane {{background:{pane};")));
}

#[test]
fn a_resting_pane_takes_a_hairline_and_only_focus_takes_the_accent() {
    for (theme, css) in sheets() {
        let line = theme.structural(StructuralFill::Hairline).css();
        let accent = theme.accent.hex();
        assert!(css.contains(&format!("border:1px solid {line};border-radius:12px;}}")));
        assert!(css.contains(&format!(
            ".pane.focused {{border-color:{accent};box-shadow:0 0 0 1px {accent};}}"
        )));
        let resting = css.lines().find(|l| l.contains(".pane {")).unwrap();
        assert!(
            !resting.contains(&accent) && !resting.contains("border:2px"),
            "{resting}"
        );
    }
}

#[test]
fn scratch_lifts_on_its_own_side_of_dark_under_a_black_shadow() {
    for (theme, css) in sheets() {
        let rule = ".pane.scratch {background:";
        let at = css.find(rule).unwrap() + rule.len();
        let raised = Rgb::from_hex(&css[at..at + 7]).unwrap();
        assert_eq!(raised.is_dark(), theme.background.is_dark(), "{raised:?}");
        assert_ne!(raised, theme.background);
        let black = Rgb::BLACK.with_alpha(theme.float_shadow_alpha()).css();
        assert!(css[at..].starts_with(&format!("{};box-shadow:0 ", raised.hex())));
        assert!(css.contains(&format!("px {black};}}")));
    }
}

#[test]
fn agent_and_drop_marks_take_their_own_roles_and_no_literal_color() {
    for (theme, css) in sheets() {
        let accent = theme.accent.hex();
        let landing = theme.accent.with_alpha(BADGE_TINT).css();
        let refused = theme.destructive.with_alpha(BADGE_TINT).css();
        for rule in [
            format!(".dot.working {{background:{};}}", theme.working.hex()),
            format!(".dot.done {{background:{};}}", theme.done.hex()),
            format!(".dot.blocked {{background:{};}}", theme.blocked.hex()),
            format!(".drop {{background:{landing};border:2px solid {accent};"),
            format!(".drop.refused {{background:{refused};"),
            format!(".drop.line {{background:{accent};"),
            format!("button.drop {{background:{landing};"),
            format!("button.insert-before {{box-shadow:inset 2px 0 0 {accent};}}"),
            format!("button.insert-after {{box-shadow:inset -2px 0 0 {accent};}}"),
        ] {
            assert!(css.contains(&rule), "{rule}")
        }
        let mut derived: Vec<String> = [
            theme.background,
            theme.frame,
            theme.accent,
            theme.on_accent,
            theme.working,
            theme.done,
            theme.blocked,
            theme.destructive,
            theme.float_raised(),
        ]
        .map(Rgb::hex)
        .into();
        derived.extend([
            theme.frame.with_alpha(0.82).css(),
            theme.background.with_alpha(1.0).css(),
            Rgb::BLACK.with_alpha(theme.float_shadow_alpha()).css(),
        ]);
        derived.extend(InkLevel::ALL.map(|level| theme.ink(level).css()));
        derived.extend(FillLevel::ALL.map(|level| theme.fill(level).css()));
        derived.extend(
            [StructuralFill::Border, StructuralFill::Hairline]
                .map(|fill| theme.structural(fill).css()),
        );
        derived.extend([landing, refused]);
        let hexes = css.match_indices('#').map(|(at, _)| &css[at..at + 7]);
        let alphas = css
            .match_indices("rgba(")
            .map(|(at, _)| &css[at..=at + css[at..].find(')').unwrap()]);
        let mut colors = 0;
        for color in hexes.chain(alphas) {
            assert!(derived.iter().any(|known| known == color), "{color}");
            colors += 1;
        }
        assert!(colors > 30);
        for name in [
            "red", "blue", "yellow", "white", "black", "rgb(", "hsl", "@",
        ] {
            assert!(!css.contains(name), "{name}")
        }
    }
}
