use super::header_row::{PaneHeaderRow, PaneHeaderWidths, pane_header_row};
use crate::tokens::{ControlWidth, Height};

const TILED: f64 = 130.;
const DRAWER: f64 = 108.;
const FLOAT: f64 = 64.;
const FLOOR: f64 = ControlWidth::PANE_TITLE_MIN as f64;
const CAP: f64 = ControlWidth::PANE_TITLE_MAX as f64;
const ADDRESS_MIN: f64 = ControlWidth::PANE_ADDRESS_MIN as f64;

fn widths(row: f64, title: Option<f64>, address: Option<f64>, controls: f64) -> PaneHeaderWidths {
    PaneHeaderWidths {
        row,
        chip: 16.,
        title,
        address,
        controls,
        address_ahead: None,
    }
}

fn page(row: f64, title: f64, address: f64) -> PaneHeaderRow {
    page_with(row, title, address, TILED)
}

fn page_with(row: f64, title: f64, address: f64, controls: f64) -> PaneHeaderRow {
    pane_header_row(widths(row, Some(title), Some(address), controls))
}

fn file(row: f64, title: f64) -> PaneHeaderRow {
    pane_header_row(PaneHeaderWidths {
        address_ahead: Some(200.),
        ..widths(row, Some(title), Some(450.), TILED)
    })
}

fn shown(title_width: f64) -> PaneHeaderRow {
    PaneHeaderRow {
        collapses_controls: false,
        shows_title: true,
        title_width: Some(title_width),
    }
}

const HIDDEN: PaneHeaderRow = PaneHeaderRow {
    collapses_controls: false,
    shows_title: false,
    title_width: None,
};

const COLLAPSED: PaneHeaderRow = PaneHeaderRow {
    collapses_controls: true,
    shows_title: false,
    title_width: None,
};

fn sweep() -> impl Iterator<Item = f64> {
    (101..=900).map(f64::from)
}

#[test]
fn a_narrow_page_row_hides_its_title_before_collapsing_controls_and_keeps_the_address_floor() {
    let fits_with_title = 16. + 8. + FLOOR + 8. + ADDRESS_MIN + 8. + TILED;
    let fits_without_title = 16. + 8. + ADDRESS_MIN + 8. + TILED;
    assert_eq!(page(fits_with_title, 200., 145.), shown(FLOOR));
    assert_eq!(page(fits_with_title - 1., 200., 145.), HIDDEN);
    assert_eq!(page(fits_without_title, 200., 145.), HIDDEN);
    assert_eq!(page(fits_without_title - 1., 200., 145.), COLLAPSED);
}

#[test]
fn a_minimum_width_tiled_page_keeps_its_controls_and_address_floor() {
    let row = page(300., 200., 240.);
    assert!(!row.collapses_controls);
    assert!(!row.shows_title);
}

#[test]
fn a_title_shorter_than_the_minimum_shows_only_whole_and_hides_before_controls_collapse() {
    let whole = 16. + 8. + 33.5 + 8. + ADDRESS_MIN + 8. + TILED;
    assert_eq!(page(whole, 33.5, 145.), shown(33.5));
    assert_eq!(page(whole - 1., 33.5, 145.), HIDDEN);
}

#[test]
fn a_short_address_still_keeps_the_address_floor_ahead_of_the_title_growing() {
    let fits_with_title = 16. + 8. + FLOOR + 8. + ADDRESS_MIN + 8. + TILED;
    assert_eq!(page(fits_with_title, 200., 60.), shown(FLOOR));
    assert_eq!(
        fits_with_title - 16. - 8. - FLOOR - 8. - 8. - TILED,
        ADDRESS_MIN
    );
}

#[test]
fn a_widening_row_gives_the_title_its_floor_then_the_whole_address_then_the_title_up_to_its_cap() {
    let whole_address = 16. + 8. + FLOOR + 8. + 450. + 8. + TILED;
    let title = |row| page(row, 300., 450.).title_width;
    assert!(!page(whole_address - 200., 300., 450.).collapses_controls);
    assert_eq!(title(whole_address - 200.), Some(FLOOR));
    assert_eq!(title(whole_address), Some(FLOOR));
    assert_eq!(title(whole_address + 30.), Some(FLOOR + 30.));
    assert_eq!(title(whole_address + CAP - FLOOR), Some(CAP));
    assert_eq!(title(whole_address + CAP - FLOOR + 50.), Some(CAP));
}

