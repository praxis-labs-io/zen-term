use super::*;

const HOME: &str = "/Users/me";
const WORKSPACE: &str = "/Users/me/Dev/app";

fn here(text: &str) -> TypedPage {
    let home = HOME.to_string();
    read_typed_page(text, &PageFiles::Here { home }, false)
}

fn elsewhere(text: &str) -> TypedPage {
    read_typed_page(text, &PageFiles::Elsewhere { has_folder: true }, false)
}

fn address(text: &str) -> Option<String> {
    here(text).address
}

fn refused(refusal: PageRefusal) -> TypedPage {
    TypedPage {
        file: None,
        address: None,
        needs_host: false,
        otherwise: PageFallback::Refused { refusal },
    }
}

fn refusal(typed: TypedPage) -> Option<PageRefusal> {
    match typed.otherwise {
        PageFallback::Refused { refusal } => Some(refusal),
        PageFallback::Search { .. } => None,
    }
}

fn search(typed: TypedPage) -> Option<String> {
    match typed.otherwise {
        PageFallback::Search { address } => Some(address),
        PageFallback::Refused { .. } => None,
    }
}

fn parts(path: &str) -> Vec<String> {
    path.split('/')
        .filter(|part| !part.is_empty())
        .map(String::from)
        .collect()
}

fn site(address: &str, host: &str, port: Option<i64>) -> AddressLabel {
    let (scheme, _) = address.split_once(':').unwrap();
    site_label(address, scheme, Some(host.to_string()), port)
}

fn file(path: &str) -> AddressLabel {
    file_label(path, Some(WORKSPACE.to_string()), HOME)
}

#[test]
fn http_and_https_to_a_loopback_host_are_loopback() {
    for host in [
        "localhost",
        "LocalHost",
        "app.localhost",
        "a.b.LOCALHOST",
        "127.0.0.1",
        "::1",
        "[::1]",
        "0.0.0.0",
    ] {
        assert!(is_loopback_page("http", host), "{host}");
        assert!(is_loopback_page("HTTPS", host), "{host}");
    }
}

#[test]
fn a_host_that_only_looks_like_loopback_is_not() {
    for host in [
        "",
        "localhost.example.com",
        "localhost.localdomain",
        "127.0.0.1.example.com",
        "127.0.0.1.nip.io",
        "0.0.0.0.example.com",
        "[::1].example.com",
        "xlocalhost",
        "my-localhost",
        "localhost-example.com",
        "localhost.",
        "app.localhost.",
        "127.0.0.1.",
        "127.0.0.2",
        "127.1",
        "2130706433",
        "0x7f000001",
        "0",
        "::",
        "[::]",
        "::ffff:127.0.0.1",
        "0:0:0:0:0:0:0:1",
        "localhost:3000",
        "localhost@example.com",
        "localhost/",
        " localhost",
        "localhost\n",
        "localhost\0",
        "localhost\0.example.com",
        "loc\u{430}lhost",
        "localho\u{17f}t",
        "\u{ff4c}ocalhost",
        "local\u{200b}host",
        "localhost\u{301}",
        "app.localhost\u{301}",
        "app.\u{301}localhost",
        "localhost\u{3002}",
        "127\u{3002}0\u{3002}0\u{3002}1",
    ] {
        assert!(!is_loopback_page("http", host), "{host:?}");
        assert!(!is_loopback_page("https", host), "{host:?}");
    }
}

#[test]
fn only_http_and_https_are_loopback() {
    for scheme in [
        "", "file", "ws", "ftp", "about", "zen", "http:", "httpss", " http",
    ] {
        assert!(!is_loopback_page(scheme, "localhost"), "{scheme:?}");
    }
}

#[test]
fn typed_text_that_only_looks_like_loopback_never_takes_http() {
    for text in [
        "localhost.example.com",
        "127.0.0.1.example.com/x",
        "0.0.0.0.example.com:80",
        "xlocalhost.com",
        "[::1].example.com",
        "localhost@example.com",
        "localhost:80@example.com",
        "localhost\\@example.com",
        "127.0.0.1@example.com",
    ] {
        let scheme = address(text).map(|address| address.split_once(':').unwrap().0.to_string());
        let looks_local = matches!(text, "[::1].example.com" | "localhost:80@example.com");
        assert_eq!(scheme.as_deref() == Some("http"), looks_local, "{text}");
    }
}

