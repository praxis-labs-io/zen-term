use gtk4::gdk;
use gtk4::glib;
use gtk4::glib::translate::ToGlibPtr;
use gtk4::graphene;
use gtk4::gsk;
use gtk4::prelude::*;
use gtk4::subclass::prelude::*;
use std::cell::{Cell, OnceCell, RefCell};
use std::ffi::{CStr, c_void};

mod events;
use events::Mailbox;
pub use events::{Event, Kind, State};

const FRAME_KIND_DMABUF: i32 = 1;
const FRAME_KIND_MEMORY: i32 = 2;

#[repr(C)]
struct ZtGhostty {
    _private: [u8; 0],
}

#[repr(C)]
struct ZtFrame {
    _private: [u8; 0],
}

#[repr(C)]
#[derive(Default)]
struct ZtFrameInfo {
    kind: i32,
    width: u32,
    height: u32,
    fourcc: u32,
    modifier: u64,
    premultiplied: bool,
    num_planes: u8,
    fds: [i32; 4],
    offsets: [i32; 4],
    strides: [i32; 4],
    pixels: *const u8,
    len: usize,
    stride: usize,
}

unsafe extern "C" {
    fn zt_ghostty_init() -> i32;
    fn zt_ghostty_create(
        widget: *mut gtk4::ffi::GtkWidget,
        userdata: *const c_void,
    ) -> *mut ZtGhostty;
    fn zt_ghostty_tick(g: *mut ZtGhostty);
    fn zt_ghostty_set_size(g: *mut ZtGhostty, width_px: u32, height_px: u32);
    fn zt_ghostty_set_scale(g: *mut ZtGhostty, scale: f64);
    fn zt_ghostty_read_screen(g: *mut ZtGhostty) -> *mut libc::c_char;
    fn zt_ghostty_feed(g: *mut ZtGhostty, data: *const u8, len: usize);
    fn zt_ghostty_canvas_size(g: *mut ZtGhostty, width_px: *mut u32, height_px: *mut u32);
    fn zt_ghostty_take_frame(g: *mut ZtGhostty, out: *mut ZtFrameInfo) -> *mut ZtFrame;
    fn zt_ghostty_release_frame(frame: *mut ZtFrame);
    fn zt_ghostty_report_health(g: *mut ZtGhostty, healthy: bool);
    fn zt_ghostty_destroy(g: *mut ZtGhostty);
}

pub fn init_ghostty() -> Result<(), String> {
    static INIT: std::sync::OnceLock<i32> = std::sync::OnceLock::new();
    let rc = *INIT.get_or_init(|| unsafe { zt_ghostty_init() });
    if rc == 0 {
        Ok(())
    } else {
        Err(format!("ghostty_init failed with code {rc}"))
    }
}

fn pixels(logical: i32, scale: f64) -> u32 {
    (f64::from(logical) * scale).round().max(1.0) as u32
}

#[test]
fn fractional_scale_rounds_the_extent_not_the_scale() {
    assert_eq!(pixels(401, 1.5), 602);
    assert_eq!(pixels(401, 1.6), 642);
    assert_eq!(pixels(1, 0.25), 1);
}

mod imp {
    use super::*;

    type Callback = Box<dyn Fn(Event)>;

    #[derive(Default)]
    pub struct GhosttyWidget {
        pub(super) handle: Cell<*mut ZtGhostty>,
        pub(super) mail: OnceCell<Mailbox>,
        pub(super) callback: OnceCell<Callback>,
        pub(super) scale_handler: RefCell<Option<(gdk::Surface, glib::SignalHandlerId)>>,
        pub frame_node: RefCell<Option<gsk::RenderNode>>,
        pub width: Cell<i32>,
        pub height: Cell<i32>,
        pub scale: Cell<f64>,
        pub presented_dmabuf: Cell<bool>,
        pub total_frames: Cell<u32>,
    }

    #[glib::object_subclass]
    impl ObjectSubclass for GhosttyWidget {
        const NAME: &'static str = "ZenGhosttyWidget";
        type Type = super::GhosttyWidget;
        type ParentType = gtk4::Widget;
    }

