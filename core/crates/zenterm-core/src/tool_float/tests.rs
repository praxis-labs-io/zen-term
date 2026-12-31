use super::*;

const HOME: &str = "/Users/u";

fn line(value: &str) -> FloatLine {
    FloatLine::read(value, 0, HOME)
}

fn usable(value: &str, fallback_order: i64) -> Option<ConfigFloat> {
    FloatLine::read(value, fallback_order, HOME)
        .keyed(value, Platform::Linux)
        .ok()
        .map(|(keyed, _)| keyed.float)
}

fn parse(value: &str) -> Option<ConfigFloat> {
    usable(value, 0)
}

fn float(value: &str) -> ConfigFloat {
    parse(value).unwrap_or_else(|| panic!("{value} makes no float"))
}

fn problems(value: &str) -> Vec<FloatFieldProblem> {
    match line(value) {
        FloatLine::Read { problems, .. } => problems,
        FloatLine::Dropped { problem } => panic!("{value} was dropped: {problem:?}"),
    }
}

fn dropped(value: &str) -> FloatDrop {
    match line(value).keyed(value, Platform::Linux) {
        Err(problem) => problem,
        Ok((keyed, _)) => panic!("{value} made {keyed:?}"),
    }
}

fn slug_of(title: &str) -> Option<String> {
    parse(&format!("title:\"{title}\" command:c key:cmd+shift+j")).map(|f| f.id)
}

fn notes(problem: FloatDrop) -> bool {
    matches!(&problem, FloatDrop::MissingCommand { id, title } | FloatDrop::MissingKey { id, title }
        if id == "notes" && title == "Notes")
}

#[test]
fn a_minimal_line_uses_the_defaults() {
    let f = float("title:x command:foo key:cmd+shift+j");
    assert_eq!(f.id, "x");
    assert_eq!(f.command, "foo");
    assert_eq!(f.title, "x");
    assert_eq!(f.icon, DEFAULT_ICON);
    assert_eq!(f.icon, "square.on.square");
    assert_eq!(f.width_fraction, 0.85);
    assert_eq!(f.height_fraction, 0.85);
    assert!(!f.requires_git_repo);
    assert_eq!(f.key, "cmd+shift+j");
    assert_eq!(f.persist, FloatPersistence::Ephemeral);
    assert!(f.shows_in_toolbar);
    assert_eq!(f.dir, None);
    let value = "title:x command:foo key:cmd+shift+j";
    let (keyed, _) = line(value).keyed(value, Platform::Linux).unwrap();
    assert_eq!(
        keyed.chord,
        parse_chord("super+shift+j", Platform::Linux).unwrap()
    );
}

#[test]
fn git_true_requires_a_repo_in_any_case() {
    assert!(float("title:g command:lazygit key:cmd+shift+g git:true").requires_git_repo);
    assert!(float("title:x command:c key:cmd+shift+j git:True").requires_git_repo);
    assert!(float("title:x command:c key:cmd+shift+j git:TRUE").requires_git_repo);
    assert!(!float("title:x command:c key:cmd+shift+j git:yes").requires_git_repo);
}

#[test]
fn every_field_reads() {
    let f = float("command:top key:cmd+shift+t title:Monitor icon:gauge width:0.5 height:0.6");
    assert_eq!(f.title, "Monitor");
    assert_eq!(f.icon, "gauge");
    assert_eq!(f.width_fraction, 0.5);
    assert_eq!(f.height_fraction, 0.6);
}

#[test]
fn a_quoted_command_keeps_its_spaces() {
    assert_eq!(
        float("title:dev command:\"npm run dev\" key:cmd+shift+d").command,
        "npm run dev"
    );
}

#[test]
fn width_and_height_clamp_to_the_range() {
    let f = float("title:x command:c key:cmd+shift+j width:5 height:0");
    assert_eq!(f.width_fraction, 1.0);
    assert_eq!(f.height_fraction, 0.2);
}

#[test]
fn a_line_missing_a_required_field_makes_no_float() {
    assert_eq!(parse("command:foo key:cmd+shift+j"), None);
    assert_eq!(parse("title:x key:cmd+shift+j"), None);
    assert_eq!(parse("title:x command:foo"), None);
    assert_eq!(parse("title:x command:foo key:nope+"), None);
}

