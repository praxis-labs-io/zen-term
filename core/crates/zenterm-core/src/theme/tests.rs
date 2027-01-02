use super::*;

fn hex(text: &str) -> Rgb {
    Rgb::from_hex(text).unwrap()
}

#[test]
fn embedded_themes_match_the_app_bundle() {
    let themes = concat!(
        env!("CARGO_MANIFEST_DIR"),
        "/../../../apps/macos/Sources/ZenTerm/Themes"
    );
    for (name, embedded) in [("zen-ink", ZEN_INK_SOURCE), ("zen-paper", ZEN_PAPER_SOURCE)] {
        let bundled = std::fs::read_to_string(format!("{themes}/{name}.ghostty")).unwrap();
        assert_eq!(
            embedded, bundled,
            "{name} drifted from the app's theme file"
        );
    }
}

#[test]
fn a_light_theme_holds_menus_and_pages_light_and_a_dark_one_follows_the_system() {
    let paper = ThemeFile::zen_paper().background.hex();
    let ink = ThemeFile::zen_ink().background.hex();
    assert_eq!(theme_appearance(&paper), ThemeAppearance::Light);
    assert_eq!(theme_appearance(&ink), ThemeAppearance::System);
    assert_eq!(theme_appearance("#7f7f7f"), ThemeAppearance::System);
    assert_eq!(theme_appearance("#808080"), ThemeAppearance::Light);
    assert_eq!(theme_appearance("not a color"), ThemeAppearance::System);
}

#[test]
fn hex_reads_six_and_three_digits_with_or_without_a_hash() {
    assert_eq!(Rgb::from_hex("#0a0d14"), Some(Rgb::new(10, 13, 20)));
    assert_eq!(Rgb::from_hex("0a0d14"), Some(Rgb::new(10, 13, 20)));
    assert_eq!(Rgb::from_hex(" #fa0 "), Some(Rgb::new(255, 170, 0)));
    assert_eq!(Rgb::from_hex("#12345"), None);
    assert_eq!(Rgb::from_hex("#gg0000"), None);
    assert_eq!(hex("#dce3ee").hex(), "#dce3ee");
}

#[test]
fn parses_every_key_zen_ink_sets() {
    let ink = ThemeFile::zen_ink();
    assert_eq!(ink.background, hex("#0a0d14"));
    assert_eq!(ink.foreground, hex("#dce3ee"));
    assert_eq!(ink.cursor, hex("#6ee6b8"));
    assert_eq!(ink.selection_background, hex("#1c2536"));
    assert_eq!(ink.selection_foreground, Some(hex("#dce3ee")));
    assert_eq!(ink.palette[0], hex("#161b26"));
    assert_eq!(ink.palette[15], hex("#f1f5fb"));
    assert_eq!(ink.accent, Some(AccentSlot::Green));
    assert_eq!(ThemeFile::zen_paper().accent, None);
    assert_eq!(
        ThemeFile::embedded("zen-paper"),
        Some(ThemeFile::zen_paper())
    );
    assert_eq!(ThemeFile::embedded("dracula"), None);
}

#[test]
fn unreadable_lines_keep_the_fallback() {
    let ink = ThemeFile::zen_ink();
    let text = "# a comment\nbackground = nope\npalette = 16=#ffffff\npalette = x=#ffffff\n\
                palette = 3=#010203\nforeground=#ABCDEF\naccent-color = Bright-Cyan\nnoise\n";
    let theme = ThemeFile::parse(text);
    assert_eq!(theme.background, ink.background);
    assert_eq!(theme.foreground, hex("#abcdef"));
    assert_eq!(theme.palette[3], hex("#010203"));
    assert_eq!(theme.palette[15], ink.palette[15]);
    assert_eq!(theme.accent, Some(AccentSlot::BrightCyan));
    assert_eq!(theme.selection_foreground, None);
    let unknown = ThemeFile::parse("accent-color = teal");
    assert_eq!(unknown.accent, None);
    assert_eq!(unknown.unknown_accent.as_deref(), Some("teal"));
}

#[test]
fn light_and_dark_follow_perceived_luminance() {
    assert!(ThemeFile::zen_ink().background.is_dark());
    assert!(!ThemeFile::zen_paper().background.is_dark());
    assert!(ChromeTheme::derive(&ThemeFile::zen_ink(), None).is_dark);
    assert!(!ChromeTheme::derive(&ThemeFile::zen_paper(), None).is_dark);
}

