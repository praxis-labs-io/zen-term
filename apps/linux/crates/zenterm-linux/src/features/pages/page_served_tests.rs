use super::page_served::Served;

#[test]
fn a_folder_is_served_itself_and_a_file_from_the_folder_that_holds_it() {
    let temp = std::env::temp_dir()
        .to_string_lossy()
        .trim_end_matches('/')
        .to_string();
    assert_eq!(Served::folder_of("/srv/site/"), "/srv/site");
    assert_eq!(
        Served::folder_of(&temp),
        temp,
        "a folder named without its slash"
    );
    assert_eq!(Served::folder_of("/srv/site/a.html"), "/srv/site");
    assert_eq!(Served::folder_of("/"), "/");
}

#[test]
fn an_address_the_server_dropped_on_a_restart_maps_to_where_it_serves_the_file_now() {
    let served = Served::new(None);
    let (old, new) = ("http://127.0.0.1:4000/old/", "http://127.0.0.1:4001/new/");
    served.served("/srv/site", old, "/srv/site/a.html", None, None);
    let shown = format!("{old}a.html");
    assert_eq!(
        served.moved("/srv/site", new, Some(&shown)).as_deref(),
        Some("/srv/site/a.html")
    );
    let earlier = format!("{old}docs/b.html?tab=2#totals");
    assert_eq!(
        served.file_at(&earlier).as_deref(),
        Some("/srv/site/docs/b.html")
    );
    assert_eq!(
        served.moved_address(&earlier).as_deref(),
        Some("http://127.0.0.1:4001/new/docs/b.html?tab=2#totals")
    );
    assert_eq!(served.moved_address(&format!("{new}a.html")), None);
    assert_eq!(
        served.moved_address("http://127.0.0.1:4000/other/a.html"),
        None
    );
}