#[test]
fn a_host_takes_https_and_a_loopback_one_http() {
    for (text, expected) in [
        ("example.com", "https://example.com"),
        ("example.com:8443/a?b=c", "https://example.com:8443/a?b=c"),
        ("b\u{fc}cher.example/x", "https://b\u{fc}cher.example/x"),
        ("localhost", "http://localhost"),
        ("localhost:3000/docs", "http://localhost:3000/docs"),
        ("LocalHost:3000", "http://LocalHost:3000"),
        ("app.localhost", "http://app.localhost"),
        ("127.0.0.1:8080", "http://127.0.0.1:8080"),
        ("0.0.0.0:8080", "http://0.0.0.0:8080"),
        ("[::1]:3000/docs", "http://[::1]:3000/docs"),
    ] {
        assert_eq!(address(text).as_deref(), Some(expected), "{text}");
        assert!(!here(text).needs_host, "{text}");
    }
}

#[test]
fn text_that_names_no_host_or_file_runs_a_search() {
    for (text, query) in [
        ("swift concurrency", "swift%20concurrency"),
        ("settings", "settings"),
        ("a+b=c&d", "a%2Bb%3Dc%26d"),
        ("100% caf\u{e9}?", "100%25%20caf%C3%A9?"),
        ("example.com is down", "example.com%20is%20down"),
        ("user@example.com", "user@example.com"),
        ("a.b_c", "a.b_c"),
        ("example.", "example."),
    ] {
        let typed = here(text);
        assert_eq!(typed.address, None, "{text}");
        assert_eq!(
            search(typed),
            Some(format!("https://duckduckgo.com/?q={query}")),
            "{text}"
        );
    }
}

#[test]
fn an_address_with_its_own_scheme_goes_to_the_parser_as_typed() {
    for (text, needs_host) in [
        ("https://example.com/a?b=c", true),
        ("HTTP://Example.com", true),
        ("https:docs", true),
        ("http://", true),
        ("file:///tmp/a.html", false),
        ("FILE:a.html", false),
    ] {
        let typed = here(text);
        assert_eq!(typed.address.as_deref(), Some(text));
        assert_eq!(typed.needs_host, needs_host, "{text}");
    }
    assert_eq!(address("mailto:me"), None);
    assert_eq!(address("ftp://example.com"), None);
    assert_eq!(address("javascript:alert(1)"), None);
}

#[test]
fn surrounding_space_and_breaks_are_trimmed_and_inner_ones_refused() {
    assert_eq!(
        address(" \u{a0}\u{3000}localhost:3000/docs\n\u{2028}").as_deref(),
        Some("http://localhost:3000/docs")
    );
    for text in ["", " \n ", "\u{200b}\u{3000}"] {
        assert_eq!(here(text), refused(PageRefusal::Empty));
        assert_eq!(elsewhere(text), refused(PageRefusal::Empty));
    }
    for text in [
        "http://localhost:3000/a\nhttp://localhost:3000/b",
        "localhost:3000/\ta",
        "a\0b",
        "a\u{85}b",
        "example\u{ad}.com",
        "example.com/\u{202e}lmth",
        "\u{feff}example.com",
        "a\u{e0041}b",
    ] {
        assert_eq!(
            here(text),
            refused(PageRefusal::ControlCharacter),
            "{text:?}"
        );
    }
}

