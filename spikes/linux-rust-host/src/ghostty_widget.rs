use gtk4::gdk;
use gtk4::glib;
use gtk4::graphene;
use gtk4::gsk;
use gtk4::prelude::*;
use gtk4::subclass::prelude::*;
use std::cell::{Cell, RefCell};
use std::ffi::c_void;
use std::sync::atomic::{AtomicBool, Ordering};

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
        wakeup_cb: extern "C" fn(*mut c_void),
        render_cb: extern "C" fn(*mut c_void),
        userdata: *mut c_void,
    ) -> *mut ZtGhostty;
    fn zt_ghostty_tick(g: *mut ZtGhostty);
    fn zt_ghostty_set_size(g: *mut ZtGhostty, width_px: u32, height_px: u32, scale: f64);
    fn zt_ghostty_feed(g: *mut ZtGhostty, data: *const u8, len: usize);
    fn zt_ghostty_canvas_size(g: *mut ZtGhostty, width_px: *mut u32, height_px: *mut u32);
    fn zt_ghostty_take_frame(g: *mut ZtGhostty, out: *mut ZtFrameInfo) -> *mut ZtFrame;
    fn zt_ghostty_release_frame(frame: *mut ZtFrame);
    fn zt_ghostty_report_health(g: *mut ZtGhostty, healthy: bool);
    fn zt_ghostty_destroy(g: *mut ZtGhostty);
}

pub fn init_ghostty() -> Result<(), String> {
    let rc = unsafe { zt_ghostty_init() };
    if rc == 0 {
        Ok(())
    } else {
        Err(format!("ghostty_init failed with code {rc}"))
    }
}

struct WakeBox {
    weak: glib::SendWeakRef<GhosttyWidget>,
    wake_queued: AtomicBool,
    render_pending: AtomicBool,
}

extern "C" fn on_wakeup(userdata: *mut c_void) {
    let wake = unsafe { &*(userdata as *const WakeBox) };
    if wake.wake_queued.swap(true, Ordering::AcqRel) {
        return;
    }
    let weak = wake.weak.clone();
    let wake_addr = userdata as usize;
    glib::MainContext::default().invoke(move || {
        if let Some(w) = weak.upgrade() {
            let wake = unsafe { &*(wake_addr as *const WakeBox) };
            wake.wake_queued.store(false, Ordering::Release);
            let h = w.imp().handle.get();
            if !h.is_null() {
                unsafe { zt_ghostty_tick(h) };
            }
            if wake.render_pending.swap(false, Ordering::AcqRel) {
                w.queue_draw();
            }
        }
    });
}

extern "C" fn on_render(userdata: *mut c_void) {
    let wake = unsafe { &*(userdata as *const WakeBox) };
    wake.render_pending.store(true, Ordering::Release);
}

mod imp {
    use super::*;

    pub struct GhosttyWidget {
        pub(super) handle: Cell<*mut ZtGhostty>,
        pub(super) wake_box: Cell<*mut WakeBox>,
        pub frame_node: RefCell<Option<gsk::RenderNode>>,
        pub width: Cell<i32>,
        pub height: Cell<i32>,
        pub scale: Cell<f64>,
        pub presented_dmabuf: Cell<bool>,
        pub dmabuf_frames: Cell<u32>,
        pub total_frames: Cell<u32>,
        pub logged_path: Cell<bool>,
        pub initial_fixture_sent: Cell<bool>,
        pub initial_fixture: RefCell<Vec<u8>>,
    }

    impl Default for GhosttyWidget {
        fn default() -> Self {
            Self {
                handle: Cell::new(std::ptr::null_mut()),
                wake_box: Cell::new(std::ptr::null_mut()),
                frame_node: RefCell::new(None),
                width: Cell::new(0),
                height: Cell::new(0),
                scale: Cell::new(0.0),
                presented_dmabuf: Cell::new(false),
                dmabuf_frames: Cell::new(0),
                total_frames: Cell::new(0),
                logged_path: Cell::new(false),
                initial_fixture_sent: Cell::new(false),
                initial_fixture: RefCell::new(Vec::new()),
            }
        }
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
            let wake_ptr = self.wake_box.replace(std::ptr::null_mut());
            if !wake_ptr.is_null() {
                unsafe {
                    drop(Box::from_raw(wake_ptr));
                }
            }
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
            self.scale.set(scale);

            let handle = self.handle.get();
            if handle.is_null() {
                return;
            }
            let px_w = ((width as f64) * scale + 0.5).max(1.0) as u32;
            let px_h = ((height as f64) * scale + 0.5).max(1.0) as u32;
            unsafe { zt_ghostty_set_size(handle, px_w, px_h, scale) };
            if !self.initial_fixture_sent.replace(true) {
                let bytes = self.initial_fixture.borrow();
                if !bytes.is_empty() {
                    unsafe { zt_ghostty_feed(handle, bytes.as_ptr(), bytes.len()) };
                }
            }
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
                if info.width == canvas_w && info.height == canvas_h && info.width > 0 && info.height > 0 {
                    if let Some(node) = self.build_frame_node(frame, &info, scale) {
                        *self.frame_node.borrow_mut() = Some(node);
                        self.total_frames.set(self.total_frames.get() + 1);
                    }
                } else {
                    unsafe { zt_ghostty_release_frame(frame) };
                }
            }

            if let Some(node) = self.frame_node.borrow().as_ref() {
                let bounds = graphene::Rect::new(0.0, 0.0, self.width.get() as f32, self.height.get() as f32);
                snapshot.push_clip(&bounds);
                snapshot.append_node(node);
                snapshot.pop();
            }
        }
    }

    impl GhosttyWidget {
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
                        self.dmabuf_frames.set(self.dmabuf_frames.get() + 1);
                        if !self.logged_path.replace(true) {
                            println!(
                                "rust-ghostty: DMA-BUF zero-copy (fourcc=0x{:08x}, modifier=0x{:016x}, planes={})",
                                info.fourcc, info.modifier, info.num_planes
                            );
                        }
                        tex
                    }
                    Err(err) => {
                        eprintln!("rust-ghostty: DmabufTextureBuilder failed ({err}); falling back to CPU memory");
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
                if !self.logged_path.replace(true) {
                    println!("rust-ghostty: CPU memory RGBA8 fallback");
                }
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
    pub fn new(initial_fixture: &[u8]) -> Result<Self, String> {
        let widget: Self = glib::Object::new();
        let imp = widget.imp();
        *imp.initial_fixture.borrow_mut() = initial_fixture.to_vec();

        let wake_box = Box::into_raw(Box::new(WakeBox {
            weak: glib::SendWeakRef::from(widget.downgrade()),
            wake_queued: AtomicBool::new(false),
            render_pending: AtomicBool::new(false),
        }));
        let handle = unsafe { zt_ghostty_create(on_wakeup, on_render, wake_box as *mut c_void) };
        if handle.is_null() {
            unsafe {
                drop(Box::from_raw(wake_box));
            }
            return Err("zt_ghostty_create failed".to_string());
        }
        imp.wake_box.set(wake_box);
        imp.handle.set(handle);

        widget.connect_realize(|w| {
            if let Some(native) = w.native()
                && let Some(surface) = native.surface()
            {
                let weak = w.downgrade();
                surface.connect_scale_notify(move |_| {
                    if let Some(widget) = weak.upgrade() {
                        widget.queue_allocate();
                    }
                });
            }
        });

        Ok(widget)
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