#[test]
fn a_bright_slot_shares_its_normal_slots_family_and_hue_reads_the_palette() {
    assert_eq!(AccentSlot::BrightCyan.family(), AccentSlot::Cyan);
    assert_eq!(AccentSlot::Blue.family(), AccentSlot::Blue);
    assert_eq!(AccentSlot::BrightBlack.family(), AccentSlot::Black);
    let ink = ThemeFile::zen_ink();
    let chrome = ChromeTheme::derive(&ink, None);
    for slot in AccentSlot::ALL {
        assert_eq!(chrome.hue(slot), ink.palette[slot.ansi_index()]);
    }
}

#[test]
fn zen_ink_roles_read_their_palette_slots() {
    let chrome = ChromeTheme::derive(&ThemeFile::zen_ink(), None);
    assert_eq!(chrome.background, hex("#0a0d14"));
    assert_eq!(chrome.frame, chrome.background);
    assert_eq!(chrome.foreground, hex("#dce3ee"));
    assert_eq!(chrome.info, hex("#6e9bff"));
    assert_eq!(chrome.warning, hex("#ebc17a"));
    assert_eq!(chrome.destructive, hex("#f2707a"));
    assert_eq!(chrome.positive, hex("#6ee6b8"));
    assert_eq!(chrome.accent, hex("#6e9bff"));
    assert_eq!(chrome.accent_slot, AccentSlot::Blue);
    assert_eq!(chrome.working, hex("#ebc17a"));
    assert_eq!(chrome.done, hex("#6e9bff"));
    assert_eq!(chrome.blocked, hex("#f2707a"));
    assert_eq!(chrome.cursor, chrome.accent);
    assert_eq!(chrome.on_accent, chrome.background);
}

#[test]
fn the_theme_accent_and_an_override_move_only_accent_and_cursor() {
    let ink = ThemeFile::zen_ink();
    let base = ChromeTheme::derive(&ink, None);
    let themed = ChromeTheme::derive(&ink, ink.accent);
    assert_eq!(themed.accent, hex("#6ee6b8"));
    let magenta = ChromeTheme::derive(&ink, Some(AccentSlot::Magenta));
    assert_eq!(magenta.accent, hex("#b58cff"));
    assert_eq!(magenta.cursor, magenta.accent);
    for chrome in [&themed, &magenta] {
        assert_eq!(chrome.info, base.info);
        assert_eq!(chrome.working, base.working);
        assert_eq!(chrome.done, base.done);
        assert_eq!(chrome.blocked, base.blocked);
        assert_eq!(chrome.positive, base.positive);
        assert_eq!(chrome.background, base.background);
    }
    for slot in AccentSlot::ALL {
        assert_eq!(
            ChromeTheme::derive(&ink, Some(slot)).accent,
            ink.palette[slot.ansi_index()]
        );
    }
}

#[test]
fn zen_paper_roles_and_a_frame_three_lightness_steps_below() {
    let paper = ThemeFile::zen_paper();
    let chrome = ChromeTheme::derive(&paper, None);
    assert_eq!(chrome.accent, hex("#2f5dd3"));
    assert_eq!(chrome.working, hex("#d99000"));
    assert_eq!(chrome.done, hex("#2f5dd3"));
    assert_eq!(chrome.blocked, hex("#b5344a"));
    assert_eq!(chrome.positive, hex("#0a7355"));
    assert_eq!(chrome.on_accent, chrome.background);
    let drop = lightness(chrome.background) - lightness(chrome.frame);
    assert!(
        (FRAME_SHADE..FRAME_SHADE + 1.0).contains(&drop),
        "frame drop {drop}"
    );
    let full = FillLevel::Hover.alpha() * ChromeTheme::INK_BOOST * fill_scale(&paper);
    assert!((chrome.hover_fill_alpha - full * LIGHT_STATE_FILL).abs() < 1e-12);
}

#[test]
fn dark_ink_keeps_the_level_alphas() {
    let chrome = ChromeTheme::derive(&ThemeFile::zen_ink(), None);
    for level in InkLevel::ALL {
        assert_eq!(chrome.ink_alpha(level), level.alpha());
        assert_eq!(
            chrome.ink(level),
            chrome.foreground.with_alpha(level.alpha())
        );
    }
}

