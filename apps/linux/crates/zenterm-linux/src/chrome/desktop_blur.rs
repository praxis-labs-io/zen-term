// The window's bottom layer: asks the compositor to blur the desktop behind a translucent shell, first in the window's drawing so GTK draws no blur itself.

use super::blur_request::BlurRequest;
use gtk4::{glib, graphene, prelude::*, subclass::prelude::*};
use std::cell::Cell;

mod imp {
    use super::*;

    #[derive(Default)]
    pub struct DesktopBlur {
        pub blur: Cell<bool>,
    }

    #[glib::object_subclass]
    impl ObjectSubclass for DesktopBlur {
        const NAME: &'static str = "ZenDesktopBlur";
        type Type = super::DesktopBlur;
        type ParentType = gtk4::Widget;

        fn class_init(class: &mut Self::Class) {
            class.set_layout_manager_type::<gtk4::BinLayout>();
        }
    }

    impl ObjectImpl for DesktopBlur {
        fn dispose(&self) {
            while let Some(child) = self.obj().first_child() {
                child.unparent();
            }
        }
    }

    impl WidgetImpl for DesktopBlur {
        fn snapshot(&self, snapshot: &gtk4::Snapshot) {
            let widget = self.obj();
            if let (true, Some(request)) = (self.blur.get(), BlurRequest::running()) {
                let bounds =
                    graphene::Rect::new(0.0, 0.0, widget.width() as f32, widget.height() as f32);
                request.draw(snapshot, &bounds);
            }
            self.parent_snapshot(snapshot);
        }
    }
}

glib::wrapper! {
    pub struct DesktopBlur(ObjectSubclass<imp::DesktopBlur>) @extends gtk4::Widget,
        @implements gtk4::Accessible, gtk4::Buildable, gtk4::ConstraintTarget;
}

impl DesktopBlur {
    /// A layer holding `child`, which draws the shell's fill above the blur request.
    pub fn new(child: &impl IsA<gtk4::Widget>) -> Self {
        let layer: Self = glib::Object::new();
        child.set_parent(&layer);
        layer
    }

    /// Asks the compositor to blur behind the window, or stops asking.
    pub fn set_blur(&self, blur: bool) {
        if self.imp().blur.replace(blur) != blur {
            self.queue_draw();
        }
    }
}
