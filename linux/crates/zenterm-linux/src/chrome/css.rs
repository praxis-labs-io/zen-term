use zenterm_core::theme::{ChromeTheme, FillLevel, InkLevel, Rgb, StructuralFill, blend};

// `ChromeTheme.badgeTint` and `inkBoost` on the Mac, which zenterm-core does not export yet.
const BADGE_TINT: f64 = 0.15 * 1.15;

fn tint(role: Rgb) -> String {
    role.with_alpha(BADGE_TINT).css()
}

pub fn stylesheet(theme: &ChromeTheme, scope: &str) -> String {
    let bg = theme.background.hex();
    let frame = theme.frame.hex();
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
    let raised = blend(
        theme.background,
        theme.foreground,
        theme.fill(FillLevel::Rest).alpha,
    )
    .hex();
    format!(
        r#"
.{scope} {{background:{frame};color:{normal};}}
.{scope} .rail {{padding:8px; background:{bg}; border-right:1px solid {line};}}
.{scope} .bar {{padding:4px;}}
.{scope} button {{background:none; color:{subtle}; border:none; box-shadow:none; text-shadow:none; padding:4px 8px; min-width:16px; min-height:20px; border-radius:6px; outline-color:{subtle};}}
.{scope} button.current {{background:{active};color:{normal};}}
.{scope} button:hover, .{scope} button:active {{background:{hover};color:{normal};}}
.{scope} button:disabled {{background:{rest};color:{faint};}}
.{scope} .pane {{background:{bg};border:2px solid {edge};border-radius:10px;padding:4px;}}
.{scope} .pane.focused {{border-color:{accent};}}
.{scope} .pane.scratch {{background:{raised};box-shadow:0 6px 20px {edge};}}
.{scope} .header, .{scope} .header button, .{scope} .caption {{color:{muted};}}
.{scope} .header button:hover {{color:{normal};}}
.{scope} .header button {{padding:2px 4px;}}
.{scope} .divider:hover {{background:{hover};}}
.{scope} entry {{background:{rest};color:{normal};caret-color:{accent};border-color:{edge};}}
.{scope} .dot {{min-width:8px;min-height:8px;border-radius:4px;}}
.{scope} .header .dot {{margin:0 4px;}}
.{scope} .dot.working {{background:{working};}}
.{scope} .dot.done {{background:{done};}}
.{scope} .dot.blocked {{background:{blocked};}}
.{scope} :drop(active) {{box-shadow:none;}}
.{scope} .drop {{background:{landing};border:2px solid {accent};border-radius:10px;color:{normal};}}
.{scope} .drop.refused {{background:{refused};border-color:{refusal};}}
.{scope} .drop.line {{background:{accent};border:none;border-radius:0;color:{on_accent};}}
.{scope} .drop.line.refused {{background:{refusal};}}
.{scope} button.drop {{background:{landing};box-shadow:inset 0 0 0 1px {accent};}}
.{scope} button.insert-before {{box-shadow:inset 2px 0 0 {accent};}}
.{scope} button.insert-after {{box-shadow:inset -2px 0 0 {accent};}}
"#
    )
}

#[test]
fn both_palettes_drive_the_sheet() {
    use zenterm_core::theme::TerminalTheme;
    for palette in [TerminalTheme::zen_ink(), TerminalTheme::zen_paper()] {
        let theme = ChromeTheme::derive(&palette, None);
        let css = stylesheet(&theme, "zen");
        for color in [
            theme.accent.hex(),
            theme.background.hex(),
            theme.frame.hex(),
            theme.ink(InkLevel::Muted).css(),
            theme.fill(FillLevel::Hover).css(),
        ] {
            assert!(css.contains(&color))
        }
    }
}

#[test]
fn agent_and_drop_marks_take_their_own_roles_and_no_literal_color() {
    use zenterm_core::theme::TerminalTheme;
    for palette in [TerminalTheme::zen_ink(), TerminalTheme::zen_paper()] {
        let theme = ChromeTheme::derive(&palette, None);
        let css = stylesheet(&theme, "zen");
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
            blend(
                theme.background,
                theme.foreground,
                theme.fill(FillLevel::Rest).alpha,
            ),
        ]
        .map(Rgb::hex)
        .into();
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