#[test]
fn light_ink_rises_to_hold_contrast_and_stays_ordered() {
    let paper = ThemeFile::zen_paper();
    let chrome = ChromeTheme::derive(&paper, None);
    let alphas: Vec<f64> = InkLevel::ALL.iter().map(|&l| chrome.ink_alpha(l)).collect();
    assert!(alphas.windows(2).all(|w| w[0] < w[1]), "{alphas:?}");
    assert_eq!(alphas[3], 1.0);
    for level in [InkLevel::Faint, InkLevel::Muted, InkLevel::Subtle] {
        let alpha = chrome.ink_alpha(level);
        assert!(
            alpha >= level.alpha(),
            "{level:?} fell below its dark alpha"
        );
        let ink = blend(chrome.foreground, chrome.frame, alpha);
        let full = contrast_ratio(chrome.foreground, chrome.frame);
        let floor = level.contrast_floor().min(full);
        assert!(
            contrast_ratio(ink, chrome.frame) >= floor - 0.01,
            "{level:?} under its floor"
        );
    }
}

#[test]
fn fills_scale_by_tier() {
    for theme in [ThemeFile::zen_ink(), ThemeFile::zen_paper()] {
        let chrome = ChromeTheme::derive(&theme, None);
        assert!((1.0..=1.8).contains(&fill_scale(&theme)));
        let fills: Vec<f64> = FillLevel::ALL
            .iter()
            .map(|&l| chrome.fill(l).alpha)
            .collect();
        assert!(fills.windows(2).all(|w| w[0] < w[1]), "{fills:?}");
        let structural: Vec<f64> = [
            StructuralFill::Hairline,
            StructuralFill::Border,
            StructuralFill::Divider,
        ]
        .iter()
        .map(|&s| chrome.structural(s).alpha)
        .collect();
        assert!(structural.windows(2).all(|w| w[0] < w[1]), "{structural:?}");
        assert_eq!(chrome.fill(FillLevel::Rest).color, chrome.foreground);
    }
    let file = ThemeFile::zen_ink();
    let ink = ChromeTheme::derive(&file, None);
    let expected = FillLevel::Hover.alpha() * ChromeTheme::INK_BOOST * fill_scale(&file);
    assert!((ink.fill(FillLevel::Hover).alpha - expected).abs() < 1e-12);
}

#[test]
fn a_flat_theme_takes_the_widest_fill_scale() {
    let mut flat = ThemeFile::zen_ink();
    flat.foreground = flat.background;
    assert_eq!(fill_scale(&flat), 1.8);
}

#[test]
fn on_accent_picks_the_side_that_contrasts_more() {
    let mut theme = ThemeFile::zen_ink();
    theme.palette[AccentSlot::Blue.ansi_index()] = hex("#101010");
    let chrome = ChromeTheme::derive(&theme, None);
    assert_eq!(chrome.on_accent, chrome.foreground);
}

#[test]
fn rgba_css_writes_three_decimals() {
    assert_eq!(
        hex("#0a0d14").with_alpha(0.5).css(),
        "rgba(10, 13, 20, 0.500)"
    );
}

#[test]
fn the_shadow_solve_matches_the_mac_calibration() {
    for (background, overlay, float, modal) in [
        ("#faf4ed", 0.1276, 0.1505, 0.2015),
        ("#8c8fa1", 0.18, 0.2303, 0.3074),
        ("#2e3440", 0.18, 0.30, 0.38),
        ("#080808", 0.18, 0.30, 0.38),
    ] {
        let mut theme = ThemeFile::zen_ink();
        theme.background = hex(background);
        let chrome = ChromeTheme::derive(&theme, None);
        for (tier, alpha) in ShadowTier::ALL.into_iter().zip([overlay, float, modal]) {
            let solved = chrome.shadow(tier).alpha;
            assert!(
                (solved - alpha).abs() < 0.0005,
                "{background} {tier:?}: {solved}"
            );
        }
    }
}

#[test]
fn the_raised_fills_and_shadows_match_the_mac_on_both_zen_themes() {
    let ink = ChromeTheme::derive(&ThemeFile::zen_ink(), None);
    let paper = ChromeTheme::derive(&ThemeFile::zen_paper(), None);
    let raised = |chrome: &ChromeTheme| ShadowTier::ALL.map(|tier| chrome.raised(tier).hex());
    assert_eq!(raised(&ink), ["#191d24", "#151920", "#11151c"]);
    assert_eq!(raised(&paper), ["#ffffff", "#ffffff", "#fefefd"]);
    assert_eq!(ink.chip_raised, hex("#24272f"));
    assert_eq!(paper.chip_raised, hex("#ffffff"));
    assert_eq!(paper.frame, hex("#edece9"));
    let alphas = |chrome: &ChromeTheme| ShadowTier::ALL.map(|tier| chrome.shadow(tier).alpha);
    assert_eq!(alphas(&ink), [0.18, 0.30, 0.38]);
    for (solved, mac) in alphas(&paper)
        .into_iter()
        .zip([0.127587, 0.150426, 0.201393])
    {
        assert!((solved - mac).abs() < 1e-6, "{solved}");
    }
}