#[test]
fn any_text_with_no_scheme_may_name_a_file_here() {
    for (text, path) in [
        ("notes", "notes"),
        ("./docs/a.html", "./docs/a.html"),
        ("/etc/hosts", "/etc/hosts"),
        ("docs/a.html//", "docs/a.html"),
        ("~/", HOME),
        ("//", "/"),
        ("example.com", "example.com"),
        ("https:docs", "https:docs"),
        ("~", HOME),
        ("~/a b.html", "/Users/me/a b.html"),
        ("~no-such-account/a.html", "~no-such-account/a.html"),
        ("caf\u{e9}", "caf\u{e9}"),
        ("cafe\u{301}", "cafe\u{301}"),
    ] {
        assert_eq!(here(text).file.as_deref(), Some(path), "{text}");
    }
    let homeless = PageFiles::Here { home: "".into() };
    let typed = read_typed_page("~", &homeless, false);
    assert_eq!(typed.file.as_deref(), Some(""));
    assert_eq!(here("https://example.com").file, None);
    assert_eq!(here("file:///a.html").file, None);
}

#[test]
fn only_a_path_names_a_file_on_another_machine() {
    let typed = |text: &str, has_folder| {
        read_typed_page(text, &PageFiles::Elsewhere { has_folder }, true).file
    };
    for text in ["/home/drew/index.html", "/etc/hosts", "/etc/hosts/"] {
        assert_eq!(typed(text, false).as_deref(), Some(text));
        assert_eq!(typed(text, true).as_deref(), Some(text));
    }
    for text in ["./page.html", "../page", "report.html", "docs/report.HTM"] {
        assert_eq!(typed(text, false), None, "{text}");
        assert_eq!(typed(text, true).as_deref(), Some(text));
    }
    for text in [
        "notes",
        "localhost:3000",
        "example.com/a.html",
        "swift concurrency",
    ] {
        assert_eq!(typed(text, true), None, "{text}");
    }
    assert_eq!(
        elsewhere("localhost:3000").address.as_deref(),
        Some("http://localhost:3000")
    );
    for text in ["~", "~/notes.html", "~drew/a"] {
        assert_eq!(elsewhere(text), refused(PageRefusal::HomeOnAnotherMachine));
    }
}

#[test]
fn text_shaped_like_a_path_is_refused_only_when_a_file_is_required() {
    let required = |text: &str| {
        let home = HOME.to_string();
        read_typed_page(text, &PageFiles::Here { home }, true)
    };
    for path in ["/home/drew/index.html", "~/a.html", "missing.html"] {
        let path = path.to_string();
        assert_eq!(
            refusal(required(&path)),
            Some(PageRefusal::UnresolvedFile { path: path.clone() })
        );
        assert_eq!(refusal(here(&path)), None);
    }
    assert_eq!(refusal(required("swift concurrency")), None);
}

#[test]
fn a_path_starts_like_one_or_names_an_html_file_and_no_host() {
    for text in [
        "/",
        "/etc/hosts",
        "./docs",
        "../docs",
        "~",
        "~drew",
        "report.html",
        "docs/Report.HTM",
        "a:b.html",
        "example.com.html",
    ] {
        assert!(is_path_shaped(text), "{text}");
    }
    for text in [
        "",
        "docs",
        "docs/readme.md",
        "example.com",
        "example.com/a.html",
        "localhost/a.html",
        "LOCALHOST/a.html",
        "devbox:3000/a.html",
        "https://example.com/a.html",
        "file:///a.html",
        "a.html\u{301}",
        "/\u{301}a",
    ] {
        assert!(!is_path_shaped(text), "{text}");
    }
}

#[test]
fn a_refusal_says_what_is_wrong() {
    let path = "/a.html".to_string();
    assert_eq!(
        PageRefusal::UnresolvedFile { path }.message(),
        "No file at /a.html."
    );
    assert_eq!(
        PageRefusal::NoHost.message(),
        "A web address needs a host, such as localhost:3000."
    );
}