    impl ObjectImpl for GhosttyWidget {
        fn dispose(&self) {
            self.frame_node.borrow_mut().take();
            let handle = self.handle.replace(std::ptr::null_mut());
            if !handle.is_null() {
                unsafe { zt_ghostty_destroy(handle) };
            }
            self.disconnect_scale();
        }
    }

    impl WidgetImpl for GhosttyWidget {
        fn size_allocate(&self, width: i32, height: i32, _baseline: i32) {
            if width < 1 || height < 1 {
                return;
            }
            let obj = self.obj();
            let scale = surface_scale(obj.upcast_ref());
            if width == self.width.get()
                && height == self.height.get()
                && (scale - self.scale.get()).abs() < 1e-6
            {
                return;
            }
            self.width.set(width);
            self.height.set(height);
            obj.set_content_scale(scale);
            obj.set_size(pixels(width, scale), pixels(height, scale));
        }

        fn snapshot(&self, snapshot: &gtk4::Snapshot) {
            let handle = self.handle.get();
            let scale = self.scale.get();
            if handle.is_null() || scale <= 0.0 {
                return;
            }
            let mut canvas_w = 0u32;
            let mut canvas_h = 0u32;
            unsafe { zt_ghostty_canvas_size(handle, &mut canvas_w, &mut canvas_h) };

            let mut info = ZtFrameInfo::default();
            let frame = unsafe { zt_ghostty_take_frame(handle, &mut info) };
            if !frame.is_null() {
                if info.width == canvas_w
                    && info.height == canvas_h
                    && info.width > 0
                    && info.height > 0
                {
                    if let Some(node) = self.build_frame_node(frame, &info, scale) {
                        *self.frame_node.borrow_mut() = Some(node);
                        self.total_frames.set(self.total_frames.get() + 1);
                    }
                } else {
                    unsafe { zt_ghostty_release_frame(frame) };
                }
            }

            if let Some(node) = self.frame_node.borrow().as_ref() {
                let bounds = graphene::Rect::new(
                    0.0,
                    0.0,
                    self.width.get() as f32,
                    self.height.get() as f32,
                );
                snapshot.push_clip(&bounds);
                snapshot.append_node(node);
                snapshot.pop();
            }
        }
    }

    impl GhosttyWidget {
        pub(super) fn disconnect_scale(&self) {
            if let Some((surface, id)) = self.scale_handler.take() {
                surface.disconnect(id);
            }
        }

        fn build_frame_node(
            &self,
            frame: *mut ZtFrame,
            info: &ZtFrameInfo,
            scale: f64,
        ) -> Option<gsk::RenderNode> {
            let texture: gdk::Texture = if info.kind == FRAME_KIND_DMABUF {
                let mut builder = gdk::DmabufTextureBuilder::new()
                    .set_display(&self.obj().display())
                    .set_width(info.width)
                    .set_height(info.height)
                    .set_fourcc(info.fourcc)
                    .set_modifier(info.modifier)
                    .set_premultiplied(info.premultiplied)
                    .set_n_planes(info.num_planes as u32);
                for i in 0..(info.num_planes as usize).min(4) {
                    builder = unsafe { builder.set_fd(i as u32, info.fds[i]) }
                        .set_offset(i as u32, info.offsets[i] as u32)
                        .set_stride(i as u32, info.strides[i] as u32);
                }
                let frame_addr = frame as usize;
                match unsafe {
                    builder.build_with_release_func(move || {
                        zt_ghostty_release_frame(frame_addr as *mut ZtFrame);
                    })
                } {
                    Ok(tex) => {
                        self.presented_dmabuf.set(true);
                        tex
                    }
                    Err(err) => {
                        eprintln!(
                            "rust-ghostty: DmabufTextureBuilder failed ({err}); falling back to CPU memory"
                        );
                        unsafe {
                            zt_ghostty_release_frame(frame);
                            zt_ghostty_report_health(self.handle.get(), false);
                        }
                        return None;
                    }
                }
            } else if info.kind == FRAME_KIND_MEMORY {
                let slice = unsafe { std::slice::from_raw_parts(info.pixels, info.len) };
                let bytes = glib::Bytes::from(slice);
                unsafe { zt_ghostty_release_frame(frame) };
                self.presented_dmabuf.set(false);
                gdk::MemoryTexture::new(
                    info.width as i32,
                    info.height as i32,
                    gdk::MemoryFormat::R8g8b8a8Premultiplied,
                    &bytes,
                    info.stride,
                )
                .upcast()
            } else {
                unsafe { zt_ghostty_release_frame(frame) };
                return None;
            };

            let w = (info.width as f64 / scale) as f32;
            let h = (info.height as f64 / scale) as f32;
            let snap = gtk4::Snapshot::new();
            snap.translate(&graphene::Point::new(0.0, h));
            snap.scale(1.0, -1.0);
            snap.append_texture(&texture, &graphene::Rect::new(0.0, 0.0, w, h));
            snap.to_node()
        }
    }
}