#[test]
fn a_shadow_casts_by_the_side_of_dark_its_theme_is_on() {
    let ink = ChromeTheme::derive(&ThemeFile::zen_ink(), None);
    let paper = ChromeTheme::derive(&ThemeFile::zen_paper(), None);
    let casts = |chrome: &ChromeTheme| {
        ShadowTier::ALL.map(|tier| {
            let FloatShadow {
                blur, drop, room, ..
            } = chrome.shadow(tier);
            (blur, drop, room)
        })
    };
    assert_eq!(
        casts(&ink),
        [(4.0, 2.0, 12.0), (8.0, 3.0, 24.0), (12.0, 4.0, 36.0)]
    );
    assert_eq!(
        casts(&paper),
        [(10.0, 4.0, 24.0), (20.0, 8.0, 48.0), (30.0, 12.0, 72.0)]
    );
    assert_eq!(
        ink.shadow(ShadowTier::Float).css(),
        "0 3px 8px rgba(0, 0, 0, 0.300)"
    );
    assert_eq!(
        paper.shadow(ShadowTier::Float).css(),
        "0 8px 20px rgba(0, 0, 0, 0.150)"
    );
}

#[test]
fn deepened_tiles_match_the_mac_and_hold_a_white_glyph() {
    let ink = ChromeTheme::derive(&ThemeFile::zen_ink(), None);
    let paper = ChromeTheme::derive(&ThemeFile::zen_paper(), None);
    let tiles = |chrome: &ChromeTheme| AccentSlot::ALL.map(|slot| chrome.deepened(slot).hex());
    assert_eq!(
        tiles(&ink),
        [
            "#161b26", "#ba565e", "#3f8369", "#8b7248", "#5374bf", "#8466ba", "#3a7e8d", "#71767e",
            "#4a5468", "#ad5f65", "#507f6e", "#857350", "#6075a6", "#816ca3", "#4b7e89", "#747678"
        ]
    );
    assert_eq!(
        tiles(&paper),
        [
            "#767573", "#b5344a", "#0a7355", "#a16b00", "#2f5dd3", "#7a48c6", "#087083", "#565f73",
            "#667083", "#d02c4a", "#04805e", "#9e6d00", "#2f64f1", "#8a4ae2", "#047b8f", "#0e1422"
        ]
    );
    assert_eq!(ink.deepened_warning, hex("#8b7248"));
    assert_eq!(paper.deepened_warning, hex("#a16b00"));
    for chrome in [&ink, &paper] {
        for tile in chrome
            .deepened_hues
            .iter()
            .chain([&chrome.deepened_warning])
        {
            assert!(contrast_ratio(WHITE_GLYPH, *tile) >= SOLID_GLYPH_CONTRAST);
        }
    }
}

#[test]
fn a_hue_that_holds_a_white_glyph_is_kept_and_a_pale_one_darkens_no_further_than_it_must() {
    let navy = Rgb::new(20, 40, 120);
    assert_eq!(deepened(navy), navy);
    let pale = Rgb::new(240, 200, 120);
    let tile = deepened(pale);
    assert!(contrast_ratio(WHITE_GLYPH, tile) >= SOLID_GLYPH_CONTRAST);
    let step = (0..=100)
        .find(|&n| blend(Rgb::BLACK, pale, f64::from(n) / 100.0) == tile)
        .unwrap();
    let lighter = blend(Rgb::BLACK, pale, f64::from(step - 1) / 100.0);
    assert!(contrast_ratio(WHITE_GLYPH, lighter) < SOLID_GLYPH_CONTRAST);
}

#[test]
fn on_zen_paper_a_brand_hue_stands_off_the_shell_and_a_white_tile_does_not() {
    let paper = ChromeTheme::derive(&ThemeFile::zen_paper(), None);
    assert!(stands_off_shell(hex("#D97757"), paper.frame));
    assert!(!stands_off_shell(Rgb::WHITE, paper.frame));
}

#[test]
fn a_raised_fill_lifts_on_the_same_side_of_dark_and_clamps_at_white() {
    for palette in [ThemeFile::zen_ink(), ThemeFile::zen_paper()] {
        let chrome = ChromeTheme::derive(&palette, None);
        for tier in ShadowTier::ALL {
            let raised = chrome.raised(tier);
            assert_eq!(raised.is_dark(), chrome.background.is_dark());
            let lift = lightness(raised) - lightness(chrome.background);
            assert!(
                lift > 0.0 && lift < tier.lightening() + 0.5,
                "{tier:?} {lift}"
            );
        }
    }
    let mut white = ThemeFile::zen_paper();
    white.background = Rgb::WHITE;
    let chrome = ChromeTheme::derive(&white, None);
    assert_eq!(chrome.float_raised, Rgb::WHITE);
    assert_eq!(chrome.chip_raised, Rgb::WHITE);
}