#[test]
fn each_dropped_line_names_what_it_misses_in_the_macs_order() {
    assert_eq!(
        dropped("command:foo key:cmd+shift+j"),
        FloatDrop::MissingTitle
    );
    let missing_command = dropped("title:Notes key:cmd+shift+n");
    assert!(
        matches!(missing_command, FloatDrop::MissingCommand { .. })
            && notes(missing_command.clone()),
        "{missing_command:?}"
    );
    let missing_key = dropped("title:Notes command:foo");
    assert!(
        matches!(missing_key, FloatDrop::MissingKey { .. }) && notes(missing_key.clone()),
        "{missing_key:?}"
    );
    assert!(matches!(
        dropped("title:Notes command:foo key:"),
        FloatDrop::MissingKey { .. }
    ));
    assert_eq!(
        dropped("title:Notes command:foo key:nope+"),
        FloatDrop::UnusableKey {
            id: "notes".into(),
            title: "Notes".into(),
            key: "nope+".into()
        }
    );
    assert_eq!(dropped("key:cmd+shift+j"), FloatDrop::MissingTitle);
    assert!(matches!(
        dropped("title:Notes"),
        FloatDrop::MissingCommand { .. }
    ));
}

#[test]
fn a_line_dropped_for_its_key_reports_only_the_key() {
    let value = "title:Notes command:c key:nope+ width:big persist:banana order:x";
    assert_eq!(problems(value).len(), 3, "the core reads every field");
    assert!(matches!(
        line(value).keyed(value, Platform::Linux),
        Err(FloatDrop::UnusableKey { .. })
    ));
    assert!(matches!(
        dropped("title:Notes command:c width:big"),
        FloatDrop::MissingKey { .. }
    ));
}

#[test]
fn the_key_is_handed_over_as_written() {
    let FloatLine::Read { float, problems } = line("title:x command:c key:cmd+opt+⏎") else {
        panic!("an unjudged key never drops the line");
    };
    assert_eq!(float.key, "cmd+opt+⏎");
    assert!(problems.is_empty());
}

#[test]
fn a_valid_float_has_no_problems() {
    assert!(problems("title:x command:c key:cmd+shift+j").is_empty());
    assert!(problems("title:Notes command:c key:cmd+shift+n").is_empty());
}

#[test]
fn an_unreadable_width_keeps_the_float_and_reports_it() {
    let value = "title:Notes command:c key:cmd+shift+n width:big";
    assert_eq!(float(value).width_fraction, DEFAULT_FRACTION);
    assert_eq!(
        problems(value),
        [FloatFieldProblem::FractionUnreadable {
            field: FractionField::Width,
            got: "big".into()
        }]
    );
}

#[test]
fn an_out_of_range_height_keeps_the_float_and_reports_the_clamp() {
    let value = "title:Notes command:c key:cmd+shift+n height:5";
    assert_eq!(float(value).height_fraction, 1.0);
    assert_eq!(
        problems(value),
        [FloatFieldProblem::FractionClamped {
            field: FractionField::Height,
            got: "5".into(),
            to: 1.0
        }]
    );
}

#[test]
fn a_non_integer_order_falls_back_to_the_line_order() {
    let value = "title:Notes command:c key:cmd+shift+n order:nope";
    assert_eq!(usable(value, 3).unwrap().order, 3);
    assert_eq!(
        problems(value),
        [FloatFieldProblem::OrderNotInteger { got: "nope".into() }]
    );
}

#[test]
fn an_unknown_persist_keeps_the_float_and_reports_it() {
    let value = "title:Notes command:c key:cmd+shift+n persist:banana";
    assert_eq!(float(value).persist, FloatPersistence::Ephemeral);
    assert_eq!(
        problems(value),
        [FloatFieldProblem::PersistUnknown {
            got: "banana".into()
        }]
    );
}

