// Where the palette's card sits over the window.

use super::palette::{FOOTER_HEIGHT, MAX_LIST_HEIGHT, Palette, SEARCH_ROW_HEIGHT};
use gtk4::{gdk, glib, prelude::*};
use zenterm_core::tokens::{Border, Modal, WindowMetrics};

// The card's height with a full list, which places its top: `PaletteOverlay.fullHeight` on the Mac.
const FULL_HEIGHT: i32 =
    SEARCH_ROW_HEIGHT + Border::WIDTH + MAX_LIST_HEIGHT + Border::WIDTH + FOOTER_HEIGHT;
// The most of its area a card fills: `ModalShell.fillFraction` on the Mac.
pub(crate) const FILL_FRACTION: f64 = 0.92;

/// The card's frame in an area `width` by `height`, as `(x, y, width, tallest)`: centered across at the palette's
/// width or the fill fraction, its top where a full card would center, and its bottom no nearer the area's edge than
/// its top's least margin, as `ModalShell` pins a palette on the Mac.
fn frame(width: i32, height: i32) -> (i32, i32, i32, i32) {
    let card = Modal::PALETTE.min((f64::from(width) * FILL_FRACTION) as i32);
    let margin = f64::from(height) * (1. - FILL_FRACTION) / 2.;
    let top = (f64::from(height - FULL_HEIGHT) / 2.).max(margin);
    let tallest = f64::from(height) - margin - top;
    (
        (width - card) / 2,
        top.round() as i32,
        card,
        tallest.round() as i32,
    )
}

/// The area of `frame` that floats and modals center in: the window's width inside its gutters by `canvas`'s height.
pub(crate) fn float_area(frame: &gtk4::Overlay, canvas: &gtk4::Stack) -> Option<gdk::Rectangle> {
    let bounds = canvas.compute_bounds(frame)?;
    let gutter = WindowMetrics::WINDOW_GUTTER;
    let (top, height) = (bounds.y() as i32, bounds.height() as i32);
    Some(gdk::Rectangle::new(
        gutter,
        top,
        frame.width() - 2 * gutter,
        height,
    ))
}

impl Palette {
    /// Puts the backdrop over `frame`'s float area, the window's width inside its gutters by `canvas`'s height, and
    /// the card in it, placed again at each allocation.
    // The backdrop covers the whole window, wider than the Mac's float area, so a click on the tab bar closes the palette instead of changing the tab under it.
    pub fn mount(&self, frame: &gtk4::Overlay, canvas: &gtk4::Stack) {
        frame.add_overlay(&self.layer);
        frame.add_overlay(&self.card);
        let (layer, card, canvas) = (
            self.layer.downgrade(),
            self.card.downgrade(),
            canvas.downgrade(),
        );
        frame.connect_get_child_position(move |frame, child| {
            let is = |weak: &glib::WeakRef<gtk4::Box>| weak.upgrade().is_some_and(|w| w == *child);
            if !is(&layer) && !is(&card) {
                return None;
            }
            let area = float_area(frame, &canvas.upgrade()?)?;
            if is(&layer) {
                return Some(gdk::Rectangle::new(0, 0, frame.width(), frame.height()));
            }
            let (x, y, card, tallest) = self::frame(area.width(), area.height());
            let natural = child.measure(gtk4::Orientation::Vertical, card).1;
            Some(gdk::Rectangle::new(
                area.x() + x,
                area.y() + y,
                card,
                natural.min(tallest),
            ))
        });
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_card_sits_where_the_mac_pins_a_palette() {
        assert_eq!(frame(1584, 952), (512, 275, 560, 639));
        assert_eq!(frame(784, 552), (112, 75, 560, 455));
        assert_eq!(frame(1000, 402), (220, 16, 560, 370));
        assert_eq!(frame(600, 900), (24, 249, 552, 615));
    }
}
