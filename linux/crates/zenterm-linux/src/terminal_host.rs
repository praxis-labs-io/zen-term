// A Ghostty widget showing one zenterm-server terminal through an attachment.

use gtk4::glib;
use gtk4::prelude::*;
use std::cell::{Cell, RefCell};
use std::collections::HashMap;
use std::rc::{Rc, Weak};
use std::sync::Arc;
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::Duration;
use zenterm_core::config::GeneralConfig;
use zenterm_core::theme::{AppTheme, Rgb, ThemeFile};
use zenterm_ghostty::{Event, GhosttyWidget, Kind, State, SurfaceCells, SurfaceConfig};
use zenterm_server_client::{
    AttachRequest, AttachmentEvent, FeedRefusal, Grid, GridGate, ServerClient, SizeOwner, Stop,
    SurfaceGrid, TerminalAttachment, ViewerDisplay,
};

const SURFACE_PATIENCE: Duration = Duration::from_secs(5);

/// What a hosted terminal tells the chrome, on the GTK thread.
#[derive(Clone, Debug, PartialEq)]
pub enum HostEvent {
    Title(String),
    /// The program's OSC 7501 status.
    Program {
        state: State,
        kind: Option<Kind>,
        app: String,
        message: String,
        title: String,
    },
    /// The terminal's grid, as the server announced it.
    Size(Grid),
    SizeOwner(SizeOwner),
    Disconnected,
    Reconnected,
    /// The surface could not draw the terminal's grid, and the host detached.
    DrawFailed(String),
    /// The last event.
    Stopped(Stop),
}

/// The surface config that draws `theme` with the accent and the font `general` names.
pub fn surface_config(theme: &ThemeFile, general: &GeneralConfig) -> SurfaceConfig {
    let theme = AppTheme::new(theme, general.accent_color).terminal;
    let color = |rgb: Rgb| [rgb.r, rgb.g, rgb.b];
    SurfaceConfig {
        font_family: Some(general.font_name.clone()),
        font_size: Some(general.font_size),
        background: Some(color(theme.background)),
        foreground: Some(color(theme.foreground)),
        cursor: Some(color(theme.cursor)),
        selection_background: Some(color(theme.selection_background)),
        selection_foreground: Some(color(theme.selection_foreground)),
        palette: theme.palette.iter().copied().map(color).collect(),
        scroll_multiplier: general.scroll_multiplier,
        ..SurfaceConfig::default()
    }
}

thread_local! {
    static HOSTS: RefCell<HashMap<u64, Weak<Inner>>> = RefCell::default();
}

static NEXT_HOST: AtomicU64 = AtomicU64::new(1);

// Other threads name a host by id, because the host itself never leaves the GTK thread.
fn on_gtk_thread(id: u64, work: impl FnOnce(&Rc<Inner>) + Send + 'static) {
    glib::idle_add_once(move || {
        let host = HOSTS.with_borrow(|hosts| hosts.get(&id).and_then(Weak::upgrade));
        if let Some(host) = host {
            work(&host);
        }
    });
}

fn surface_grid(cells: SurfaceCells) -> SurfaceGrid {
    SurfaceGrid {
        grid: Grid {
            columns: cells.columns,
            rows: cells.rows,
        },
        cell_width: cells.cell_width_px,
        cell_height: cells.cell_height_px,
    }
}

struct Inner {
    id: u64,
    widget: GhosttyWidget,
    client: ServerClient,
    address: RefCell<Option<String>>,
    gate: Arc<GridGate>,
    attachment: RefCell<Option<TerminalAttachment>>,
    display: RefCell<ViewerDisplay>,
    focused: Cell<Option<bool>>,
    restyle: RefCell<Option<SurfaceConfig>>,
    // The logical size the widget will show at, while it has no allocation of its own.
    unshown: Cell<Option<(i32, i32)>>,
    events: Box<dyn Fn(HostEvent)>,
}

impl Inner {
    fn with_attachment(&self, send: impl FnOnce(&TerminalAttachment)) {
        if let Some(attachment) = self.attachment.borrow().as_ref() {
            send(attachment);
        }
    }

    fn surface_event(&self, event: Event) {
        match event {
            Event::Write(bytes) => self.with_attachment(|attachment| {
                attachment.write(&bytes);
            }),
            Event::Automatic(bytes) => self.with_attachment(|attachment| {
                attachment.answer(&bytes);
            }),
            Event::Focus(focused) => {
                self.focused.set(Some(focused));
                self.with_attachment(|attachment| attachment.focus(focused));
            }
            Event::Resize { .. } => (),
            Event::Title(title) => (self.events)(HostEvent::Title(title)),
            Event::ProgramStatus {
                state,
                kind,
                app,
                message,
                title,
            } => (self.events)(HostEvent::Program {
                state,
                kind,
                app,
                message,
                title,
            }),
        }
    }

