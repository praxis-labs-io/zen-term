use super::*;
use crate::keymap::Platform;

fn web(address: &str, host: &str, port: Option<i64>) -> FailedAddress {
    let scheme = address.split_once(':').map_or("", |(s, _)| s);
    let after_host = address.splitn(4, '/').nth(3).unwrap_or_default();
    FailedAddress {
        address: address.into(),
        scheme: scheme.into(),
        host: Some(host.into()),
        port,
        path: format!("/{after_host}"),
    }
}

fn file(path: &str) -> FailedAddress {
    FailedAddress {
        address: format!("file://{path}"),
        scheme: "file".into(),
        host: None,
        port: None,
        path: path.into(),
    }
}

fn failed(address: Option<FailedAddress>, kind: Option<PageFailureKind>) -> FailedLoad {
    FailedLoad {
        address,
        kind,
        message: "system words".into(),
        missing: None,
    }
}

fn missing(address: FailedAddress, what: PageMissing) -> FailedLoad {
    FailedLoad {
        missing: Some(what),
        ..failed(Some(address), None)
    }
}

fn shown(failure: &FailedLoad) -> (String, String) {
    let copy = page_failure_copy(failure, Platform::Mac);
    (copy.title, copy.message.replace('\u{2060}', ""))
}

#[test]
fn a_refused_dev_server_names_its_port() {
    let at = web("http://team.localhost:3000/", "team.localhost", Some(3000));
    assert_eq!(
        shown(&failed(Some(at), Some(PageFailureKind::CannotConnect))),
        (
            "Can't Connect".into(),
            "Nothing is listening on team.localhost:3000. Start its server, then reload.".into()
        )
    );
}

#[test]
fn a_refused_site_off_this_machine_names_the_site() {
    let at = web("https://example.com/", "example.com", None);
    assert_eq!(
        shown(&failed(Some(at), Some(PageFailureKind::CannotConnect))).1,
        "The server at example.com refused the connection."
    );
}

#[test]
fn a_refused_ipv6_loopback_server_brackets_its_host() {
    let at = web("http://[::1]:8080/", "::1", Some(8080));
    assert_eq!(
        shown(&failed(Some(at), Some(PageFailureKind::CannotConnect))).1,
        "Nothing is listening on [::1]:8080. Start its server, then reload."
    );
}

#[test]
fn an_error_with_no_copy_of_its_own_names_the_site_not_the_engines_wording() {
    let at = web("http://example.com/", "example.com", None);
    assert_eq!(
        shown(&failed(Some(at), Some(PageFailureKind::Other))),
        (
            "Page Didn't Load".into(),
            "ZenTerm couldn't load example.com.".into()
        )
    );
}

#[test]
fn a_served_file_names_the_file_not_the_servers_address() {
    let at = file("/tmp/site/report.html");
    assert_eq!(
        shown(&failed(Some(at), Some(PageFailureKind::CannotConnect))).1,
        "ZenTerm couldn't show report.html."
    );
}

#[test]
fn a_missing_file_names_the_file() {
    assert_eq!(
        shown(&missing(file("/tmp/site/report.html"), PageMissing::File)),
        (
            "File Not Found".into(),
            "report.html was moved or deleted.".into()
        )
    );
}

#[test]
fn a_file_name_with_a_line_break_stays_on_one_line() {
    assert_eq!(
        shown(&missing(
            file("/tmp/site/two\nlines.html"),
            PageMissing::File
        ))
        .1,
        "two lines.html was moved or deleted."
    );
}

#[test]
fn a_missing_folder_names_the_folder() {
    assert_eq!(
        shown(&missing(file("/tmp/out/report.html"), PageMissing::Folder)),
        (
            "Folder Not Found".into(),
            "The out folder was moved or deleted.".into()
        )
    );
}

#[test]
fn a_missing_file_with_no_address_keeps_its_words_on_one_line() {
    let failure = FailedLoad {
        missing: Some(PageMissing::File),
        ..failed(None, None)
    };
    assert_eq!(
        page_failure_copy(&failure, Platform::Mac).message,
        "T\u{2060}h\u{2060}e\u{2060} \u{2060}f\u{2060}i\u{2060}l\u{2060}e was moved or deleted."
    );
}

#[test]
fn a_missing_folder_of_an_address_with_no_path_has_no_name() {
    let site = FailedAddress {
        path: String::new(),
        ..web("http://example.com", "example.com", None)
    };
    assert_eq!(
        shown(&missing(site, PageMissing::Folder)).1,
        "The  folder was moved or deleted."
    );
}

#[test]
fn a_missing_folder_at_the_root_is_named_for_the_root() {
    assert_eq!(
        shown(&missing(file("/a.html"), PageMissing::Folder)).1,
        "The / folder was moved or deleted."
    );
}

#[test]
fn a_missing_folder_opened_itself_names_itself() {
    assert_eq!(
        shown(&missing(file("/tmp/out/"), PageMissing::Folder)).1,
        "The out folder was moved or deleted."
    );
}

#[test]
fn a_machine_out_of_reach_names_the_machine_not_the_file() {
    let name = "omakase-mini".to_string();
    assert_eq!(
        shown(&missing(
            file("/tmp/out/report.html"),
            PageMissing::Machine { name }
        )),
        (
            "Can't Reach omakase-mini".into(),
            "The page loads when omakase-mini reconnects.".into()
        )
    );
}

#[test]
fn a_failure_of_zenterms_own_keeps_its_message() {
    let own = FailedLoad {
        message: "The machine has no ssh login.".into(),
        ..failed(None, None)
    };
    assert_eq!(
        page_failure_copy(&own, Platform::Mac).message,
        "The machine has no ssh login."
    );
}