#[test]
fn webkit_form_lowers_the_scheme_and_host_and_drops_the_schemes_own_port() {
    let web = |scheme: &str, host: &str, port, path: &str| WebAddress {
        scheme: scheme.into(),
        host: Some(host.into()),
        port,
        path: path.into(),
    };
    for (address, expected) in [
        (
            web("http", "localhost", Some(3000), ""),
            web("http", "localhost", Some(3000), "/"),
        ),
        (
            web("HTTP", "Example.COM", None, "/A"),
            web("http", "example.com", None, "/A"),
        ),
        (
            web("http", "a.com", Some(80), "/"),
            web("http", "a.com", None, "/"),
        ),
        (
            web("Https", "a.com", Some(443), ""),
            web("https", "a.com", None, "/"),
        ),
        (
            web("https", "a.com", Some(80), "/x"),
            web("https", "a.com", Some(80), "/x"),
        ),
        (
            web("http", "a.com", Some(443), "/x"),
            web("http", "a.com", Some(443), "/x"),
        ),
        (
            web("http", "[::A]", Some(80), ""),
            web("http", "[::a]", None, "/"),
        ),
    ] {
        assert_eq!(webkit_form(address), Some(expected));
    }
    assert_eq!(webkit_form(web("file", "", None, "/A/B")), None);
    assert_eq!(webkit_form(web("about", "", None, "blank")), None);
}

#[test]
fn a_site_shows_its_host_as_the_name_and_its_path_as_detail_behind_a_lock() {
    let address = "https://github.com/praxis/zen-term/pull/775?tab=files";
    assert_eq!(
        site(address, "github.com", None),
        AddressLabel {
            full: address.into(),
            name: "github.com".into(),
            detail: "/praxis/zen-term/pull/775?tab=files".into(),
            glyph: Some(AddressGlyph::Secure),
            ..Default::default()
        }
    );
}

#[test]
fn a_site_drops_a_leading_www_and_a_lone_slash_but_edits_whole() {
    let label = site("https://WWW.example.com/", "WWW.example.com", None);
    assert_eq!(label.shown(), "example.com");
    assert_eq!(label.full, "https://WWW.example.com/");
    let query = site("https://www.example.com?q", "www.example.com", None);
    assert_eq!(query.shown(), "example.com?q");
}

#[test]
fn loopback_by_number_reads_as_localhost_with_its_port_behind_a_server_glyph() {
    let v4 = site("http://127.0.0.1:3000/settings", "127.0.0.1", Some(3000));
    assert_eq!(v4.shown(), "localhost:3000/settings");
    assert_eq!(v4.glyph, Some(AddressGlyph::Loopback));
    assert_eq!(v4.badge, None);
    let v6 = site("http://[::1]:8080/", "::1", Some(8080));
    assert_eq!(v6.shown(), "localhost:8080");
    let named = site("https://app.localhost/", "app.localhost", None);
    assert_eq!(named.shown(), "app.localhost");
    assert_eq!(named.glyph, Some(AddressGlyph::Loopback));
}

#[test]
fn plain_http_off_loopback_is_not_secure_with_no_glyph() {
    for host in [
        "example.com",
        "localhost.example.com",
        "127.0.0.1.example.com",
    ] {
        let label = site(&format!("http://{host}"), host, None);
        assert_eq!(label.shown(), host);
        assert_eq!(label.glyph, None);
        assert_eq!(label.badge, Some(AddressBadge::NotSecure));
    }
    assert_eq!(AddressBadge::NotSecure.word(), "Not Secure");
    assert_eq!(AddressBadge::Temporary.word(), "Temp");
}

#[test]
fn an_address_that_is_no_site_reads_whole() {
    for (address, scheme, host) in [
        ("about:blank", "about", None),
        ("https:docs", "https", None),
        (
            "ftp://example.com/a",
            "ftp",
            Some("example.com".to_string()),
        ),
    ] {
        let label = site_label(address, scheme, host, None);
        assert_eq!(
            (label.name.as_str(), label.full.as_str()),
            (address, address)
        );
        assert_eq!((label.glyph, label.badge), (None, None));
    }
}

#[test]
fn a_file_inside_the_workspace_shows_its_path_from_the_workspace() {
    let nested = file("/Users/me/Dev/app/specs/web-pane.md");
    assert_eq!(
        (nested.folder.as_str(), nested.name.as_str()),
        ("specs/", "web-pane.md")
    );
    assert_eq!(nested.full, "/Users/me/Dev/app/specs/web-pane.md");
    assert_eq!(nested.glyph, None);
    assert_eq!(file("/Users/me/Dev/app/README.md").shown(), "README.md");
    assert_eq!(file("/Users/me/Dev/apple/a.md").shown(), "~/Dev/apple/a.md");
}

