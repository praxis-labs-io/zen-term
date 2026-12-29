use zenterm_core::theme::{ChromeTheme, FillLevel, InkLevel, StructuralFill, blend};

pub fn stylesheet(theme: &ChromeTheme, scope: &str) -> String {
    let bg = theme.background.hex();
    let frame = theme.frame.hex();
    let accent = theme.accent.hex();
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
