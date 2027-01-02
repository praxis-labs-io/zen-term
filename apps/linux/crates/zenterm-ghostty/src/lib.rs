use gtk4::gdk;
use gtk4::glib;
use gtk4::glib::translate::ToGlibPtr;
use gtk4::graphene;
use gtk4::gsk;
use gtk4::prelude::*;
use gtk4::subclass::prelude::*;
use std::cell::{Cell, OnceCell, RefCell};
use std::ffi::{CStr, CString, c_void};
use std::sync::Arc;

mod config;
mod events;
mod surface;
pub use config::{Color, SurfaceConfig};
pub use events::{Event, Kind, State};
use surface::Surface;
pub use surface::{SurfaceCells, SurfaceFeeder};

/// Where a terminal's view scrolls to. A prompt is one the shell marks with OSC 133.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Scroll {
    Top,
    Bottom,
    PageUp,
    PageDown,
    Selection,
    PreviousPrompt,
    NextPrompt,
}

/// What happens to the path of the file a terminal's screen is written to.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ScreenFilePath {
    Paste,
    Copy,
    Open,
}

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
struct ZtSurfaceSize {
    columns: u16,
    rows: u16,
    width_px: u32,
    height_px: u32,
    cell_width_px: u32,
    cell_height_px: u32,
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
        config_text: *const libc::c_char,
    ) -> *mut ZtGhostty;
    fn zt_ghostty_apply_config(g: *mut ZtGhostty, config_text: *const libc::c_char);
    fn zt_ghostty_set_scroll_multiplier(g: *mut ZtGhostty, multiplier: f64);
    fn zt_ghostty_tick(g: *mut ZtGhostty);
    fn zt_ghostty_set_size(g: *mut ZtGhostty, width_px: u32, height_px: u32);
    fn zt_ghostty_set_scale(g: *mut ZtGhostty, scale: f64);
    fn zt_ghostty_read_screen(g: *mut ZtGhostty) -> *mut libc::c_char;
    fn zt_ghostty_feed(g: *mut ZtGhostty, data: *const u8, len: usize);
    fn zt_ghostty_feed_external(g: *mut ZtGhostty, data: *const u8, len: usize);
    fn zt_ghostty_surface_size(g: *mut ZtGhostty) -> ZtSurfaceSize;
    fn zt_ghostty_read_selection(g: *mut ZtGhostty) -> *mut libc::c_char;
    fn zt_ghostty_binding_action(g: *mut ZtGhostty, action: *const libc::c_char) -> bool;
    fn zt_ghostty_paste_text(g: *mut ZtGhostty, text: *const libc::c_char, len: usize);
    fn zt_ghostty_take_frame(g: *mut ZtGhostty, out: *mut ZtFrameInfo) -> *mut ZtFrame;
    fn zt_ghostty_release_frame(frame: *mut ZtFrame);
    fn zt_ghostty_report_health(g: *mut ZtGhostty, healthy: bool);
    fn zt_ghostty_set_visible(g: *mut ZtGhostty, visible: bool);
    fn zt_ghostty_detach_widget(g: *mut ZtGhostty);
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
        pub(super) surface: OnceCell<Arc<Surface>>,
        pub(super) callback: OnceCell<Callback>,
        pub(super) viewport_changed: OnceCell<Box<dyn Fn()>>,
        pub(super) padding: Cell<(u32, u32)>,
        pub(super) background: Cell<Option<Color>>,
        pub(super) surface_handlers: RefCell<Option<(gdk::Surface, Vec<glib::SignalHandlerId>)>>,
        pub(super) shown: Cell<Option<bool>>,
        pub(super) awaiting_shown_frame: Cell<bool>,
        pub frame_node: RefCell<Option<gsk::RenderNode>>,
        pub width: Cell<i32>,
        pub height: Cell<i32>,
        pub scale: Cell<f64>,
        pub(super) allocated_scale: Cell<f64>,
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
            if let Some(surface) = self.surface.get() {
                surface.close();
            }
            self.disconnect_surface();
        }
    }

    impl WidgetImpl for GhosttyWidget {
        fn map(&self) {
            self.parent_map();
            self.sync_visibility();
        }

        fn unmap(&self) {
            self.parent_unmap();
            self.sync_visibility();
        }

        fn size_allocate(&self, width: i32, height: i32, _baseline: i32) {
            if width < 1 || height < 1 {
                return;
            }
            let obj = self.obj();
            let scale = surface_scale(obj.upcast_ref());
            if width == self.width.get()
                && height == self.height.get()
                && (scale - self.allocated_scale.get()).abs() < 1e-6
            {
                return;
            }
            self.width.set(width);
            self.height.set(height);
            self.allocated_scale.set(scale);
            match self.viewport_changed.get() {
                Some(viewport_changed) => viewport_changed(),
                None => {
                    obj.set_content_scale(scale);
                    obj.set_size(pixels(width, scale), pixels(height, scale));
                }
            }
        }

        fn snapshot(&self, snapshot: &gtk4::Snapshot) {
            let handle = self.handle();
            let scale = self.scale.get();
            if handle.is_null() || scale <= 0.0 {
                return;
            }
            let canvas = unsafe { zt_ghostty_surface_size(handle) };

            let mut info = ZtFrameInfo::default();
            let frame = if self.awaiting_shown_frame.replace(false) {
                shown_frame(handle, &mut info)
            } else {
                unsafe { zt_ghostty_take_frame(handle, &mut info) }
            };
            if !frame.is_null() {
                if info.width == canvas.width_px
                    && info.height == canvas.height_px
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

            let bounds =
                graphene::Rect::new(0.0, 0.0, self.width.get() as f32, self.height.get() as f32);
            if let Some([r, g, b]) = self.background.get() {
                let channel = |value: u8| f32::from(value) / 255.0;
                let color = gdk::RGBA::new(channel(r), channel(g), channel(b), 1.0);
                snapshot.append_color(&color, &bounds);
            }
            if let Some(node) = self.frame_node.borrow().as_ref() {
                snapshot.push_clip(&bounds);
                snapshot.append_node(node);
                snapshot.pop();
            }
        }
    }

    impl GhosttyWidget {
        pub(super) fn handle(&self) -> *mut ZtGhostty {
            let surface = self.surface.get();
            surface.map_or(std::ptr::null_mut(), |surface| surface.handle())
        }

        pub(super) fn disconnect_surface(&self) {
            if let Some((surface, ids)) = self.surface_handlers.take() {
                for id in ids {
                    surface.disconnect(id);
                }
            }
        }

        pub(super) fn sync_visibility(&self) {
            let obj = self.obj();
            let window_shown = obj
                .native()
                .and_then(|native| native.surface())
                .and_then(|surface| surface.dynamic_cast::<gdk::Toplevel>().ok())
                .is_none_or(|toplevel| !toplevel.state().intersects(HIDDEN_TOPLEVEL));
            let shown = obj.is_mapped() && window_shown;
            let was_shown = self.shown.replace(Some(shown));
            if was_shown == Some(shown) || self.handle().is_null() {
                return;
            }
            let shown_again = shown && was_shown == Some(false);
            if shown_again {
                discard_waiting_frame(self.handle());
            }
            unsafe { zt_ghostty_set_visible(self.handle(), shown) };
            if shown_again {
                self.awaiting_shown_frame.set(true);
                obj.queue_draw();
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
                            zt_ghostty_report_health(self.handle(), false);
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

// The compositor suspends a toplevel it shows nowhere, such as one on another workspace.
const HIDDEN_TOPLEVEL: gdk::ToplevelState =
    gdk::ToplevelState::SUSPENDED.union(gdk::ToplevelState::MINIMIZED);

// Ghostty draws once it is told it is visible: a pane shown again waits up to a refresh for that frame, not the stale one.
const SHOWN_FRAME_WAIT: std::time::Duration = std::time::Duration::from_millis(16);

thread_local! {
    // Panes shown in one paint share one wait, so showing a tab of many panes stalls at most one refresh.
    static SHOWN_FRAME_DEADLINE: Cell<Option<std::time::Instant>> = const { Cell::new(None) };
}

// A frame rendered before the pane was hidden holds stale content, and would otherwise be the first one shown.
fn discard_waiting_frame(handle: *mut ZtGhostty) {
    let mut info = ZtFrameInfo::default();
    let frame = unsafe { zt_ghostty_take_frame(handle, &mut info) };
    if !frame.is_null() {
        unsafe { zt_ghostty_release_frame(frame) };
    }
}

fn shown_frame(handle: *mut ZtGhostty, info: &mut ZtFrameInfo) -> *mut ZtFrame {
    let now = std::time::Instant::now();
    let deadline = SHOWN_FRAME_DEADLINE.with(|shared| {
        let deadline = shared
            .get()
            .filter(|deadline| *deadline > now)
            .unwrap_or(now + SHOWN_FRAME_WAIT);
        shared.set(Some(deadline));
        deadline
    });
    loop {
        let frame = unsafe { zt_ghostty_take_frame(handle, info) };
        if !frame.is_null() || std::time::Instant::now() >= deadline {
            return frame;
        }
        std::thread::sleep(std::time::Duration::from_micros(500));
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

fn config_text(config: &SurfaceConfig) -> CString {
    CString::new(config.text()).unwrap_or_default()
}

fn owned(text: *mut libc::c_char) -> Option<String> {
    if text.is_null() {
        return None;
    }
    let owned = unsafe { CStr::from_ptr(text) }
        .to_string_lossy()
        .into_owned();
    unsafe { glib::ffi::g_free(text.cast()) };
    Some(owned)
}

impl GhosttyWidget {
    /// Delivers external I/O and terminal actions on the GTK main loop.
    pub fn new(callback: impl Fn(Event) + 'static) -> Result<Self, String> {
        Self::with_config(&SurfaceConfig::default(), callback)
    }

    /// A widget whose surface draws with `config`. Events arrive on the GTK main loop.
    pub fn with_config(
        config: &SurfaceConfig,
        callback: impl Fn(Event) + 'static,
    ) -> Result<Self, String> {
        init_ghostty()?;
        let widget: Self = glib::Object::new();
        let imp = widget.imp();
        imp.callback.get_or_init(|| Box::new(callback));
        imp.padding.set((config.padding_x, config.padding_y));
        imp.background.set(config.background);
        let surface = imp.surface.get_or_init(|| Surface::new(&widget));
        let handle = unsafe {
            zt_ghostty_create(
                widget.upcast_ref::<gtk4::Widget>().to_glib_none().0,
                Arc::as_ptr(surface).cast(),
                config_text(config).as_ptr(),
            )
        };
        if handle.is_null() {
            return Err("zt_ghostty_create failed".to_string());
        }
        surface.open(handle);
        unsafe { zt_ghostty_set_scroll_multiplier(handle, config.scroll_multiplier) };
        imp.sync_visibility();

        widget.connect_realize(|w| {
            if let Some(native) = w.native()
                && let Some(surface) = native.surface()
            {
                let weak = w.downgrade();
                let mut ids = vec![surface.connect_scale_notify(move |_| {
                    if let Some(widget) = weak.upgrade() {
                        widget.queue_allocate();
                    }
                })];
                if let Some(toplevel) = surface.dynamic_cast_ref::<gdk::Toplevel>() {
                    let weak = w.downgrade();
                    ids.push(toplevel.connect_state_notify(move |_| {
                        if let Some(widget) = weak.upgrade() {
                            widget.imp().sync_visibility();
                        }
                    }));
                }
                w.imp().surface_handlers.replace(Some((surface, ids)));
            }
        });
        widget.connect_unrealize(|w| w.imp().disconnect_surface());
        Ok(widget)
    }

    /// Redraws the live surface with `config`. A changed font or padding changes the cell size and the fitted grid.
    pub fn apply_config(&self, config: &SurfaceConfig) {
        let imp = self.imp();
        imp.padding.set((config.padding_x, config.padding_y));
        imp.background.set(config.background);
        unsafe {
            zt_ghostty_apply_config(imp.handle(), config_text(config).as_ptr());
            zt_ghostty_set_scroll_multiplier(imp.handle(), config.scroll_multiplier);
        }
        match imp.viewport_changed.get() {
            Some(viewport_changed) => viewport_changed(),
            None => self.queue_allocate(),
        }
        self.queue_draw();
    }

    pub fn set_content_scale(&self, scale: f64) {
        if scale.is_finite() && scale > 0.0 && self.imp().scale.replace(scale) != scale {
            unsafe { zt_ghostty_set_scale(self.imp().handle(), scale) };
        }
    }

    pub fn set_size(&self, width_px: u32, height_px: u32) {
        if width_px > 0 && height_px > 0 {
            unsafe { zt_ghostty_set_size(self.imp().handle(), width_px, height_px) };
        }
    }

    /// The grid the surface holds now and its cell size in pixels.
    pub fn surface_size(&self) -> SurfaceCells {
        let size = unsafe { zt_ghostty_surface_size(self.imp().handle()) };
        SurfaceCells {
            columns: size.columns,
            rows: size.rows,
            cell_width_px: size.cell_width_px,
            cell_height_px: size.cell_height_px,
        }
    }

    /// Hands the surface's size to the caller: an allocation stops resizing the surface and calls `viewport_changed`
    /// on the GTK thread, and the caller answers with `fit_grid` and `set_grid`, which adopt the allocation's scale.
    /// It takes effect once, before the first allocation.
    pub fn control_size_externally(&self, viewport_changed: impl Fn() + 'static) {
        let _ = self.imp().viewport_changed.set(Box::new(viewport_changed));
    }

    /// The columns and rows the widget's allocation has room for, or None before its first allocation.
    pub fn fit_grid(&self) -> Option<(u16, u16)> {
        let imp = self.imp();
        self.set_content_scale(imp.allocated_scale.get());
        self.fit(imp.width.get(), imp.height.get())
    }

    /// The columns and rows a widget `width` by `height` logical pixels has room for at its window's scale, for a
    /// widget that has no allocation of its own because it is not shown.
    pub fn fit_grid_unallocated(&self, width: i32, height: i32) -> Option<(u16, u16)> {
        self.set_content_scale(surface_scale(self.upcast_ref()));
        self.fit(width, height)
    }

    fn fit(&self, width: i32, height: i32) -> Option<(u16, u16)> {
        let imp = self.imp();
        let scale = imp.scale.get();
        if width < 1 || height < 1 || scale <= 0.0 {
            return None;
        }
        let cells = self.surface_size();
        let (x, y) = imp.padding.get();
        let fit = |logical: i32, points: u32, cell: u32| {
            config::fit_cells(
                pixels(logical, scale),
                config::padding_px(points, scale),
                cell,
            )
        };
        Some((
            fit(width, x, cells.cell_width_px),
            fit(height, y, cells.cell_height_px),
        ))
    }

    /// Sizes the surface to exactly `columns` by `rows`, whatever the widget's allocation.
    pub fn set_grid(&self, columns: u16, rows: u16) {
        let imp = self.imp();
        self.set_content_scale(imp.allocated_scale.get());
        let scale = imp.scale.get();
        if columns == 0 || rows == 0 || scale <= 0.0 {
            return;
        }
        let cells = self.surface_size();
        let (x, y) = imp.padding.get();
        self.set_size(
            u32::from(columns) * cells.cell_width_px + config::padding_px(x, scale),
            u32::from(rows) * cells.cell_height_px + config::padding_px(y, scale),
        );
        self.queue_draw();
    }

    /// Calls `observer` with each grid the surface commits, on whichever thread resized or fed it and before that
    /// call returns. The observer must not call back into the widget.
    pub fn observe_resizes(&self, observer: impl Fn(SurfaceCells) + Send + Sync + 'static) {
        if let Some(surface) = self.imp().surface.get() {
            surface.observe_resizes(Arc::new(observer));
        }
    }

    /// A handle that feeds program output from another thread and outlives the widget safely.
    pub fn feeder(&self) -> SurfaceFeeder {
        SurfaceFeeder(self.imp().surface.get().unwrap().clone())
    }

    pub fn read_screen_text(&self) -> Option<String> {
        owned(unsafe { zt_ghostty_read_screen(self.imp().handle()) })
    }

    pub fn selection_text(&self) -> Option<String> {
        owned(unsafe { zt_ghostty_read_selection(self.imp().handle()) })
    }

    fn binding_action(&self, action: &CStr) -> bool {
        unsafe { zt_ghostty_binding_action(self.imp().handle(), action.as_ptr()) }
    }

    /// Copies the selection to the display's clipboard. False means there was nothing to copy.
    pub fn copy_selection(&self) -> bool {
        self.binding_action(c"copy_to_clipboard")
    }

    /// Pastes the display's clipboard as the terminal's paste mode asks.
    pub fn paste_clipboard(&self) -> bool {
        self.binding_action(c"paste_from_clipboard")
    }

    pub fn scroll(&self, to: Scroll) -> bool {
        self.binding_action(match to {
            Scroll::Top => c"scroll_to_top",
            Scroll::Bottom => c"scroll_to_bottom",
            Scroll::PageUp => c"scroll_page_up",
            Scroll::PageDown => c"scroll_page_down",
            Scroll::Selection => c"scroll_to_selection",
            Scroll::PreviousPrompt => c"jump_to_prompt:-1",
            Scroll::NextPrompt => c"jump_to_prompt:1",
        })
    }

    /// Clears the screen and the scrollback. False means a full-screen program is drawing.
    pub fn clear_screen(&self) -> bool {
        self.binding_action(c"clear_screen")
    }

    pub fn select_all(&self) -> bool {
        self.binding_action(c"select_all")
    }

    /// Pastes the selected text, which need not be what the clipboard holds. False means nothing is selected.
    pub fn paste_selection(&self) -> bool {
        let selected = self.selection_text();
        if let Some(text) = &selected {
            self.paste_text(text)
        }
        selected.is_some()
    }

    /// Writes the screen and the scrollback to a temporary file, then hands on its path. `Open` runs `xdg-open`.
    pub fn write_screen_file(&self, path: ScreenFilePath) -> bool {
        self.binding_action(match path {
            ScreenFilePath::Paste => c"write_screen_file:paste",
            ScreenFilePath::Copy => c"write_screen_file:copy",
            ScreenFilePath::Open => c"write_screen_file:open",
        })
    }

    pub fn paste_text(&self, text: &str) {
        unsafe { zt_ghostty_paste_text(self.imp().handle(), text.as_ptr().cast(), text.len()) };
    }

    /// Feeds on the GTK thread and draws. Bytes that make the terminal answer need `feeder`, which another thread
    /// drives.
    pub fn feed_output(&self, bytes: &[u8]) {
        let handle = self.imp().handle();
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