#[test]
fn focus_rings_tints_and_stacked_fills_follow_the_mac_formulas() {
    for palette in [ThemeFile::zen_ink(), ThemeFile::zen_paper()] {
        let chrome = ChromeTheme::derive(&palette, None);
        assert_eq!(chrome.focus_ring(), chrome.ink(InkLevel::Muted));
        let badge = chrome.tint(chrome.accent, ChromeTheme::BADGE_TINT);
        assert_eq!(badge.color, chrome.accent);
        assert!((badge.alpha - 0.15 * 1.15).abs() < 1e-12);
        assert_eq!(chrome.tint(chrome.accent, 0.9).alpha, 1.0);
        let (hover, active) = (
            chrome.fill(FillLevel::Hover),
            chrome.fill(FillLevel::Active),
        );
        let stacked = chrome.fill_over(FillLevel::Hover, FillLevel::Active);
        assert_eq!(stacked.color, chrome.foreground);
        let expected = hover.alpha + active.alpha * (1.0 - hover.alpha);
        assert!((stacked.alpha - expected).abs() < 1e-12);
        assert!(stacked.alpha > active.alpha);
    }
    let structural = [
        StructuralFill::SettingsGroup,
        StructuralFill::Hairline,
        StructuralFill::Border,
        StructuralFill::Divider,
        StructuralFill::SwatchRing,
    ]
    .map(StructuralFill::alpha);
    assert_eq!(structural, [0.035, 0.08, 0.10, 0.15, 0.15]);
}

#[test]
fn a_layer_lies_over_another_unrounded_on_either_channel_scale() {
    let layer = |red, blue, alpha| ColorLayer {
        red,
        green: 0.0,
        blue,
        alpha,
    };
    assert_eq!(
        layer(1.0, 0.0, 0.25).over(layer(0.0, 1.0, 1.0)),
        layer(0.25, 0.75, 1.0)
    );
    assert_eq!(
        layer(255.0, 0.0, 0.25).over(layer(0.0, 255.0, 1.0)),
        layer(63.75, 191.25, 1.0)
    );
    assert_eq!(
        layer(1.0, 0.0, 0.5).over(layer(0.0, 1.0, 0.5)),
        layer(0.5 / 0.75, 0.25 / 0.75, 0.75)
    );
    assert_eq!(
        layer(1.0, 0.0, 0.0).over(layer(0.0, 1.0, 0.0)),
        layer(0.0, 0.0, 0.0)
    );
}

#[test]
fn a_surface_lays_a_tint_over_its_base() {
    let base = Rgb::WHITE.with_alpha(1.0);
    let tint = Rgb::new(0, 0, 255).with_alpha(0.5);
    assert_eq!(
        ChromeTheme::surface(tint, base),
        Rgb::new(128, 128, 255).with_alpha(1.0)
    );
    let clear = Rgb::BLACK.with_alpha(0.0);
    assert_eq!(ChromeTheme::surface(clear, clear).alpha, 0.0);
    let half = ChromeTheme::surface(tint, Rgb::WHITE.with_alpha(0.5));
    assert!((half.alpha - 0.75).abs() < 1e-12);
}

fn bundled() -> Vec<(String, ThemeFile)> {
    let folder = concat!(
        env!("CARGO_MANIFEST_DIR"),
        "/../../../apps/macos/Sources/ZenTerm/Themes"
    );
    let mut themes: Vec<_> = std::fs::read_dir(folder)
        .unwrap()
        .map(|entry| {
            let path = entry.unwrap().path();
            let name = path.file_stem().unwrap().to_string_lossy().into_owned();
            (
                name,
                ThemeFile::parse(&std::fs::read_to_string(path).unwrap()),
            )
        })
        .collect();
    themes.sort_by(|a, b| a.0.cmp(&b.0));
    assert!(themes.len() > 60, "only {} themes", themes.len());
    themes
}

fn lift_over(chrome: &ChromeTheme, color: Rgb) -> f64 {
    lightness(color) - lightness(chrome.background)
}

