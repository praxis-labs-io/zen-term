use gtk4::gdk;
use zenterm_core::{
    config::{GeneralConfig, ReduceMotion},
    theme::{ChromeTheme, FillLevel, InkLevel, Rgb, ShadowTier, StructuralFill},
    tokens::{Border, Height, Icon, Radius, SECTION_LABEL, Spacing, TypeRole, motion::Motion},
};

// Lucide's 24-unit box carries padding an SF Symbol lacks, so a GTK glyph box runs a step above `ChromeMetrics.Icon`.
const GLYPH_BOX: i32 = 16;
// `StateDot.diameter` on the Mac: the attention dot on a sidebar or header row.
pub(super) const DOT: i32 = 6;
// GTK asks the compositor for blur only under a backdrop-filter blur; the compositor's own settings decide its strength.
const WINDOW_BLUR: i32 = 20;

/// A window's stylesheet, installed on its display and scoped to the window's class.
pub struct Style {
    provider: gtk4::CssProvider,
    scope: String,
}

impl Style {
    pub fn install(display: &gdk::Display, scope: String) -> Self {
        let provider = gtk4::CssProvider::new();
        gtk4::style_context_add_provider_for_display(
            display,
            &provider,
            gtk4::STYLE_PROVIDER_PRIORITY_APPLICATION,
        );
        Self { provider, scope }
    }

    pub fn apply(&self, theme: &ChromeTheme, config: &GeneralConfig) {
        self.provider
            .load_from_string(&stylesheet(theme, config, &self.scope));
    }

    pub fn uninstall(&self, display: &gdk::Display) {
        gtk4::style_context_remove_provider_for_display(display, &self.provider);
    }
}