    fn layout(&self) {
        let Some(terminal) = self.gate.begin_layout() else {
            return;
        };
        let restyled = self.restyle.take();
        if let Some(config) = &restyled {
            let cell = self.display.borrow().cell;
            self.display.replace(ViewerDisplay {
                cell,
                ..display(config)
            });
            self.widget.apply_config(config);
        }
        let unshown = || {
            let (width, height) = self.unshown.get()?;
            self.widget.fit_grid_unallocated(width, height)
        };
        let fit = if self.widget.is_mapped() {
            self.widget.fit_grid().or_else(unshown)
        } else {
            unshown().or_else(|| self.widget.fit_grid())
        };
        let fit = fit.map_or(Grid::default(), |fit| Grid {
            columns: fit.0,
            rows: fit.1,
        });
        let mut requested = None;
        let mut undrawable = false;
        if terminal.is_valid() && fit.is_valid() {
            self.widget.set_grid(terminal.columns, terminal.rows);
            let drawn = surface_grid(self.widget.surface_size());
            undrawable = drawn.grid != terminal;
            requested = Some(drawn);
        }
        let cells = self.widget.surface_size();
        let (fit_changed, again) = self.gate.finish_layout(fit, requested);
        if undrawable {
            self.fail(format!(
                "the surface cannot draw {}x{}",
                terminal.columns, terminal.rows
            ));
            return;
        }
        if fit.is_valid() {
            let cell = Some((cells.cell_width_px, cells.cell_height_px));
            let cell_changed = self.display.borrow().cell != cell;
            self.display.borrow_mut().cell = cell;
            if self.attachment.borrow().is_none() {
                self.attach(fit);
            } else {
                self.with_attachment(|attachment| {
                    if fit_changed {
                        attachment.resize(fit);
                    }
                    if cell_changed || restyled.is_some() {
                        attachment.report(self.display.borrow().clone());
                    }
                });
            }
        }
        if again {
            on_gtk_thread(self.id, |host| host.layout());
        }
    }

    fn attach(&self, fit: Grid) {
        let Some(address) = self.address.borrow().clone() else {
            return;
        };
        let request = AttachRequest {
            address,
            grid: fit,
            display: Some(self.display.borrow().clone()),
            shown: self.widget.is_mapped(),
        };
        let id = self.id;
        let gate = self.gate.clone();
        let feeder = self.widget.feeder();
        let attachment = self.client.attach(request, move |event| match event {
            AttachmentEvent::Output(bytes) => match gate.begin_feed(SURFACE_PATIENCE) {
                Ok(()) => {
                    feeder.feed(&bytes);
                    if gate.end_feed() {
                        on_gtk_thread(id, |host| host.layout());
                    }
                }
                Err(FeedRefusal::Closed) => (),
                Err(refusal) => {
                    let reason = format!("output arrived with no grid to draw it on: {refusal:?}");
                    on_gtk_thread(id, move |host| host.fail(reason));
                }
            },
            AttachmentEvent::Size(grid) => {
                if gate.terminal_sized(grid) {
                    on_gtk_thread(id, |host| host.layout());
                }
                on_gtk_thread(id, move |host| (host.events)(HostEvent::Size(grid)));
            }
            AttachmentEvent::SizeOwner(owner) => {
                gate.set_owner(owner.clone());
                on_gtk_thread(id, move |host| (host.events)(HostEvent::SizeOwner(owner)));
            }
            AttachmentEvent::Bound => (),
            AttachmentEvent::Disconnected => {
                on_gtk_thread(id, |host| (host.events)(HostEvent::Disconnected));
            }
            AttachmentEvent::Reconnected => {
                on_gtk_thread(id, |host| (host.events)(HostEvent::Reconnected));
            }
            AttachmentEvent::Stopped(stop) => {
                gate.close();
                on_gtk_thread(id, move |host| (host.events)(HostEvent::Stopped(stop)));
            }
        });
        if let Some(focused) = self.focused.get() {
            attachment.focus(focused);
        }
        self.attachment.replace(Some(attachment));
    }

    fn fail(&self, reason: String) {
        self.gate.close();
        self.with_attachment(TerminalAttachment::detach);
        (self.events)(HostEvent::DrawFailed(reason));
    }
}

impl Drop for Inner {
    fn drop(&mut self) {
        HOSTS.with_borrow_mut(|hosts| hosts.remove(&self.id));
        self.gate.close();
        self.with_attachment(TerminalAttachment::detach);
    }
}

/// One terminal of a zenterm-server, drawn by a Ghostty widget. It attaches once the widget has an allocation to
/// fit, keeps the surface at the grid the server announces, tells the server whether the widget is mapped, and
/// detaches when dropped.
pub struct TerminalHost {
    inner: Rc<Inner>,
}

impl TerminalHost {
    /// Hosts the terminal at `address`. `events` runs on the GTK thread, and `Stopped` is its last call unless the
    /// host is dropped first.
    pub fn new(
        client: &ServerClient,
        address: &str,
        config: &SurfaceConfig,
        events: impl Fn(HostEvent) + 'static,
    ) -> Result<Self, String> {
        Self::pending(client, Some(address), config, events)
    }