fn surface_scale(widget: &gtk4::Widget) -> f64 {
    if let Some(native) = widget.native()
        && let Some(surface) = native.surface()
    {
        let scale = surface.scale();
        if scale > 0.0 {
            return scale;
        }
    }
    let factor = widget.scale_factor();
    if factor > 0 { factor as f64 } else { 1.0 }
}

glib::wrapper! {
    pub struct GhosttyWidget(ObjectSubclass<imp::GhosttyWidget>)
        @extends gtk4::Widget,
        @implements gtk4::Accessible, gtk4::Buildable, gtk4::ConstraintTarget;
}

impl GhosttyWidget {
    /// Delivers external I/O and terminal actions on the GTK main loop.
    pub fn new(callback: impl Fn(Event) + 'static) -> Result<Self, String> {
        init_ghostty()?;
        let widget: Self = glib::Object::new();
        let imp = widget.imp();
        imp.callback.get_or_init(|| Box::new(callback));
        let mail = imp.mail.get_or_init(|| Mailbox::new(&widget));
        let handle = unsafe {
            zt_ghostty_create(
                widget.upcast_ref::<gtk4::Widget>().to_glib_none().0,
                std::ptr::from_ref(mail).cast(),
            )
        };
        if handle.is_null() {
            return Err("zt_ghostty_create failed".to_string());
        }
        imp.handle.set(handle);

        widget.connect_realize(|w| {
            if let Some(native) = w.native()
                && let Some(surface) = native.surface()
            {
                let weak = w.downgrade();
                let id = surface.connect_scale_notify(move |_| {
                    if let Some(widget) = weak.upgrade() {
                        widget.queue_allocate();
                    }
                });
                w.imp().scale_handler.replace(Some((surface, id)));
            }
        });
        widget.connect_unrealize(|w| w.imp().disconnect_scale());
        Ok(widget)
    }

    pub fn set_content_scale(&self, scale: f64) {
        if scale.is_finite() && scale > 0.0 && self.imp().scale.replace(scale) != scale {
            unsafe { zt_ghostty_set_scale(self.imp().handle.get(), scale) };
        }
    }

    pub fn set_size(&self, width_px: u32, height_px: u32) {
        if width_px > 0 && height_px > 0 {
            unsafe { zt_ghostty_set_size(self.imp().handle.get(), width_px, height_px) };
        }
    }

    pub fn read_screen_text(&self) -> Option<String> {
        let ptr = unsafe { zt_ghostty_read_screen(self.imp().handle.get()) };
        if ptr.is_null() {
            return None;
        }
        let text = unsafe { CStr::from_ptr(ptr) }
            .to_string_lossy()
            .into_owned();
        unsafe { glib::ffi::g_free(ptr.cast()) };
        Some(text)
    }

    pub fn feed_output(&self, bytes: &[u8]) {
        let handle = self.imp().handle.get();
        if !handle.is_null() {
            unsafe { zt_ghostty_feed(handle, bytes.as_ptr(), bytes.len()) };
        }
    }

    pub fn presented_dmabuf(&self) -> bool {
        self.imp().presented_dmabuf.get()
    }

    pub fn total_frames(&self) -> u32 {
        self.imp().total_frames.get()
    }
}