#[test]
fn a_hex_color_takes_the_six_characters_swift_reads_as_a_number() {
    assert_eq!(Rgb::from_hex("#+12345"), Some(Rgb::new(1, 0x23, 0x45)));
    assert_eq!(Rgb::from_hex("-00000"), Some(Rgb::BLACK));
    assert_eq!(Rgb::from_hex("-00001"), None);
    assert_eq!(Rgb::from_hex("+ab"), None);
    assert_eq!(Rgb::from_hex("-00"), None);
    assert_eq!(Rgb::from_hex("++1234"), None);
    assert_eq!(Rgb::from_hex("\u{200b}#fa0\u{a0}"), Some(hex("#ffaa00")));
    assert_eq!(Rgb::from_hex("#fa0\n"), None);
    assert_eq!(Rgb::from_hex(""), None);
    assert_eq!(Rgb::from_hex("##fa0"), None);
    assert_eq!(Rgb::from_hex("white"), None);
}

#[test]
fn a_theme_file_splits_into_lines_and_keys_as_swift_reads_them() {
    let ink = ThemeFile::zen_ink();
    let sets = |text: &str| ThemeFile::parse(text).background == Rgb::WHITE;
    for text in [
        "background = #ffffff\r\n",
        "a\rbackground=#ffffff",
        "a\u{2028}background = #ffffff",
        "a\u{85}background = #ffffff",
        "a\u{c}background = #ffffff",
        "\u{200b}background\u{a0}=\u{3000}#ffffff\u{200b}",
        "background = nope\nbackground = #ffffff",
        "background = #ffffff\nbackground = nope",
    ] {
        assert!(sets(text), "{text:?} sets no background");
    }
    for text in [
        "\u{feff}background = #ffffff",
        "  # background = #ffffff",
        "background =\u{338} #ffffff",
        "background == #ffffff",
        "background = #ffffff # white",
        "Background = #ffffff",
        "background #ffffff",
    ] {
        assert!(!sets(text), "{text:?} sets a background");
    }
    assert_eq!(ThemeFile::parse("").background, ink.background);
}

#[test]
fn a_palette_line_names_a_slot_from_0_to_15_as_a_whole_number() {
    let slot = |index: &str, n: usize| {
        ThemeFile::parse(&format!("palette = {index}=#010203")).palette[n] == Rgb::new(1, 2, 3)
    };
    assert!(slot("3", 3) && slot("+3", 3) && slot("-0", 0) && slot("015", 15));
    assert!(slot("\u{a0}3 ", 3));
    let ink = ThemeFile::zen_ink().palette;
    for index in ["16", "-1", "", "x", "1.0", "0x1", "99999999999999999999"] {
        let text = format!("palette = {index}=#010203");
        assert_eq!(ThemeFile::parse(&text).palette, ink, "{index:?}");
    }
    assert_eq!(ThemeFile::parse("palette = #010203").palette, ink);
}

#[test]
fn a_theme_names_its_search_colors() {
    let named = ThemeFile::parse(
        "search-foreground = #010101\nsearch-background = #020202\n\
         search-selected-foreground = #030303\nsearch-selected-background = #040404\n\
         selection-foreground = #050505\nselection-foreground = nope\n",
    );
    assert_eq!(named.search_foreground, Some(hex("#010101")));
    assert_eq!(named.search_background, Some(hex("#020202")));
    assert_eq!(named.search_selected_foreground, Some(hex("#030303")));
    assert_eq!(named.search_selected_background, Some(hex("#040404")));
    assert_eq!(named.selection_foreground, Some(hex("#050505")));
    let terminal = AppTheme::new(&named, None).terminal;
    assert_eq!(terminal.search_foreground, hex("#010101"));
    assert_eq!(terminal.search_background, hex("#020202"));
    assert_eq!(terminal.search_selected_foreground, hex("#030303"));
    assert_eq!(terminal.search_selected_background, hex("#040404"));
    assert_eq!(terminal.selection_foreground, hex("#050505"));
}

#[test]
fn a_theme_silent_on_its_highlights_takes_them_from_its_own_colors_and_the_accent() {
    let file =
        ThemeFile::parse("background = #000000\npalette = 5=#6496c8\ncursor-color = #ffffff");
    let theme = AppTheme::new(&file, Some(AccentSlot::Magenta));
    let terminal = &theme.terminal;
    assert_eq!(terminal.cursor, hex("#6496c8"));
    assert_eq!(terminal.selection_foreground, file.foreground);
    assert_eq!(terminal.search_foreground, file.foreground);
    assert_eq!(terminal.search_background, hex("#233546"));
    assert_eq!(terminal.search_selected_foreground, file.background);
    assert_eq!(terminal.search_selected_background, hex("#6496c8"));
}

