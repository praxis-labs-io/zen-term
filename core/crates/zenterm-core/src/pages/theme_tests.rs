use std::collections::BTreeMap;

use super::{PageThemeFacts, page_theme, page_theme_variables};
use crate::theme::{
    AccentSlot, ChromeTheme, Rgb, SOLID_GLYPH_CONTRAST, TerminalTheme, blend, contrast_ratio,
};

const CALLOUTS: [&str; 5] = ["note", "tip", "important", "warning", "caution"];

fn bundled() -> Vec<(String, TerminalTheme)> {
    let folder = concat!(
        env!("CARGO_MANIFEST_DIR"),
        "/../../../Sources/ZenTerm/Themes"
    );
    let mut themes: Vec<_> = std::fs::read_dir(folder)
        .unwrap()
        .map(|entry| entry.unwrap().path())
        .filter(|path| path.extension().is_some_and(|ext| ext == "ghostty"))
        .map(|path| {
            let text = std::fs::read_to_string(&path).unwrap();
            let name = path.file_stem().unwrap().to_string_lossy().into_owned();
            (name, TerminalTheme::parse(&text, &TerminalTheme::zen_ink()))
        })
        .collect();
    themes.sort_by(|a, b| a.0.cmp(&b.0));
    assert!(themes.len() > 40, "the app bundles its themes");
    themes
}

fn variables(theme: &TerminalTheme, accent: Option<AccentSlot>) -> BTreeMap<String, String> {
    page_theme_variables(&ChromeTheme::derive(theme, accent), "Menlo", 12.0)
}

fn color(name: &str, values: &BTreeMap<String, String>) -> Rgb {
    Rgb::from_hex(&values[name]).unwrap_or_else(|| panic!("{name} is {}", values[name]))
}

fn lowest(color: Rgb, fills: &[Rgb]) -> f64 {
    fills
        .iter()
        .map(|fill| contrast_ratio(color, *fill))
        .fold(f64::INFINITY, f64::min)
}

#[test]
fn every_callout_title_reads_on_its_box_in_every_bundled_theme() {
    for (name, theme) in bundled() {
        let values = variables(&theme, None);
        for kind in CALLOUTS {
            let title = color(&format!("--zen-callout-{kind}"), &values);
            let fill = color(&format!("--zen-callout-{kind}-fill"), &values);
            let contrast = contrast_ratio(title, fill);
            assert!(
                contrast >= SOLID_GLYPH_CONTRAST,
                "{name} {kind} is {contrast}"
            );
        }
    }
}

#[test]
fn a_link_reads_on_the_page_and_in_every_callout_in_every_bundled_theme_and_accent() {
    for accent in AccentSlot::ALL {
        for (name, theme) in bundled() {
            let values = variables(&theme, Some(accent));
            let mut surfaces = vec![color("--zen-background", &values)];
            for kind in CALLOUTS {
                surfaces.push(color(&format!("--zen-callout-{kind}-fill"), &values));
            }
            let ink = color("--zen-terminal-foreground", &values);
            let rest = &values["--zen-fill-rest"];
            let alpha: f64 = rest
                .rsplit(' ')
                .next()
                .and_then(|last| last.trim_end_matches(')').parse().ok())
                .unwrap();
            let chips: Vec<Rgb> = surfaces.iter().map(|s| blend(ink, *s, alpha)).collect();
            let plain = color("--zen-accent", &values);
            for (variable, fills) in [("--zen-link", &surfaces), ("--zen-link-code", &chips)] {
                let link = color(variable, &values);
                let contrast = lowest(link, fills);
                assert!(
                    contrast >= SOLID_GLYPH_CONTRAST,
                    "{name} {accent:?} {variable} is {contrast}"
                );
                let reads = lowest(plain, fills) >= SOLID_GLYPH_CONTRAST;
                assert_eq!(
                    link == plain,
                    reads,
                    "{name} {accent:?} {variable} shifts too soon"
                );
            }
        }
    }
}

#[test]
fn the_variables_come_from_the_theme_given_in_the_text_both_apps_write() {
    let mut theme = TerminalTheme::zen_ink();
    theme.background = Rgb::new(250, 248, 240);
    theme.foreground = Rgb::new(20, 20, 30);
    let values = variables(&theme, None);
    assert_eq!(values["--zen-background"], "#faf8f0");
    assert_eq!(values["--zen-color-scheme"], "light");
    assert_eq!(values["--zen-ink-normal"], "rgb(20 20 30 / 1.0)");
    assert_eq!(values["--zen-ink-reading"], "rgb(20 20 30 / 0.85)");
    assert_eq!(values["--zen-size-code"], "12.0px");
    assert_eq!(values["--zen-size-body"], "13.0px");
    assert_eq!(values["--zen-space-16"], "16.0px");
    assert_eq!(values["--zen-tracking-reading"], "-0.02em");
    assert_eq!(values["--zen-weight-semibold"], "600");
    assert_eq!(values["--zen-reading-column"], "700.0px");
    assert_eq!(
        values["--zen-font-mono"],
        "\"Menlo\", ui-monospace, monospace"
    );
    assert_eq!(values["--zen-ansi-1"], theme.palette[1].hex());
}

#[test]
fn a_font_name_is_quoted_so_it_cannot_end_the_declaration() {
    let chrome = ChromeTheme::derive(&TerminalTheme::zen_ink(), None);
    let values = page_theme_variables(&chrome, r#"Odd "Mono\"#, 13.0);
    assert_eq!(
        values["--zen-font-mono"],
        r#""Odd \"Mono\\", ui-monospace, monospace"#
    );
}

#[test]
fn the_facts_an_app_passes_give_the_variables_its_theme_derives() {
    let theme = TerminalTheme::zen_paper();
    let facts = PageThemeFacts {
        background: theme.background.hex(),
        foreground: theme.foreground.hex(),
        palette: theme.palette.iter().map(|c| c.hex()).collect(),
        accent: AccentSlot::Magenta,
        font_name: "Menlo".into(),
        font_size: 12.0,
    };
    let given = page_theme(facts.clone()).unwrap();
    let derived = variables(&theme, Some(AccentSlot::Magenta));
    assert_eq!(given.into_iter().collect::<BTreeMap<_, _>>(), derived);
    let short = PageThemeFacts {
        palette: facts.palette[..15].to_vec(),
        ..facts.clone()
    };
    assert_eq!(page_theme(short), None);
    let unreadable = PageThemeFacts {
        background: "dark".into(),
        ..facts
    };
    assert_eq!(page_theme(unreadable), None);
}

#[test]
fn the_theme_carries_every_variable_the_page_stylesheets_read() {
    let root = concat!(env!("CARGO_MANIFEST_DIR"), "/../../..");
    let sheets = [
        "Sources/AgentSetup/Pages/markdown/markdown.css",
        "Sources/ZenTerm/Resources/page/base.css",
        "Sources/ZenTerm/Resources/page/file.css",
        "Sources/ZenTerm/Resources/page/code.css",
        "Sources/ZenTerm/Resources/page/table.css",
    ];
    let values = variables(&TerminalTheme::zen_ink(), None);
    for sheet in sheets {
        let text = std::fs::read_to_string(format!("{root}/{sheet}")).unwrap();
        for read in text.split("var(").skip(1) {
            let name: String = read
                .chars()
                .take_while(|c| c.is_ascii_alphanumeric() || *c == '-')
                .collect();
            if name.starts_with("--zen-") {
                assert!(values.contains_key(&name), "{sheet} reads unset {name}");
            }
        }
    }
}