#[test]
fn field_problems_come_in_the_macs_order() {
    let value =
        "toolbar:maybe persist:x height:9 width:w order:o title:x command:c key:cmd+shift+j";
    assert_eq!(
        problems(value),
        [
            FloatFieldProblem::OrderNotInteger { got: "o".into() },
            FloatFieldProblem::FractionUnreadable {
                field: FractionField::Width,
                got: "w".into()
            },
            FloatFieldProblem::FractionClamped {
                field: FractionField::Height,
                got: "9".into(),
                to: 1.0
            },
            FloatFieldProblem::PersistUnknown { got: "x".into() },
            FloatFieldProblem::ToolbarUnknown {
                got: "maybe".into()
            },
        ]
    );
}

#[test]
fn the_id_is_the_slug_of_the_title() {
    for (title, slug) in [
        ("Open GitDash", "open-gitdash"),
        ("BTop", "btop"),
        ("Scratch Terminal", "scratch-terminal"),
        ("spotify_player", "spotify-player"),
        ("  Notes  ", "notes"),
        ("Rack 2", "rack-2"),
        ("日本語", "日本語"),
        ("Café Notes", "café-notes"),
    ] {
        assert_eq!(slug_of(title).as_deref(), Some(slug), "{title}");
    }
}

#[test]
fn the_slug_reads_characters_as_swift_does() {
    assert_eq!(
        slug("Cafe\u{301} Notes"),
        "cafe\u{301}-notes",
        "a mark stays on its letter"
    );
    assert_eq!(
        slug("İstanbul"),
        "i\u{307}stanbul",
        "İ lowercases to i and a mark"
    );
    assert_eq!(slug("ΟΔΟΣ"), "οδοσ", "no final-sigma rule");
    assert_eq!(slug("a-\u{301}b"), "a-b", "a mark on a dash is a dash");
    assert_eq!(slug("👩‍💻 Dev"), "dev");
    assert_eq!(slug("Ⅻ ½ ٣"), "ⅻ-½-٣", "every number kind counts");
    assert_eq!(slug("\u{915}\u{93f}"), "\u{915}\u{93f}");
    assert_eq!(slug("ǅ"), "ǆ");
}

#[test]
fn a_title_with_no_letter_or_number_makes_no_float() {
    assert_eq!(parse("title:🎉 command:foo key:cmd+shift+j"), None);
    assert_eq!(parse("title:\"---\" command:foo key:cmd+shift+j"), None);
    assert_eq!(
        dropped("title:🎉 command:foo key:cmd+shift+j"),
        FloatDrop::MissingTitle
    );
}

#[test]
fn a_legacy_id_field_is_ignored() {
    assert_eq!(
        float("id:legacy title:Notes command:foo key:cmd+shift+j").id,
        "notes"
    );
}

#[test]
fn order_parses_and_falls_back_to_the_line_order() {
    assert_eq!(float("order:7 title:x command:c key:cmd+shift+j").order, 7);
    assert_eq!(
        usable("title:x command:c key:cmd+shift+j", 3)
            .unwrap()
            .order,
        3
    );
    assert_eq!(
        usable("order:nope title:x command:c key:cmd+shift+j", 3)
            .unwrap()
            .order,
        3
    );
}

#[test]
fn order_reads_as_swifts_int_reads_it() {
    let order = |raw: &str| {
        usable(&format!("order:{raw} title:x command:c key:cmd+shift+j"), 9)
            .unwrap()
            .order
    };
    assert_eq!(order("+3"), 3);
    assert_eq!(order("-2"), -2);
    assert_eq!(order("007"), 7);
    assert_eq!(order("9223372036854775807"), i64::MAX);
    for bad in [
        "",
        "3.0",
        "1e2",
        "9223372036854775808",
        "+",
        "-",
        "٣",
        "0x1",
        "\" 3\"",
    ] {
        assert_eq!(order(bad), 9, "{bad:?}");
    }
}

#[test]
fn persist_defaults_to_ephemeral_and_reads_every_token() {
    let persist = |raw: &str| float(&format!("title:x command:c key:cmd+shift+j {raw}")).persist;
    assert_eq!(persist(""), FloatPersistence::Ephemeral);
    assert_eq!(persist("persist:none"), FloatPersistence::Ephemeral);
    assert_eq!(persist("persist:dir"), FloatPersistence::Directory);
    assert_eq!(persist("persist:window"), FloatPersistence::Window);
    assert_eq!(persist("persist:DIR"), FloatPersistence::Directory);
    assert_eq!(persist("persist:tab"), FloatPersistence::Ephemeral);
    assert_eq!(persist("persist:banana"), FloatPersistence::Ephemeral);
    assert_eq!(
        float("title:x command:c key:cmd+shift+j persist:tab").id,
        "x"
    );
}

