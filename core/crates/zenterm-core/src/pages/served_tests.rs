use super::{
    FolderChangeFacts, PageRenderers, PageThemeWhen, page_may_show_code, page_scripts,
    page_theme_when, reloads_on_folder_change, serve_again_delay_ms, served_address, served_file,
    served_folder_of, serving_folder, unheld_folders,
};

const BASE: &str = "http://127.0.0.1:4000/site/";

#[test]
fn a_served_path_cannot_move_above_its_folder() {
    let outside = format!("{BASE}sub%2f%2e%2e%2f%2e%2e%2foutside.html");
    assert_eq!(served_file(outside, BASE.into(), "/tmp/site".into()), None);
    for climbing in ["../x", "a/../../x", "./x", "%2Fetc/passwd", "a%00b"] {
        assert_eq!(
            served_file(format!("{BASE}{climbing}"), BASE.into(), "/tmp/site".into()),
            None,
            "{climbing}"
        );
    }
    assert_eq!(
        served_file(
            format!("{BASE}sub/inside.html"),
            BASE.into(),
            "/tmp/site".into()
        ),
        Some("/tmp/site/sub/inside.html".into())
    );
    assert_eq!(
        served_file(
            "http://127.0.0.1:4001/site/a.html".into(),
            BASE.into(),
            "/tmp/site".into()
        ),
        None
    );
}

#[test]
fn a_served_file_keeps_the_section_and_query_its_link_names() {
    let link = format!("{BASE}my%20guide.md?view=a%26b#set%20up");
    let file = served_file(link.clone(), BASE.into(), "/tmp/site".into()).unwrap();
    assert_eq!(file, "/tmp/site/my guide.md");
    assert_eq!(
        served_address(
            file,
            "/tmp/site".into(),
            BASE.into(),
            Some("view=a%26b".into()),
            Some("set%20up".into())
        ),
        link
    );
}

#[test]
fn a_served_address_escapes_what_a_path_component_cannot_hold() {
    assert_eq!(
        served_address(
            "/tmp/site/a b/#1?é.html".into(),
            "/tmp/site/".into(),
            BASE.into(),
            None,
            None
        ),
        format!("{BASE}a%20b/%231%3F%C3%A9.html")
    );
}

#[test]
fn a_file_is_served_from_the_folder_that_holds_it_and_a_folder_from_itself() {
    assert_eq!(
        served_folder_of("/tmp/site/index.html".into(), false),
        "/tmp/site"
    );
    assert_eq!(served_folder_of("/index.html".into(), false), "/");
    assert_eq!(served_folder_of("/tmp/site/".into(), true), "/tmp/site/");
}

#[test]
fn a_restored_file_finds_the_deepest_folder_that_served_it() {
    let folders = vec![
        "/tmp".to_string(),
        "/tmp/site".to_string(),
        "/tmp/si".to_string(),
    ];
    assert_eq!(
        serving_folder("/tmp/site/docs/a.html".into(), folders.clone()),
        Some("/tmp/site".into())
    );
    assert_eq!(serving_folder("/var/a.html".into(), folders), None);
}

#[test]
fn a_folder_is_asked_for_again_slower_each_time_up_to_five_seconds() {
    let delays: Vec<u64> = (0..7).map(serve_again_delay_ms).collect();
    assert_eq!(delays, [250, 500, 1000, 2000, 5000, 5000, 5000]);
}

#[test]
fn a_folder_no_page_holds_stops_being_served() {
    let served = vec!["/a".to_string(), "/b".to_string()];
    assert_eq!(unheld_folders(served, vec!["/b".into()]), ["/a"]);
}

#[test]
fn only_a_page_showing_a_file_from_the_changed_folder_reloads_with_nothing_else_loading() {
    let showing = FolderChangeFacts {
        base: Some(BASE.into()),
        shown: Some(format!("{BASE}index.html")),
        ..FolderChangeFacts::default()
    };
    assert!(reloads_on_folder_change(showing.clone()));
    let elsewhere = FolderChangeFacts {
        shown: Some("http://localhost:3000/".into()),
        ..showing.clone()
    };
    assert!(!reloads_on_folder_change(elsewhere));
    for busy in [
        FolderChangeFacts {
            ended: true,
            ..showing.clone()
        },
        FolderChangeFacts {
            serving: true,
            ..showing.clone()
        },
        FolderChangeFacts {
            opening: true,
            ..showing.clone()
        },
        FolderChangeFacts {
            covers_committed: true,
            ..showing.clone()
        },
        FolderChangeFacts {
            base: None,
            ..showing
        },
    ] {
        assert!(!reloads_on_folder_change(busy.clone()), "{busy:?}");
    }
}

#[test]
fn only_a_served_page_or_rendered_markdown_takes_the_theme() {
    let all = PageRenderers {
        markdown: true,
        code: true,
        table: true,
    };
    let site = page_scripts(Some("/a.html".into()), false, false, all);
    assert_eq!(page_theme_when(site), PageThemeWhen::Never);
    assert!(!site.bridge);
    let dev = page_scripts(Some("/a.html".into()), false, true, all);
    assert_eq!(page_theme_when(dev), PageThemeWhen::Never);
    assert!(dev.bridge);
    let served = page_scripts(Some("/t/a.html".into()), true, true, all);
    assert_eq!(page_theme_when(served), PageThemeWhen::Always);
    let markdown = page_scripts(Some("/notes.MD".into()), false, false, all);
    assert_eq!(page_theme_when(markdown), PageThemeWhen::RendersMarkdown);
    let without = page_scripts(
        Some("/notes.md".into()),
        false,
        false,
        PageRenderers::default(),
    );
    assert_eq!(page_theme_when(without), PageThemeWhen::Never);
}

#[test]
fn only_a_served_file_that_can_be_text_carries_the_code_renderer() {
    let all = PageRenderers {
        markdown: true,
        code: true,
        table: true,
    };
    let code = |path: &str, served: bool| page_scripts(Some(path.into()), served, true, all).code;
    assert!(code("/t/App.swift", true));
    assert!(code("/t/Makefile", true));
    assert!(!code("/t/App.swift", false));
    for path in ["/t/index.html", "/t/notes.md", "/t/docs/", "/t/sales.csv"] {
        assert!(!code(path, true), "{path}");
        assert!(!page_may_show_code(path.into()), "{path}");
    }
    let table = |path: &str, served: bool| page_scripts(Some(path.into()), served, true, all).table;
    assert!(table("/t/sales.csv", true));
    assert!(table("/t/SALES.TSV", true));
    assert!(!table("/t/sales.csv", false));
    assert!(!table("/t/App.swift", true));
}

#[test]
fn a_served_folder_maps_back_to_itself_so_it_is_served_again_and_not_its_parent() {
    let folder =
        |address: &str| served_file(format!("{BASE}{address}"), BASE.into(), "/tmp/site".into());
    assert_eq!(folder("").as_deref(), Some("/tmp/site/"));
    assert_eq!(folder("?tab=2").as_deref(), Some("/tmp/site/"));
    assert_eq!(folder("docs/").as_deref(), Some("/tmp/site/docs/"));
    assert_eq!(folder("docs").as_deref(), Some("/tmp/site/docs"));
    assert_eq!(
        served_file(BASE.into(), BASE.into(), "/".into()).as_deref(),
        Some("/")
    );
}