#[test]
fn the_last_accent_line_wins_and_one_that_names_no_slot_is_handed_back() {
    let accent = |text: &str| {
        let file = ThemeFile::parse(text);
        (file.accent, file.unknown_accent)
    };
    assert_eq!(
        accent("accent-color = red\naccent-color = CYAN"),
        (Some(AccentSlot::Cyan), None)
    );
    assert_eq!(
        accent("accent-color = nope\naccent-color = cyan"),
        (Some(AccentSlot::Cyan), None)
    );
    assert_eq!(
        accent("accent-color = red\naccent-color = Nope"),
        (None, Some("Nope".into()))
    );
    assert_eq!(accent("accent-color ="), (None, Some(String::new())));
    assert_eq!(
        accent("accent-color = blac\u{212a}"),
        (Some(AccentSlot::Black), None)
    );
    assert_eq!(accent("background = #000000"), (None, None));
}

#[test]
fn no_text_is_zen_ink_and_a_silent_file_takes_blue() {
    let built_in = read_theme(None, None).theme;
    assert_eq!(built_in.theme_accent, AccentSlot::Green);
    assert_eq!(built_in.chrome.accent_slot, AccentSlot::Green);
    assert_eq!(built_in.terminal.cursor, hex("#6ee6b8"));
    let silent = read_theme(Some(String::new()), None).theme;
    assert_eq!(silent.theme_accent, AccentSlot::Blue);
    assert_eq!(silent.chrome.accent, hex("#6e9bff"));
    assert_eq!(silent.terminal.background, built_in.terminal.background);
    let typo = read_theme(Some("accent-color = teal".into()), None);
    assert_eq!(typo.unknown_accent.as_deref(), Some("teal"));
    assert_eq!(typo.theme, silent);
}

#[test]
fn the_configs_accent_overrides_the_themes_and_the_themes_stays_known() {
    let text = Some("accent-color = cyan".to_string());
    let theme = read_theme(text, Some(AccentSlot::Magenta)).theme;
    assert_eq!(theme.chrome.accent_slot, AccentSlot::Magenta);
    assert_eq!(theme.terminal.cursor, hex("#b58cff"));
    assert_eq!(theme.theme_accent, AccentSlot::Cyan);
}

#[test]
fn the_first_colorscheme_line_names_the_editors() {
    let named = |text: &str| nvim_colorscheme(text);
    assert_eq!(
        named("nvim-colorscheme = Kanagawa dragon \nnvim-colorscheme = other").as_deref(),
        Some("Kanagawa dragon")
    );
    assert_eq!(named("nvim-colorscheme =\nnvim-colorscheme = other"), None);
    assert_eq!(named("nvim-colorscheme =\u{338} nord"), None);
    assert_eq!(named("background = #000000"), None);
}

#[test]
fn a_short_list_of_colors_is_no_palette() {
    let colors: Vec<Rgb> = ThemeFile::zen_ink().palette.into();
    assert_eq!(
        Palette::try_from(colors.clone()).ok(),
        Some(ThemeFile::zen_ink().palette)
    );
    assert!(Palette::try_from(colors[..15].to_vec()).is_err());
}

#[test]
fn a_showcase_label_keeps_the_accent_that_reads_and_lifts_the_one_that_does_not() {
    let ink = ThemeFile::zen_ink();
    let bright = ChromeTheme::derive(&ink, Some(AccentSlot::Green));
    assert_eq!(bright.showcase_ink, bright.accent);
    let dim = ChromeTheme::derive(&ink, Some(AccentSlot::BrightBlack));
    let face = |chrome: &ChromeTheme| {
        let top = blend(chrome.foreground, chrome.background, 0.08);
        blend(chrome.accent, top, 0.12)
    };
    assert!(contrast_ratio(dim.accent, face(&dim)) < 4.5);
    assert!(contrast_ratio(dim.showcase_ink, face(&dim)) >= 4.5);
    assert_eq!(dim.showcase_ink, hex("#838c9c"));
    let flat = ThemeFile::parse("background = #808080\nforeground = #808080");
    let flat = ChromeTheme::derive(&flat, Some(AccentSlot::BrightBlack));
    assert_eq!(flat.showcase_ink, flat.foreground);
}

#[test]
fn contrast_matches_wcag() {
    assert!((contrast_ratio(Rgb::BLACK, Rgb::WHITE) - 21.0).abs() < 1e-9);
    assert!((contrast_ratio(Rgb::WHITE, Rgb::BLACK) - 21.0).abs() < 1e-9);
    assert!((contrast_ratio(hex("#777777"), Rgb::WHITE) - 4.48).abs() < 0.01);
}

