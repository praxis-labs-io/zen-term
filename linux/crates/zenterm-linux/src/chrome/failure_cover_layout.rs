// How a failed page's cover stacks its badge, title and message, as the Mac's `PageFailureView` does.

use gtk4::{glib, prelude::*, subclass::prelude::*};
use std::cell::RefCell;
use zenterm_core::tokens::{PaneState, Spacing};

mod imp {
    use super::*;

    #[derive(Default)]
    pub struct FailureCoverLayout {
        pub parts: RefCell<Option<[gtk4::Widget; 3]>>,
    }

    #[glib::object_subclass]
    impl ObjectSubclass for FailureCoverLayout {
        const NAME: &'static str = "ZenFailureCoverLayout";
        type Type = super::FailureCoverLayout;
        type ParentType = gtk4::LayoutManager;
    }

    impl ObjectImpl for FailureCoverLayout {}

    impl LayoutManagerImpl for FailureCoverLayout {
        fn measure(
            &self,
            _widget: &gtk4::Widget,
            _orientation: gtk4::Orientation,
            _for_size: i32,
        ) -> (i32, i32, i32, i32) {
            (0, 0, -1, -1)
        }

        fn allocate(&self, _widget: &gtk4::Widget, width: i32, height: i32, _baseline: i32) {
            let parts = self.parts.borrow();
            let Some([badge, title, message]) = parts.as_ref() else {
                return;
            };
            let room = PaneState::MESSAGE_WIDTH
                .min(width - 2 * Spacing::S16)
                .max(0);
            let wide =
                |part: &gtk4::Widget| part.measure(gtk4::Orientation::Horizontal, -1).1.min(room);
            let tall = |part: &gtk4::Widget, w: i32| part.measure(gtk4::Orientation::Vertical, w).1;
            let (title_w, message_w) = (wide(title), wide(message));
            let text = tall(title, title_w) + Spacing::S8 + tall(message, message_w);
            let badge_w = badge.measure(gtk4::Orientation::Horizontal, -1).1;
            let badge_room = tall(badge, badge_w) + Spacing::S12;
            let shows_badge = text + badge_room <= height;
            badge.set_child_visible(shows_badge);
            let mut y = (height - text - if shows_badge { badge_room } else { 0 }) / 2;
            let mut place = |part: &gtk4::Widget, w: i32, after: i32| {
                let h = tall(part, w);
                part.size_allocate(&gtk4::Allocation::new((width - w) / 2, y, w, h), -1);
                y += h + after;
            };
            if shows_badge {
                place(badge, badge_w, Spacing::S12);
            }
            place(title, title_w, Spacing::S8);
            place(message, message_w, 0);
        }
    }
}

glib::wrapper! {
    pub struct FailureCoverLayout(ObjectSubclass<imp::FailureCoverLayout>) @extends gtk4::LayoutManager;
}

impl FailureCoverLayout {
    /// A layout for a cover whose children are `badge`, `title` and `message`, in that order.
    pub fn new(badge: gtk4::Widget, title: gtk4::Widget, message: gtk4::Widget) -> Self {
        let layout: Self = glib::Object::new();
        layout.imp().parts.replace(Some([badge, title, message]));
        layout
    }
}