#[test]
fn a_files_folders_take_room_only_once_the_title_reaches_its_cap() {
    let named = 16. + 8. + FLOOR + 8. + 200. + 8. + TILED;
    assert_eq!(file(named, 300.).title_width, Some(FLOOR));
    assert_eq!(file(named + 30., 300.).title_width, Some(FLOOR + 30.));
    assert_eq!(file(named + CAP - FLOOR, 300.).title_width, Some(CAP));
    let mut previous = file(100., 300.);
    for row in sweep() {
        let now = file(row, 300.);
        assert!(
            now.shows_title || !previous.shows_title,
            "the title hid at {row}"
        );
        assert!(
            now.title_width.unwrap_or(0.) >= previous.title_width.unwrap_or(0.),
            "the title narrowed at {row}"
        );
        assert!(
            !now.collapses_controls || previous.collapses_controls,
            "controls dropped at {row}"
        );
        previous = now;
    }
}

#[test]
fn the_field_shows_no_empty_space_while_the_title_is_truncated() {
    for row in (100..=900).map(f64::from) {
        let now = page(row, 300., 450.);
        let (true, Some(title)) = (now.shows_title, now.title_width) else {
            continue;
        };
        let controls = if now.collapses_controls {
            f64::from(Height::XS)
        } else {
            TILED
        };
        let field = row - 16. - 8. - title - 8. - 8. - controls;
        assert!(
            title == CAP || field <= 450.,
            "the title held {title} beside a {field} field at {row}"
        );
    }
}

#[test]
fn a_short_title_shows_whole_wherever_it_shows() {
    for row in (100..=900).map(f64::from) {
        let now = page(row, 33.5, 450.);
        assert!(
            !now.shows_title || now.title_width == Some(33.5),
            "the title truncated at {row}"
        );
    }
}

#[test]
fn a_widening_row_never_hides_its_title_or_brings_back_controls_it_later_drops() {
    for title in [33.5, 200.] {
        for address in [60., 145., 240., 450.] {
            for controls in [TILED, DRAWER, FLOAT] {
                let mut previous = page_with(100., title, address, controls);
                for row in sweep() {
                    let now = page_with(row, title, address, controls);
                    let at = format!(
                        "{row} wide, title {title}, address {address}, controls {controls}"
                    );
                    assert!(
                        now.shows_title || !previous.shows_title,
                        "the title hid at {at}"
                    );
                    assert!(
                        now.title_width.unwrap_or(0.) >= previous.title_width.unwrap_or(0.),
                        "the title narrowed at {at}"
                    );
                    assert!(
                        !now.collapses_controls || previous.collapses_controls,
                        "controls dropped at {at}"
                    );
                    assert!(
                        !(now.shows_title && now.collapses_controls),
                        "the title showed with controls collapsed at {at}"
                    );
                    previous = now;
                }
            }
        }
    }
}

#[test]
fn a_terminal_row_keeps_its_title_and_drops_controls_on_the_name_alone() {
    let row = pane_header_row(PaneHeaderWidths {
        chip: 20.,
        ..widths(300., Some(100.), None, TILED)
    });
    assert_eq!(
        row,
        PaneHeaderRow {
            collapses_controls: false,
            shows_title: true,
            title_width: None,
        }
    );
}

#[test]
fn a_terminal_row_collapses_once_its_name_floor_and_controls_no_longer_fit() {
    let needed = 16. + 8. + 100. + 8. + TILED;
    let at = |row| pane_header_row(widths(row, Some(100.), None, TILED));
    assert!(!at(needed).collapses_controls);
    assert!(at(needed - 1.).collapses_controls);
    assert!(at(needed - 1.).shows_title);
}

#[test]
fn a_page_with_no_title_of_its_own_shows_none_and_collapses_on_the_address_floor() {
    let needed = 16. + 8. + ADDRESS_MIN + 8. + TILED;
    let at = |row| pane_header_row(widths(row, None, Some(300.), TILED));
    assert_eq!(at(needed), HIDDEN);
    assert_eq!(at(needed - 1.), COLLAPSED);
}

#[test]
fn a_row_not_yet_laid_out_shows_the_title_at_its_floor() {
    assert_eq!(page(0., 300., 450.), shown(FLOOR));
}

#[test]
fn fewer_available_controls_reclaim_width() {
    let full = page_with(450., 300., 220., TILED);
    let reduced = page_with(450., 300., 220., 86.);
    assert!(!full.collapses_controls && !reduced.collapses_controls);
    assert!(reduced.title_width.unwrap_or(0.) > full.title_width.unwrap_or(0.));
    assert!(page_with(260., 300., 145., TILED).collapses_controls);
    assert!(!page_with(260., 300., 145., 86.).collapses_controls);
}