#[test]
fn a_low_contrast_dark_theme_never_lifts_its_floats_onto_the_ink_color() {
    let murky = ThemeFile::parse("background = #202020\nforeground = #2e2e2e");
    let chrome = ChromeTheme::derive(&murky, None);
    assert_ne!(chrome.overlay_raised, murky.foreground);
    let separation = lift_over(&chrome, murky.foreground);
    assert!(lift_over(&chrome, chrome.overlay_raised) <= separation * INK_CLEARANCE + 0.5);
}

#[test]
fn every_bundled_theme_shows_a_border_and_keeps_its_tiers_in_order() {
    let target = StructuralFill::Border.alpha() * ChromeTheme::INK_BOOST * REFERENCE_SEPARATION;
    for (name, file) in bundled() {
        let chrome = ChromeTheme::derive(&file, None);
        let (over, under) = (
            perceived_luminance(file.foreground),
            perceived_luminance(file.background),
        );
        let shown = (over - under).abs() * chrome.border_alpha;
        assert!(shown > target * 0.92, "{name} shows a border at {shown}");
        let fills = FillLevel::ALL.map(|level| chrome.fill(level).alpha);
        assert!(fills.is_sorted_by(|a, b| a < b), "{name} {fills:?}");
        let shadows = ShadowTier::ALL.map(|tier| chrome.shadow(tier).alpha);
        assert!(
            shadows[0] > 0.0 && shadows.is_sorted(),
            "{name} {shadows:?}"
        );
        let inks = InkLevel::ALL.map(|level| chrome.ink_alpha(level));
        assert!(inks.is_sorted_by(|a, b| a < b), "{name} {inks:?}");
        for (ink, level) in inks.into_iter().zip(InkLevel::ALL) {
            assert!(ink >= level.alpha(), "{name} {level:?}");
            assert!(!chrome.is_dark || ink == level.alpha(), "{name} {level:?}");
        }
        if chrome.is_dark {
            assert_eq!(chrome.frame, file.background, "{name}");
        }
    }
}

#[test]
fn every_bundled_theme_labels_its_accent_in_the_higher_contrast_ink_at_rest_and_under_the_pointer()
{
    for (name, file) in bundled() {
        let chrome = ChromeTheme::derive(&file, None);
        let other = if chrome.on_accent == file.background {
            file.foreground
        } else {
            file.background
        };
        let rest = contrast_ratio(chrome.on_accent, chrome.accent);
        assert!(rest >= contrast_ratio(other, chrome.accent), "{name}");
        let hover = ChromeTheme::surface(
            chrome.tint(other, ChromeTheme::PRIMARY_HOVER_BLEND),
            chrome.accent.with_alpha(1.0),
        );
        let hovered = contrast_ratio(chrome.on_accent, hover.color);
        assert!(rest >= 2.5 && hovered >= 2.5, "{name} {rest} {hovered}");
    }
}

#[test]
fn every_bundled_theme_raises_each_tier_by_its_step_until_there_is_no_room_left() {
    for (name, file) in bundled() {
        let chrome = ChromeTheme::derive(&file, None);
        let room = if chrome.is_dark {
            lift_over(&chrome, file.foreground) * INK_CLEARANCE
        } else {
            lift_over(&chrome, Rgb::WHITE)
        };
        for tier in ShadowTier::ALL {
            let gained = lift_over(&chrome, chrome.raised(tier));
            let expected = tier.lightening().min(room.max(0.0));
            assert!(
                (gained - expected).abs() < 0.6,
                "{name} {tier:?} {gained} for {expected}"
            );
        }
    }
}

#[test]
fn every_bundled_theme_holds_a_white_glyph_on_every_solid_tile() {
    for (name, file) in bundled() {
        let chrome = ChromeTheme::derive(&file, None);
        for tile in chrome
            .deepened_hues
            .iter()
            .chain([&chrome.deepened_warning])
        {
            let ratio = contrast_ratio(WHITE_GLYPH, *tile);
            assert!(ratio >= SOLID_GLYPH_CONTRAST, "{name} {tile:?} {ratio}");
        }
    }
}

// Yellow is left out: no color that reads as yellow holds body text contrast on paper.
#[test]
fn zen_paper_holds_body_text_contrast_in_every_text_slot_but_yellow() {
    let paper = ThemeFile::zen_paper();
    let frame = ChromeTheme::derive(&paper, None).frame;
    for slot in (1..16).filter(|slot| slot % 8 != 3) {
        let color = paper.palette[slot];
        assert!(contrast_ratio(color, paper.background) >= 4.5, "{slot}");
        assert!(slot > 7 || contrast_ratio(color, frame) >= 4.5, "{slot}");
    }
    assert!(contrast_ratio(paper.foreground, paper.selection_background) >= 7.0);
}
