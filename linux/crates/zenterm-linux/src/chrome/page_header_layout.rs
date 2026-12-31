// Lays out a page's pane header by measuring its parts and asking the core's `pane_header_row` what shows.

use gtk4::{glib, prelude::*, subclass::prelude::*};
use std::cell::RefCell;
use zenterm_core::{
    pages::AddressLabel,
    panes::{PaneHeaderWidths, pane_header_row},
    tokens::Spacing,
};

/// The parts of a page header the row lays out. Any other child of the header takes no room.
pub struct HeaderParts {
    pub chip: gtk4::Widget,
    pub name: gtk4::Label,
    pub pill: gtk4::Widget,
    pub text: gtk4::Label,
    pub controls: Vec<gtk4::Widget>,
    pub close: gtk4::Widget,
}

mod imp {
    use super::*;

    #[derive(Default)]
    pub struct PageHeaderLayout {
        pub parts: RefCell<Option<HeaderParts>>,
        pub address: RefCell<AddressLabel>,
        pub shown: RefCell<String>,
    }

    #[glib::object_subclass]
    impl ObjectSubclass for PageHeaderLayout {
        const NAME: &'static str = "ZenPageHeaderLayout";
        type Type = super::PageHeaderLayout;
        type ParentType = gtk4::LayoutManager;
    }

    impl ObjectImpl for PageHeaderLayout {}

    impl LayoutManagerImpl for PageHeaderLayout {
        fn measure(
            &self,
            widget: &gtk4::Widget,
            orientation: gtk4::Orientation,
            _for_size: i32,
        ) -> (i32, i32, i32, i32) {
            let parts = self.parts.borrow();
            let Some(parts) = parts.as_ref() else {
                return (0, 0, -1, -1);
            };
            if orientation == gtk4::Orientation::Vertical {
                let tallest = children(widget)
                    .filter(|child| child.should_layout())
                    .map(|child| child.measure(orientation, -1))
                    .fold((0, 0), |(min, nat), (m, n, _, _)| (min.max(m), nat.max(n)));
                return (tallest.0, tallest.1, -1, -1);
            }
            let gap = Spacing::S8;
            let lead = natural(&parts.chip) + gap;
            let least = lead + natural(&parts.close);
            let title = title_width(parts).map_or(0, |title| title + gap);
            let most =
                lead + title + natural(&parts.pill) + gap + controls_width(&available(parts));
            (least, most.max(least), -1, -1)
        }

        fn allocate(&self, widget: &gtk4::Widget, width: i32, height: i32, _baseline: i32) {
            let parts = self.parts.borrow();
            let Some(parts) = parts.as_ref() else {
                return;
            };
            let gap = Spacing::S8;
            let available = available(parts);
            let chrome = natural(&parts.pill) - natural(&parts.text);
            let whole = chrome + text_width(&parts.text, &self.address.borrow().shown());
            let row = pane_header_row(PaneHeaderWidths {
                row: f64::from(width),
                chip: f64::from(natural(&parts.chip)),
                title: title_width(parts).map(f64::from),
                address: Some(f64::from(whole)),
                controls: f64::from(controls_width(&available)),
                address_ahead: None,
            });
            let shown: Vec<&gtk4::Widget> = match row.collapses_controls {
                true => available
                    .into_iter()
                    .filter(|control| *control == &parts.close)
                    .collect(),
                false => available,
            };
            for child in children(widget) {
                let laid_out = child == parts.chip
                    || child == parts.pill
                    || (child == *parts.name.upcast_ref::<gtk4::Widget>() && row.shows_title)
                    || shown.contains(&&child);
                child.set_child_visible(laid_out);
            }
            let place = |child: &gtk4::Widget, x: i32, w: i32| {
                let h = child.measure(gtk4::Orientation::Vertical, w).1.min(height);
                child.size_allocate(&gtk4::Allocation::new(x, (height - h) / 2, w, h), -1);
            };
            let chip = natural(&parts.chip);
            place(&parts.chip, 0, chip);
            let mut x = chip + gap;
            if let (true, Some(title)) = (row.shows_title, row.title_width) {
                let title = title as i32;
                place(parts.name.upcast_ref(), x, title);
                x += title + gap;
            }
            let controls = controls_width(&shown);
            let mut end = width - controls;
            for control in &shown {
                let w = natural(*control);
                place(control, end, w);
                end += w + Spacing::S2;
            }
            let pill_end = width - controls - if shown.is_empty() { 0 } else { gap };
            let pill = (pill_end - x).max(0);
            place(&parts.pill, x, pill);
            self.fit(parts, pill - chrome);
        }
    }

    impl PageHeaderLayout {
        // A form changes only with the pill's room, which the label's text does not move, so this settles in one pass.
        fn fit(&self, parts: &HeaderParts, room: i32) {
            let address = self.address.borrow();
            let widths = std::iter::once(address.clone())
                .chain(address.shorter())
                .map(|form| f64::from(text_width(&parts.text, &form.shown())))
                .collect();
            let fitted = address.fitted(f64::from(room), widths);
            let markup = super::markup(&fitted);
            if *self.shown.borrow() != markup {
                parts.text.set_markup(&markup);
                self.shown.replace(markup);
            }
        }
    }
}

glib::wrapper! {
    pub struct PageHeaderLayout(ObjectSubclass<imp::PageHeaderLayout>) @extends gtk4::LayoutManager;
}

impl PageHeaderLayout {
    /// A layout for a header that holds `parts`.
    pub fn new(parts: HeaderParts) -> Self {
        let layout: Self = glib::Object::new();
        layout.imp().parts.replace(Some(parts));
        layout
    }

    /// Shows `address` in the pill, in the widest form its room fits.
    pub fn show(&self, address: AddressLabel) {
        let imp = self.imp();
        if let Some(parts) = imp.parts.borrow().as_ref() {
            let markup = markup(&address);
            parts.text.set_markup(&markup);
            imp.shown.replace(markup);
        }
        imp.address.replace(address);
        self.layout_changed();
    }
}

// The label's own ink is faint, and the name takes the normal ink, which is the same foreground at full alpha.
fn markup(address: &AddressLabel) -> String {
    let escape = |text: &str| glib::markup_escape_text(text).to_string();
    format!(
        "{}<span alpha=\"100%\">{}</span>{}",
        escape(&address.folder),
        escape(&address.name),
        escape(&address.detail)
    )
}

fn children(widget: &gtk4::Widget) -> impl Iterator<Item = gtk4::Widget> {
    std::iter::successors(widget.first_child(), |child| child.next_sibling())
}

fn natural(widget: &impl IsA<gtk4::Widget>) -> i32 {
    widget.measure(gtk4::Orientation::Horizontal, -1).1
}

fn text_width(label: &gtk4::Label, text: &str) -> i32 {
    label.create_pango_layout(Some(text)).pixel_size().0
}

fn title_width(parts: &HeaderParts) -> Option<i32> {
    (!parts.name.text().is_empty()).then(|| natural(&parts.name))
}

fn available(parts: &HeaderParts) -> Vec<&gtk4::Widget> {
    parts
        .controls
        .iter()
        .filter(|control| control.is_visible())
        .collect()
}

fn controls_width(controls: &[&gtk4::Widget]) -> i32 {
    let gaps = Spacing::S2 * (controls.len() as i32 - 1).max(0);
    controls
        .iter()
        .map(|control| natural(*control))
        .sum::<i32>()
        + gaps
}
