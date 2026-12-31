// How a pane header's row spends its width.

use crate::tokens::{ControlWidth, Spacing};

/// What a pane header's parts want, in points. `title` is none for a page with no title of its own, and `address` none
/// for a pane with no address pill. `address_ahead` is a file's narrowest form, which claims room ahead of the title
/// growing past its floor.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct PaneHeaderWidths {
    pub row: f64,
    pub chip: f64,
    pub title: Option<f64>,
    pub address: Option<f64>,
    pub controls: f64,
    pub address_ahead: Option<f64>,
}

/// Whether every control but close drops out, whether the title shows, and how wide a page's title shows.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct PaneHeaderRow {
    pub collapses_controls: bool,
    pub shows_title: bool,
    pub title_width: Option<f64>,
}

/// How a header `widths` wide spends its row: the pill keeps `ControlWidth::PANE_ADDRESS_MIN`, the title truncates to
/// `PANE_TITLE_MIN` and then hides, and last every control but close drops out.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn pane_header_row(widths: PaneHeaderWidths) -> PaneHeaderRow {
    let row = |collapses_controls, shows_title, title_width| PaneHeaderRow {
        collapses_controls,
        shows_title,
        title_width,
    };
    let gap = f64::from(Spacing::S8);
    let lead = widths.chip + gap;
    let Some(address) = widths.address else {
        let name_floor = widths.title.unwrap_or(0.).min(widths.controls);
        let needed = lead + name_floor + gap + widths.controls;
        return row(collapses(widths.row, needed), true, None);
    };
    let claim = f64::from(ControlWidth::PANE_ADDRESS_MIN);
    let collapsed = collapses(widths.row, lead + claim + gap + widths.controls);
    let Some(title) = widths.title else {
        return row(collapsed, false, None);
    };
    let floor = title.min(f64::from(ControlWidth::PANE_TITLE_MIN));
    if widths.row <= 0. {
        return row(false, true, Some(floor));
    }
    if collapsed {
        return row(true, false, None);
    }
    let room = widths.row - lead - gap - widths.controls;
    if room - gap - claim < floor {
        return row(false, false, None);
    }
    let cap = title.min(f64::from(ControlWidth::PANE_TITLE_MAX));
    let ahead = widths.address_ahead.unwrap_or(address).max(claim);
    let width = cap.min(floor.max(room - gap - ahead));
    row(false, true, Some(width))
}

fn collapses(row: f64, needed: f64) -> bool {
    row > 0. && row < needed
}