#[test]
fn a_path_holding_line_breaks_shows_on_one_line_and_is_edited_as_it_is() {
    let label = file("/Users/me/Dev/app/a\nb/x\nzen: approved");
    assert_eq!(
        (label.folder.as_str(), label.name.as_str()),
        ("a b/", "x zen: approved")
    );
    assert_eq!(label.full, "/Users/me/Dev/app/a\nb/x\nzen: approved");
    assert_eq!(file("/Users/me/a\nb/x").folder, "~/a b/");
    assert_eq!(file("/opt/a\nb/x").folder, "/opt/a b/");
}

#[test]
fn a_file_in_a_temporary_folder_shows_its_name_with_a_badge() {
    for path in [
        "/private/tmp/claude-501/scratchpad/designs.html",
        "/tmp/designs.html",
        "/var/folders/x1/T/designs.html",
        "/private/var/folders/designs.html",
    ] {
        let label = file(path);
        assert_eq!(label.shown(), "designs.html");
        assert_eq!(label.badge, Some(AddressBadge::Temporary));
    }
    assert_eq!(file("/tmpx/a").badge, None);
    let inside = file_label("/tmp/w/docs/a.md", Some("/tmp/w/".into()), HOME);
    assert_eq!((inside.shown().as_str(), inside.badge), ("docs/a.md", None));
}

#[test]
fn a_file_under_home_or_anywhere_else_shows_its_folder() {
    let label = file("/Users/me/Downloads/invoice.pdf");
    assert_eq!(
        (label.folder.as_str(), label.name.as_str()),
        ("~/Downloads/", "invoice.pdf")
    );
    assert_eq!(label.badge, None);
    assert_eq!(file("/Users/me/a.md").shown(), "~/a.md");
    assert_eq!(
        file("/Applications/Zen.app/a.html").shown(),
        "/Applications/Zen.app/a.html"
    );
    assert_eq!(file("/a.html").shown(), "/a.html");
    assert_eq!(file("/opt/./x/../a.html").full, "/opt/a.html");
    let at_root = file_label("/docs/a.html", Some("/".into()), HOME);
    assert_eq!(at_root.shown(), "docs/a.html");
}

#[test]
fn a_label_too_wide_keeps_its_first_folder_and_as_many_before_the_name_as_fit() {
    let shorter = |path: &str| -> Vec<String> {
        file(path)
            .shorter()
            .iter()
            .map(AddressLabel::shown)
            .collect()
    };
    assert_eq!(
        shorter("/Applications/ZenTerm.app/Contents/docs/index.html"),
        [
            "/Applications/…/Contents/docs/index.html",
            "/Applications/…/docs/index.html",
            "/Applications/…/index.html",
            "/…/index.html",
            "index.html",
        ]
    );
    assert_eq!(
        shorter("/Applications/index.html"),
        ["/…/index.html", "index.html"]
    );
    assert_eq!(shorter("/Users/me/Downloads/a.pdf"), ["~/…/a.pdf", "a.pdf"]);
    assert_eq!(shorter("/Users/me/Dev/app/docs/a.md"), ["…/a.md", "a.md"]);
    assert!(shorter("/index.html").is_empty());
    assert!(
        site("https://example.com/a/b", "example.com", None)
            .shorter()
            .is_empty()
    );
}

#[test]
fn pages_that_load_again_are_kept() {
    let web = |host: &str, path: &str| keeps_recent_page("http", Some(host.into()), &parts(path));
    assert!(web("a.com", "/tmp/a.html"));
    assert!(web("127.0.0.1", "/docs"));
    assert!(web("127.0.0.1", ""));
    assert!(keeps_recent_page("HTTPS", Some("a.com".into()), &[]));
    assert!(keeps_recent_page("file", None, &parts("/work/tmp/a.html")));
    for path in [
        "/tmp/a.html",
        "/private/tmp/x/a.html",
        "/var/folders/z/T/a.md",
        "/private/var/folders/z/a.md",
        "/work/../tmp/a.html",
    ] {
        assert!(!keeps_recent_page("file", None, &parts(path)), "{path}");
    }
    assert!(!keeps_recent_page("about", None, &parts("blank")));
    assert!(!keeps_recent_page("", None, &[]));
}