pub fn stylesheet(theme: &ChromeTheme, config: &GeneralConfig, scope: &str) -> String {
    let shell = theme.frame.with_alpha(config.backdrop_alpha).css();
    let blur = if config.backdrop_alpha < 1.0 {
        format!("backdrop-filter:blur({WINDOW_BLUR}px);")
    } else {
        String::new()
    };
    let pane = theme.background.with_alpha(config.background_alpha).css();
    let accent = theme.accent.hex();
    let on_accent = theme.on_accent.hex();
    let [working, done, blocked, refusal] =
        [theme.working, theme.done, theme.blocked, theme.destructive].map(Rgb::hex);
    let [landing, refused] = [theme.accent, theme.destructive]
        .map(|role| theme.tint(role, ChromeTheme::BADGE_TINT).css());
    let [faint, muted, subtle, normal] = InkLevel::ALL.map(|l| theme.ink(l).css());
    let ring = theme.focus_ring().css();
    let [rest, hover, active] = FillLevel::ALL.map(|l| theme.fill(l).css());
    let focused_current = theme.fill_over(FillLevel::Hover, FillLevel::Active).css();
    let edge = theme.structural(StructuralFill::Border).css();
    let line = theme.structural(StructuralFill::Hairline).css();
    let [overlay, float, modal] = ShadowTier::ALL.map(|tier| theme.raised(tier).hex());
    let [overlay_shadow, float_shadow, modal_shadow] =
        ShadowTier::ALL.map(|tier| theme.shadow(tier).css());
    let [body, small, caption] =
        [TypeRole::Body, TypeRole::Small, TypeRole::Caption].map(TypeRole::size);
    let label = SECTION_LABEL.1.css();
    let (title, regular) = (TypeRole::Title.size(), TypeRole::Body.weight().css());
    let (xs, lg, inset) = (Height::XS, Height::LG, Spacing::CONTROL_INSET);
    let (s12, s20) = (Spacing::S12, Spacing::S20);
    let nav_gap = Spacing::NAV_SECTION_GAP;
    let ease = format!(
        "background-color {}ms {}",
        Motion::FADE.as_millis(),
        Motion::EASE_OUT_TIMING.css()
    );
    let fill_ease = if config.reduce_motion == ReduceMotion::On {
        "none".into()
    } else {
        ease
    };
    let (search_row, footer) = (
        super::palette::SEARCH_ROW_HEIGHT,
        super::palette::FOOTER_HEIGHT,
    );
    let heading = Height::SM - Spacing::S4;
    let [s2, s4, s6, s8, s16] = [
        Spacing::S2,
        Spacing::S4,
        Spacing::S6,
        Spacing::S8,
        Spacing::S16,
    ];
    let (sm, control) = (Height::SM, Height::CONTROL);
    let (radius, surface, inline) = (Radius::CONTROL, Radius::SURFACE, Radius::INLINE);
    let (border, focus) = (Border::WIDTH, Border::PANE_FOCUS);
    let halo = Border::PANE_FOCUS - Border::WIDTH;
    let (glyph, header_glyph) = (GLYPH_BOX, Icon::MD);
    let dot = DOT;
    let xl = Height::XL;
    let dot_radius = Radius::capsule(f64::from(DOT));
    format!(
        r#"
.{scope} {{background:{shell};{blur}color:{normal};font-size:{body}px;}}
.{scope} .rail .section {{color:{subtle};font-size:{caption}px;font-weight:{label};}}
.{scope} .rail .heading {{min-height:{control}px;padding-left:{inset}px;}}
.{scope} .rail .heading.machine {{padding-top:{s4}px;margin-top:{s4}px;}}
.{scope} .rail .heading.machine.first {{padding-top:0;margin-top:0;}}
.{scope} .rail .heading.machine .section, .{scope} .rail .heading.offline .section {{color:{faint};}}
.{scope} .rail .heading.agents {{margin-top:{nav_gap}px;}}
.{scope} .rail .menu-title {{color:{muted};font-size:{caption}px;font-weight:{label};padding:0 {s8}px;}}
.{scope} .rail .place {{color:{muted};font-size:{caption}px;}}
.{scope} .rail .tiles {{margin-bottom:{s12}px;}}
.{scope} .bar {{min-height:{control}px;}}
.{scope} button {{background:none; color:{subtle}; border:none; box-shadow:none; text-shadow:none; -gtk-icon-filter:none; transition:{fill_ease}; padding:0 {s8}px; min-width:{s16}px; min-height:{sm}px; border-radius:{radius}px; font-size:{small}px;}}
.{scope} button:focus-visible {{outline:none;box-shadow:inset 0 0 0 {border}px {ring};}}
.{scope} .rail button.row {{min-height:{control}px;padding:0 {inset}px;font-size:{body}px;color:{subtle};}}
.{scope} .rail button.row.current {{color:{normal};}}
.{scope} .rail button.row.offline {{color:{faint};}}
.{scope} .rail button.agent.shown {{color:{normal};}}
.{scope} button.icon {{padding:0;min-width:{control}px;min-height:{control}px;-gtk-icon-size:{glyph}px;}}
.{scope} .header button.icon {{min-width:{sm}px;min-height:{sm}px;-gtk-icon-size:{header_glyph}px;}}
.{scope} .rail button.agent.tall {{padding:{s6}px {inset}px;}}
.{scope} .rail button.tile {{background:{rest};color:{subtle};padding:0;min-width:0;}}
.{scope} .rail button.tile.plain {{min-height:{lg}px;}}
.{scope} .rail button.tile.titled {{min-height:{xl}px;}}
.{scope} .rail button.tile image {{-gtk-icon-size:{glyph}px;}}
.{scope} .rail button.tile .title {{font-size:{small}px;}}
.{scope} .rail button.tile.offline, .{scope} .rail button.tile:disabled {{color:{faint};}}
.{scope} .rail .dot.corner {{margin:{s4}px;}}
.{scope} button.current, .{scope} .rail button.tile.current {{background:{active};color:{normal};}}
.{scope} button:hover, .{scope} button:active, .{scope} .rail button.tile:hover {{background:{hover};color:{normal};}}
.{scope} .rail button.cursor {{background:{hover};}}
.{scope} .rail button.row:focus-visible, .{scope} .rail button.agent:focus-visible {{background:{hover};box-shadow:none;}}
.{scope} .rail button.row.current:focus-visible {{background:{focused_current};}}
.{scope} .rail button.cursor.current {{background:{focused_current};}}
.{scope} .mark {{-gtk-icon-size:{header_glyph}px;color:{subtle};}}
.{scope} .rail .mark {{-gtk-icon-size:{glyph}px;}}
.{scope} button:disabled, .{scope} image:disabled {{color:{faint};-gtk-icon-filter:none;}}
.{scope} button:disabled {{background:{rest};}}
.{scope} popover contents {{background:{overlay};color:{normal};box-shadow:{overlay_shadow};border:{border}px solid {line};border-radius:{surface}px;padding:{s4}px;}}
.{scope} popover button {{color:{normal};min-height:{control}px;}}
.{scope} .pane {{background:{pane};border:{border}px solid {line};border-radius:{surface}px;}}
.{scope} .pane.focused {{border-color:{accent};box-shadow:0 0 0 {halo}px {accent};}}
.{scope} .pane.scratch {{background:{float};box-shadow:{float_shadow};}}
.{scope} .pane.scratch .header {{min-height:{sm}px;padding-top:{s2}px;}}
.{scope} .pane.scratch .header .title {{color:{muted};}}
.{scope} .header {{min-height:{control}px;padding:0 {s4}px 0 {s8}px;font-size:{small}px;}}
.{scope} .header, .{scope} .header button, .{scope} .caption {{color:{muted};}}
.{scope} .header .title {{color:{subtle};}}
.{scope} .header button:hover {{color:{normal};}}
.{scope} .divider:hover {{background:{hover};}}
.{scope} entry {{background:{rest};color:{normal};caret-color:{accent};border-color:{edge};min-height:{sm}px;}}
.{scope} entry placeholder {{color:{muted};opacity:1;font-style:normal;}}
.{scope} .dot {{min-width:{dot}px;min-height:{dot}px;border-radius:{dot_radius}px;}}
.{scope} .header .dot {{margin:0 {s4}px;}}
.{scope} .dot.working {{background:{working};}}
.{scope} .spinner {{color:{accent};}}
.{scope} .spinner.working {{color:{working};}}
.{scope} .dot.done {{background:{done};}}
.{scope} .dot.blocked {{background:{blocked};}}
.{scope} :drop(active) {{box-shadow:none;}}
.{scope} .drop {{background:{landing};border:{focus}px solid {accent};border-radius:{surface}px;color:{normal};}}
.{scope} .drop.refused {{background:{refused};border-color:{refusal};}}
.{scope} .drop.line {{background:{accent};border:none;border-radius:0;color:{on_accent};}}
.{scope} .drop.line.refused {{background:{refusal};}}
.{scope} button.drop {{background:{landing};box-shadow:inset 0 0 0 {border}px {accent};}}
.{scope} button.insert-before {{box-shadow:inset {focus}px 0 0 {accent};}}
.{scope} button.insert-after {{box-shadow:inset -{focus}px 0 0 {accent};}}
.{scope} .palette {{background:{modal};color:{normal};border-radius:{surface}px;box-shadow:{modal_shadow};outline:{border}px solid {line};outline-offset:-{border}px;}}
.{scope} .palette .nested {{color:{subtle};}}
.{scope} .palette .search {{min-height:{search_row}px;padding:0 {s12}px;border-bottom:{border}px solid {line};color:{muted};}}
.{scope} .palette entry {{background:none;border:none;box-shadow:none;outline:none;font-size:{title}px;font-weight:{regular};color:{normal};min-height:0;padding:0;}}
.{scope} .palette button.item {{min-height:{lg}px;padding:0 {inset}px;color:{normal};font-size:{body}px;}}
.{scope} .palette button.item.keyed {{padding-right:{s6}px;}}
.{scope} .palette button.item:hover {{background:none;}}
.{scope} .palette button.item:focus-visible {{box-shadow:none;}}
.{scope} .palette button.item.selected {{background:{active};}}
.{scope} .palette .suffix, .{scope} .palette .detail {{color:{muted};font-size:{caption}px;}}
.{scope} .palette .keycap {{background:{rest};color:{subtle};border-radius:{inline}px;padding:0 {s6}px;min-height:{xs}px;font-size:{caption}px;font-weight:{label};font-family:monospace;}}
.{scope} .palette .keycap image {{-gtk-icon-size:{header_glyph}px;}}
.{scope} .palette .empty {{color:{muted};font-size:{small}px;padding:{s20}px {s12}px 0 {s12}px;}}
.{scope} .palette .heading {{color:{muted};font-size:{caption}px;font-weight:{label};min-height:{heading}px;padding:0 {inset}px {s4}px {inset}px;}}
.{scope} .palette .heading.later {{margin-top:{s8}px;}}
.{scope} .palette .footer {{min-height:{footer}px;border-top:{border}px solid {line};padding:0 {s12}px;}}
.{scope} .palette .hint {{color:{muted};font-size:{caption}px;font-weight:{label};}}
.{scope} .palette undershoot.top {{background:linear-gradient(to bottom, {modal}, alpha({modal}, 0)) no-repeat top / 100% {s16}px;}}
.{scope} .palette undershoot.bottom {{background:linear-gradient(to top, {modal}, alpha({modal}, 0)) no-repeat bottom / 100% {s16}px;}}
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
fn a_button_eases_its_fill_on_the_fade_tokens_and_snaps_under_reduce_motion() {
    let theme = ChromeTheme::derive(&zenterm_core::theme::TerminalTheme::zen_ink(), None);
    let eased = stylesheet(&theme, &GeneralConfig::default(), "zen");
    let fade = Motion::FADE.as_millis();
    let curve = Motion::EASE_OUT_TIMING.css();
    assert!(eased.contains(&format!("transition:background-color {fade}ms {curve};")));
    let still = GeneralConfig {
        reduce_motion: ReduceMotion::On,
        ..GeneralConfig::default()
    };
    assert!(stylesheet(&theme, &still, "zen").contains("transition:none;"));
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
fn only_a_translucent_shell_asks_for_blur_behind_the_window() {
    let theme = ChromeTheme::derive(&zenterm_core::theme::TerminalTheme::zen_ink(), None);
    let blurred = |backdrop_alpha| {
        let config = GeneralConfig {
            backdrop_alpha,
            ..GeneralConfig::default()
        };
        stylesheet(&theme, &config, "zen")
            .lines()
            .filter(|l| l.contains("backdrop-filter:blur("))
            .map(str::to_string)
            .collect::<Vec<_>>()
    };
    let translucent = blurred(0.9);
    assert_eq!(translucent.len(), 1);
    assert!(translucent[0].starts_with(".zen {"), "{}", translucent[0]);
    assert!(blurred(1.0).is_empty());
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
        let black = Rgb::BLACK.with_alpha(theme.float_shadow_alpha).css();
        assert!(css[at..].starts_with(&format!("{};box-shadow:0 ", raised.hex())));
        assert!(css.contains(&format!("px {black};}}")));
    }
}

#[test]
fn agent_and_drop_marks_take_their_own_roles_and_no_literal_color() {
    for (theme, css) in sheets() {
        let accent = theme.accent.hex();
        let landing = theme.tint(theme.accent, ChromeTheme::BADGE_TINT).css();
        let refused = theme.tint(theme.destructive, ChromeTheme::BADGE_TINT).css();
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
            theme.overlay_raised,
            theme.float_raised,
            theme.modal_raised,
        ]
        .map(Rgb::hex)
        .into();
        derived.extend([
            theme.frame.with_alpha(0.82).css(),
            theme.background.with_alpha(1.0).css(),
            theme.focus_ring().css(),
            theme.fill_over(FillLevel::Hover, FillLevel::Active).css(),
        ]);
        derived.extend(ShadowTier::ALL.map(|tier| theme.shadow(tier).color.css()));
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

#[test]
fn a_focused_sidebar_row_takes_the_hover_fill_and_no_accent_ring() {
    for (theme, css) in sheets() {
        let hover = theme.fill(FillLevel::Hover).css();
        let stacked = theme.fill_over(FillLevel::Hover, FillLevel::Active).css();
        assert!(css.contains(&format!(".rail button.cursor {{background:{hover};}}")));
        assert!(css.contains(&format!(
            ".rail button.cursor.current {{background:{stacked};}}"
        )));
        let accent = theme.accent.hex();
        for rule in css.lines().filter(|l| l.contains("button.cursor")) {
            assert!(
                !rule.contains(&accent) && !rule.contains("box-shadow"),
                "{rule}"
            );
        }
        assert!(css.contains(&format!(
            ".rail button.agent:focus-visible {{background:{hover};box-shadow:none;}}"
        )));
        assert!(css.contains(&format!(
            ".rail button.row.current:focus-visible {{background:{stacked};}}"
        )));
        let ring = theme.focus_ring().css();
        assert!(css.contains(&format!(
            "button:focus-visible {{outline:none;box-shadow:inset 0 0 0 1px {ring};}}"
        )));
    }
}

#[test]
fn floats_take_their_mac_tier() {
    for (theme, css) in sheets() {
        let rule = |selector: &str| {
            css.lines()
                .find(|l| l.contains(&format!("{selector} {{")))
                .unwrap()
                .to_string()
        };
        for (selector, tier) in [
            ("popover contents", ShadowTier::Overlay),
            (".pane.scratch", ShadowTier::Float),
            (".palette", ShadowTier::Modal),
        ] {
            let line = rule(selector);
            assert!(
                line.contains(&format!("background:{};", theme.raised(tier).hex())),
                "{line}"
            );
            assert!(line.contains(&theme.shadow(tier).css()), "{line}");
        }
        assert!(rule(".palette .keycap").contains("border-radius:4px;"));
        assert!(rule("popover contents").contains("border-radius:12px;"));
    }
}