#[test]
fn toolbar_defaults_to_shown_and_an_unknown_value_keeps_it_shown() {
    let shown =
        |raw: &str| float(&format!("title:x command:c key:cmd+shift+j {raw}")).shows_in_toolbar;
    assert!(shown(""));
    assert!(!shown("toolbar:false"));
    assert!(!shown("toolbar:FALSE"));
    assert!(shown("toolbar:TRUE"));
    assert!(shown("toolbar:maybe"));
    assert_eq!(
        problems("title:x command:c key:cmd+shift+j toolbar:maybe"),
        [FloatFieldProblem::ToolbarUnknown {
            got: "maybe".into()
        }]
    );
}

#[test]
fn dir_expands_home_and_keeps_quoted_spaces() {
    let dir = |raw: &str| float(&format!("title:x command:c key:cmd+shift+j {raw}")).dir;
    assert_eq!(dir(""), None);
    assert_eq!(dir("dir:~/notes").as_deref(), Some("/Users/u/notes"));
    assert_eq!(
        dir("dir:\"/tmp/my notes\"").as_deref(),
        Some("/tmp/my notes")
    );
    let pinned = float("title:x command:c key:cmd+shift+j dir:/tmp persist:dir");
    assert_eq!(pinned.persist, FloatPersistence::Directory);
    assert_eq!(pinned.dir.as_deref(), Some("/tmp"));
}

fn accounts(name: &str) -> Option<String> {
    (name == "bob").then(|| "/home/bob".to_string())
}

#[test]
fn dir_resolves_dots_and_trims_space_separators() {
    for (raw, expected) in [
        ("~", Some("/Users/u")),
        ("~/", Some("/Users/u")),
        ("~/a/../b/./c/", Some("/Users/u/b/c")),
        ("/a//b", Some("/a/b")),
        ("/..", Some("/")),
        ("/a/../../b", Some("/b")),
        ("rel/../x", Some("x")),
        ("../x", Some("../x")),
        (".", Some(".")),
        ("~bob/x", Some("/home/bob/x")),
        ("~bob", Some("/home/bob")),
        ("~bob/../x", Some("/home/x")),
        ("~nobody/x", Some("~nobody/x")),
        ("a~/x", Some("a~/x")),
        ("\u{a0}/tmp\t", Some("/tmp")),
        (" ", None),
        ("\u{3000}", None),
    ] {
        assert_eq!(
            resolved_dir(raw, HOME, accounts).as_deref(),
            expected,
            "{raw:?}"
        );
    }
    assert_eq!(
        resolved_dir("~/x", "/home/u/", accounts).as_deref(),
        Some("/home/u/x")
    );
    assert_eq!(
        float("title:x command:c key:cmd+shift+j dir:\" \"").dir,
        None
    );
}

#[test]
fn quotes_hold_spaces_anywhere_in_a_token_and_an_unclosed_quote_runs_to_the_end() {
    assert_eq!(
        float("title:x command:a\"b c\"d key:cmd+shift+j").command,
        "a\"b c\"d"
    );
    assert_eq!(
        fields("title:dev key:cmd+shift+d command:\"htop")["command"],
        "\"htop"
    );
    let unclosed = dropped("title:dev command:\"htop key:cmd+shift+d");
    assert!(
        matches!(unclosed, FloatDrop::MissingKey { .. }),
        "{unclosed:?}"
    );
    assert_eq!(
        fields("title:dev command:\"htop key:cmd+shift+d")["command"],
        "\"htop key:cmd+shift+d"
    );
    assert_eq!(
        fields("\"title:a b\" command:c")["\"title"],
        "a b\"",
        "a quote before the field name stays in the name"
    );
    assert_eq!(fields("title:\"\"")["title"], "");
    assert_eq!(fields("title:\"")["title"], "\"");
}