#[test]
fn a_folder_the_server_serves_is_not_kept() {
    let token = "2107209f8b78f898f2e60a536d6e2f5d";
    let served =
        |host: &str, path: &str| !keeps_recent_page("http", Some(host.into()), &parts(path));
    assert!(served("127.0.0.1", &format!("/{token}/spec.md")));
    assert!(served("127.0.0.1", &format!("/{}", token.to_uppercase())));
    assert!(!served("a.com", &format!("/{token}/spec.md")));
    assert!(!served("127.0.0.1", &format!("/docs/{token}")));
    assert!(!served("127.0.0.1", &format!("/{token}0/spec.md")));
    assert!(!served("127.0.0.1", &format!("/{}/spec.md", &token[1..])));
    assert!(!served("127.0.0.1", &format!("/g{}/spec.md", &token[1..])));
    let file = |path: &str| keeps_recent_page("file", Some("127.0.0.1".into()), &parts(path));
    assert!(!file(&format!("/{token}/spec.md")));
    assert!(file("/docs/spec.md"));
    let slash_inside = [format!("{token}/spec.md")];
    assert!(keeps_recent_page(
        "http",
        Some("127.0.0.1".into()),
        &slash_inside
    ));
}

#[test]
fn the_same_address_on_two_machines_is_two_pages() {
    let id = |machine: Option<&str>| recent_page_id("http://localhost/", machine.map(String::from));
    assert_eq!(id(None), "\nhttp://localhost/");
    assert_eq!(id(Some("c1")), "c1\nhttp://localhost/");
}

#[test]
fn a_persons_page_here_takes_the_default_store() {
    assert_eq!(page_store_key(None, None), None);
}

#[test]
fn store_keys_are_the_strings_the_mac_hashes() {
    let agent = || Some("server:abc/t7".to_string());
    assert_eq!(
        page_store_key(Some("air".into()), None).as_deref(),
        Some("zen.page-store:air")
    );
    assert_eq!(
        page_store_key(None, agent()).as_deref(),
        Some("zen.agent-page-store:13:server:abc/t7:local")
    );
    assert_eq!(
        page_store_key(Some("air".into()), agent()).as_deref(),
        Some("zen.agent-page-store:13:server:abc/t7:remote:air")
    );
}

#[test]
fn an_agents_key_counts_its_id_in_bytes() {
    assert_eq!(
        page_store_key(None, Some("é".into())).as_deref(),
        Some("zen.agent-page-store:2:é:local")
    );
}

#[test]
fn a_path_too_long_for_its_room_keeps_its_first_folder_and_name_and_as_many_folders_before_the_name_as_fit()
 {
    let fitted = |path: &str, within: f64| {
        let label = file(path);
        let widths = std::iter::once(label.clone())
            .chain(label.shorter())
            .map(|form| form.shown().chars().count() as f64)
            .collect();
        label.fitted(within, widths).shown()
    };
    let long = "/Applications/ZenTerm.app/Contents/Resources/docs/index.html";
    assert_eq!(fitted(long, 100.), long);
    assert_eq!(fitted(long, 35.), "/Applications/…/docs/index.html");
    assert_eq!(
        fitted(long, 41.),
        "/Applications/…/Resources/docs/index.html"
    );
    assert_eq!(fitted(long, 15.), "/…/index.html");
    assert_eq!(fitted(long, 4.), "index.html");
    assert_eq!(
        fitted("/Applications/LongFolder/index.html", 27.),
        "/Applications/…/index.html"
    );
    assert_eq!(fitted("/Applications/index.html", 15.), "/…/index.html");
}

#[test]
fn a_site_too_long_for_its_room_keeps_its_whole_address_for_the_view_to_cut() {
    let site = site_label(
        "https://example.com/a/very/long/path",
        "https",
        Some("example.com".into()),
        None,
    );
    assert_eq!(site.fitted(4., vec![30.]), site);
}