#[test]
fn each_engine_failure_has_its_own_words() {
    let at = || Some(web("https://example.com/a/", "example.com", None));
    let cases = [
        (
            PageFailureKind::CannotFindHost,
            "Can't Find the Server",
            "No server answers to example.com. Check the address.",
        ),
        (
            PageFailureKind::TimedOut,
            "The Server Didn't Answer",
            "The server at example.com didn't answer in time.",
        ),
        (
            PageFailureKind::ConnectionLost,
            "The Connection Dropped",
            "The connection to example.com dropped before the page loaded.",
        ),
        (
            PageFailureKind::CannotVerify,
            "Can't Verify the Site",
            "ZenTerm can't make a secure connection to example.com.",
        ),
        (PageFailureKind::NoFile, "File Not Found", "No file at /a."),
        (
            PageFailureKind::BadAddress,
            "Can't Open This Address",
            "A page can't load https://example.com/a/.",
        ),
    ];
    for (kind, title, message) in cases {
        assert_eq!(
            shown(&failed(at(), Some(kind))),
            (title.into(), message.into()),
            "{kind:?}"
        );
    }
}

#[test]
fn a_failure_with_no_address_names_the_site_and_the_address_generically() {
    assert_eq!(
        shown(&failed(None, Some(PageFailureKind::TimedOut))).1,
        "The server at the site didn't answer in time."
    );
    assert_eq!(
        shown(&failed(None, Some(PageFailureKind::BadAddress))).1,
        "A page can't load this address."
    );
}

#[test]
fn offline_names_the_platforms_machine() {
    let offline = failed(None, Some(PageFailureKind::Offline));
    assert_eq!(
        page_failure_copy(&offline, Platform::Mac).title,
        "This Mac Is Offline"
    );
    assert_eq!(
        page_failure_copy(&offline, Platform::Linux).title,
        "This Machine Is Offline"
    );
    assert_eq!(
        page_failure_copy(&offline, Platform::Linux).message,
        "Connect to the internet, then reload."
    );
}

#[test]
fn a_name_holds_a_word_joiner_between_each_character() {
    let at = web("http://a-b.dev/", "a-b.dev", None);
    let copy = page_failure_copy(
        &failed(Some(at), Some(PageFailureKind::Other)),
        Platform::Mac,
    );
    assert_eq!(
        copy.message,
        "ZenTerm couldn't load a\u{2060}-\u{2060}b\u{2060}.\u{2060}d\u{2060}e\u{2060}v."
    );
}

#[test]
fn a_crash_with_every_plugin_present_says_reload() {
    let at = web("https://github.com/", "github.com", None);
    assert_eq!(
        shown(&failed(Some(at), Some(PageFailureKind::Crashed))),
        (
            "Page Crashed".into(),
            "The page at github.com crashed. Reload to open it again.".into()
        )
    );
}

#[test]
fn a_crash_on_a_machine_without_media_plugins_names_the_command() {
    let crashed = FailedLoad {
        missing: Some(PageMissing::Media {
            plugins: vec![MediaPlugins::Good, MediaPlugins::Libav],
            system: LinuxSystem::Arch,
        }),
        ..failed(
            Some(web("https://github.com/", "github.com", None)),
            Some(PageFailureKind::Crashed),
        )
    };
    assert_eq!(
        shown(&crashed),
        (
            "Page Crashed".into(),
            "The page at github.com crashed. Pages with sound or video need packages this machine \
             doesn't have. Install them, then reload:\nsudo pacman -S --needed gst-plugins-good gst-libav"
                .into()
        )
    );
}

#[test]
fn a_crash_on_an_unknown_system_names_the_plugins() {
    let crashed = FailedLoad {
        missing: Some(PageMissing::Media {
            plugins: vec![MediaPlugins::Libav],
            system: LinuxSystem::Other,
        }),
        ..failed(
            Some(web("https://github.com/", "github.com", None)),
            Some(PageFailureKind::Crashed),
        )
    };
    assert_eq!(
        shown(&crashed).1,
        "The page at github.com crashed. Pages with sound or video need GStreamer's libav plugins, \
         which this machine doesn't have. Install them, then reload."
    );
}

#[test]
fn a_crash_with_an_empty_media_list_says_reload() {
    let crashed = FailedLoad {
        missing: Some(PageMissing::Media {
            plugins: vec![],
            system: LinuxSystem::Debian,
        }),
        ..failed(
            Some(web("https://github.com/", "github.com", None)),
            Some(PageFailureKind::Crashed),
        )
    };
    assert_eq!(
        shown(&crashed).1,
        "The page at github.com crashed. Reload to open it again."
    );
}

#[test]
fn a_crash_with_no_host_names_no_site() {
    let path = FailedAddress {
        address: "about:blank".into(),
        scheme: "about".into(),
        host: None,
        port: None,
        path: "blank".into(),
    };
    assert_eq!(
        shown(&failed(Some(path), Some(PageFailureKind::Crashed))).1,
        "The page crashed. Reload to open it again."
    );
    assert_eq!(
        shown(&failed(None, Some(PageFailureKind::Crashed))).1,
        "The page crashed. Reload to open it again."
    );
}

#[test]
fn the_install_command_keeps_no_joiners_so_a_copy_of_it_runs() {
    let crashed = FailedLoad {
        missing: Some(PageMissing::Media {
            plugins: vec![MediaPlugins::Libav],
            system: LinuxSystem::Debian,
        }),
        ..failed(
            Some(web("https://github.com/", "github.com", None)),
            Some(PageFailureKind::Crashed),
        )
    };
    let message = page_failure_copy(&crashed, Platform::Linux).message;
    assert!(
        message.ends_with("\nsudo apt install gstreamer1.0-libav"),
        "{message:?}"
    );
}