#[test]
fn a_later_field_wins_a_colon_splits_once_and_a_token_without_one_is_skipped() {
    let f = float("title:a title:b junk command:a:b key:cmd+shift+j icon: width:");
    assert_eq!(f.title, "b");
    assert_eq!(f.command, "a:b");
    assert_eq!(f.icon, "");
    assert_eq!(f.width_fraction, DEFAULT_FRACTION);
    assert_eq!(
        problems("title:x command:c key:cmd+shift+j width:"),
        [FloatFieldProblem::FractionUnreadable {
            field: FractionField::Width,
            got: String::new()
        }]
    );
    assert_eq!(
        float("title:\"x:y\" command:c key:cmd+shift+j").title,
        "x:y"
    );
}

#[test]
fn every_unicode_space_separates_tokens_outside_quotes() {
    for space in ['\u{a0}', '\u{3000}', '\u{2003}', '\u{85}', '\u{2028}', '\t'] {
        let f = float(&format!("title:x{space}command:c{space}key:cmd+shift+j"));
        assert_eq!(f.command, "c", "{space:?}");
        let quoted = float(&format!("title:x command:\"a{space}b\" key:cmd+shift+j"));
        assert_eq!(quoted.command, format!("a{space}b"), "{space:?}");
    }
}

#[test]
fn a_quote_or_colon_with_a_mark_on_it_is_neither() {
    let value = "title:x command:\"\u{301}a b\" key:cmd+shift+j";
    assert_eq!(
        fields(value)["command"],
        "\"\u{301}a",
        "the marked quote opens nothing"
    );
    assert_eq!(
        fields(value).get("key"),
        None,
        "the closing quote opened one"
    );
    assert_eq!(fields("title:\u{301}x").get("title"), None);
    assert_eq!(
        fields("title:x\u{a0}\u{301}command:c")["command"],
        "c",
        "a marked space still separates"
    );
}

#[test]
fn numbers_read_as_swift_reads_them() {
    let width =
        |raw: &str| float(&format!("title:x command:c key:cmd+shift+j width:{raw}")).width_fraction;
    assert_eq!(width("0x1p-1"), 0.5);
    assert_eq!(width("+.5"), 0.5);
    assert_eq!(width("1e-1"), 0.2);
    assert_eq!(width("-0"), 0.2);
    for raw in ["nan", "inf", "1e400", "0x1p", "\" 0.5\"", "0,5"] {
        assert_eq!(width(raw), DEFAULT_FRACTION, "{raw}");
        assert!(
            matches!(
                problems(&format!("title:x command:c key:cmd+shift+j width:{raw}"))[..],
                [FloatFieldProblem::FractionUnreadable { .. }]
            ),
            "{raw}"
        );
    }
    assert_eq!(
        problems("title:x command:c key:cmd+shift+j width:0x1p3"),
        [FloatFieldProblem::FractionClamped {
            field: FractionField::Width,
            got: "0x1p3".into(),
            to: 1.0
        }]
    );
}

#[test]
fn the_lines_the_mac_writes_read_back() {
    let f = float(
        "order:1 title:\"Open GitDash\" key:cmd+shift+g icon:chart.bar command:\"npm run dev\" width:0.9 height:0.8 git:true",
    );
    assert_eq!(
        (f.id.as_str(), f.order, f.title.as_str(), f.icon.as_str()),
        ("open-gitdash", 1, "Open GitDash", "chart.bar")
    );
    assert_eq!(f.command, "npm run dev");
    assert_eq!((f.width_fraction, f.height_fraction), (0.9, 0.8));
    assert!(f.requires_git_repo);
    assert_eq!(f.key, "cmd+shift+g");
    let hidden = float("order:1 title:dev key:cmd+shift+d command:vim toolbar:false");
    assert!(!hidden.shows_in_toolbar);
    assert_eq!(hidden.command, "vim");
    let lazygit = float(
        "order:1 title:\"Open Lazygit\" key:cmd+g icon:git command:lazygit height:0.78 git:true persist:dir",
    );
    assert_eq!(lazygit.persist, FloatPersistence::Directory);
    assert_eq!(lazygit.height_fraction, 0.78);
    assert_eq!(lazygit.width_fraction, DEFAULT_FRACTION);
    assert_eq!(
        float("order:1 title:notes key:cmd+shift+n command:vim dir:~/notes")
            .dir
            .as_deref(),
        Some("/Users/u/notes")
    );
    assert_eq!(
        float("order:1 title:tmp key:cmd+shift+t command:vim dir:/tmp/x")
            .dir
            .as_deref(),
        Some("/tmp/x")
    );
    assert_eq!(
        float("order:1 title:note key:cmd+shift+n command:\"echo #1\"").command,
        "echo #1"
    );
}