    /// Hosts a terminal whose address `bind` gives later, or `address` when it is known now.
    pub fn pending(
        client: &ServerClient,
        address: Option<&str>,
        config: &SurfaceConfig,
        events: impl Fn(HostEvent) + 'static,
    ) -> Result<Self, String> {
        let id = NEXT_HOST.fetch_add(1, Ordering::Relaxed);
        let host = move || HOSTS.with_borrow(|hosts| hosts.get(&id).and_then(Weak::upgrade));
        let widget = GhosttyWidget::with_config(config, move |event| {
            if let Some(host) = host() {
                host.surface_event(event);
            }
        })?;
        let gate = Arc::new(GridGate::default());
        gate.surface_resized(surface_grid(widget.surface_size()));
        let resized = gate.clone();
        widget.observe_resizes(move |cells| {
            if resized.surface_resized(surface_grid(cells)) {
                on_gtk_thread(id, |host| host.layout());
            }
        });
        let viewport = gate.clone();
        widget.control_size_externally(move || {
            if viewport.viewport_changed() {
                on_gtk_thread(id, |host| host.layout());
            }
        });
        let inner = Rc::new(Inner {
            id,
            widget,
            client: client.clone(),
            address: RefCell::new(address.map(str::to_string)),
            gate,
            attachment: RefCell::default(),
            display: RefCell::new(display(config)),
            focused: Cell::new(None),
            restyle: RefCell::default(),
            unshown: Cell::new(None),
            events: Box::new(events),
        });
        HOSTS.with_borrow_mut(|hosts| hosts.insert(id, Rc::downgrade(&inner)));
        let shown = |shown: bool| {
            let host = Rc::downgrade(&inner);
            move |_: &GhosttyWidget| {
                if let Some(host) = host.upgrade() {
                    host.with_attachment(|attachment| attachment.show(shown));
                }
            }
        };
        inner.widget.connect_map(shown(true));
        inner.widget.connect_unmap(shown(false));
        Ok(Self { inner })
    }

    pub fn widget(&self) -> &GhosttyWidget {
        &self.inner.widget
    }

    pub fn address(&self) -> Option<String> {
        self.inner.address.borrow().clone()
    }

    /// Gives a pending host its terminal, which it attaches at its next layout.
    pub fn bind(&self, address: &str) {
        self.inner.address.replace(Some(address.to_string()));
        on_gtk_thread(self.inner.id, |host| host.layout());
    }

    /// Fits a widget that shows nowhere to `width` by `height` logical pixels and attaches it at that grid, unshown,
    /// so the server keeps its size until it shows. Its first allocation takes over.
    pub fn attach_unshown(&self, width: i32, height: i32) {
        if self.inner.unshown.replace(Some((width, height))) == Some((width, height)) {
            return;
        }
        on_gtk_thread(self.inner.id, |host| host.layout());
    }

    /// Redraws with `config` and reports the new colors and cell size to the server. The surface changes at the
    /// next layout, between feeds, because a new font changes its grid.
    pub fn apply_config(&self, config: &SurfaceConfig) {
        self.inner.restyle.replace(Some(config.clone()));
        if self.inner.gate.viewport_changed() {
            on_gtk_thread(self.inner.id, |host| host.layout());
        }
    }

    /// Sends typed or pasted bytes to the program. False means they were dropped.
    pub fn write(&self, bytes: &[u8]) -> bool {
        let attachment = self.inner.attachment.borrow();
        attachment
            .as_ref()
            .is_some_and(|attachment| attachment.write(bytes))
    }

    /// Leaves the terminal running and ends the attachment. `Stopped` follows once queued input is sent.
    pub fn detach(&self) {
        if self.inner.attachment.borrow().is_some() {
            self.inner.with_attachment(TerminalAttachment::detach);
        } else if self.inner.gate.begin_layout().is_some() {
            self.inner.gate.close();
            (self.inner.events)(HostEvent::Stopped(Stop::Detached));
        }
    }
}

fn display(config: &SurfaceConfig) -> ViewerDisplay {
    ViewerDisplay {
        background: config.background,
        foreground: config.foreground,
        cursor: config.cursor,
        cell: None,
        palette: config.palette.clone(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use zenterm_core::{keymap::Platform, theme::AccentSlot};

    #[test]
    fn a_terminal_draws_its_cursor_in_the_accent_and_names_its_selected_text() {
        let theme =
            ThemeFile::parse("foreground = #0a0b0c\ncursor-color = #010203\npalette = 5=#040506");
        let general = GeneralConfig {
            accent_color: Some(AccentSlot::Magenta),
            ..GeneralConfig::defaults(Platform::Linux)
        };
        let config = surface_config(&theme, &general);
        assert_eq!(config.cursor, Some([4, 5, 6]));
        assert_eq!(config.selection_foreground, Some([10, 11, 12]));
    }
}