#[test]
fn the_id_reads_from_the_title_whether_or_not_the_line_is_usable() {
    assert_eq!(
        config_float_id("title:\"Open GitDash\"".into()).as_deref(),
        Some("open-gitdash")
    );
    assert_eq!(config_float_id("command:x".into()), None);
    assert_eq!(config_float_id("title:---".into()), None);
}

#[test]
fn setting_a_field_replaces_its_last_token_or_goes_first() {
    let dev = " title:dev  command:\"run 'a b'\" key:cmd+shift+d  ";
    assert_eq!(
        setting_field(dev, "toolbar", "false").as_deref(),
        Some(" toolbar:false title:dev  command:\"run 'a b'\" key:cmd+shift+d  ")
    );
    assert_eq!(
        setting_field(
            " title:top command:htop key:cmd+shift+t toolbar:true",
            "toolbar",
            "false"
        )
        .as_deref(),
        Some(" title:top command:htop key:cmd+shift+t toolbar:false")
    );
    let unclosed = " title:dev key:cmd+shift+d command:\"htop";
    let set = setting_field(unclosed, "toolbar", "false").unwrap();
    assert_eq!(
        set,
        " toolbar:false title:dev key:cmd+shift+d command:\"htop"
    );
    assert_eq!(fields(&set)["command"], "\"htop");
    assert_eq!(
        setting_field("toolbar:true x toolbar:maybe", "toolbar", "false").as_deref(),
        Some("toolbar:true x toolbar:false")
    );
    assert_eq!(
        setting_field("toolbarx:1 title:a", "toolbar", "false").as_deref(),
        Some("toolbar:false toolbarx:1 title:a")
    );
    assert_eq!(
        setting_field("title:a command:\"x toolbar:true\"", "toolbar", "false").as_deref(),
        Some("toolbar:false title:a command:\"x toolbar:true\""),
        "a field inside a quoted value is no field"
    );
    assert_eq!(setting_field("  ", "toolbar", "false"), None);
    assert_eq!(
        setting_field("toolbar:\u{301}x title:a", "toolbar", "false").as_deref(),
        Some("toolbar:false toolbar:\u{301}x title:a")
    );
}

#[test]
fn display_order_keeps_a_repeated_ids_last_line_and_sorts_stably() {
    let place = |id: &str, order| FloatPlace {
        id: id.into(),
        order,
    };
    assert_eq!(
        display_order(&[place("c", 3), place("a", 1), place("b", 2)]),
        [1, 2, 0]
    );
    assert_eq!(
        display_order(&[place("a", 1), place("b", 1), place("c", 1)]),
        [0, 1, 2]
    );
    assert_eq!(
        display_order(&[place("a", 0), place("b", 1), place("a", 2)]),
        [1, 2]
    );
    assert_eq!(
        display_order(&[place("a", 5), place("b", 1), place("c", 2)]),
        [1, 2, 0]
    );
}

#[test]
fn the_defaults_and_the_clamp_are_the_macs() {
    let defaults = config_float_defaults();
    assert_eq!(defaults.icon, "square.on.square");
    assert_eq!(defaults.fraction, 0.85);
    assert_eq!(defaults.persist, FloatPersistence::Ephemeral);
    assert_eq!((defaults.fraction_min, defaults.fraction_max), (0.2, 1.0));
    assert_eq!(clamped_fraction(0.1), 0.2);
    assert_eq!(clamped_fraction(1.5), 1.0);
    assert_eq!(clamped_fraction(0.5), 0.5);
}

#[test]
fn an_account_home_comes_from_the_user_database() {
    let root = system_account_home("root").expect("every system has a root account");
    assert!(root.starts_with('/'));
    assert_eq!(system_account_home("no-such-account-zen-1626"), None);
    assert_eq!(system_account_home("a\0b"), None);
}
