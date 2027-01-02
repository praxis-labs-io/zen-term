use super::pane_view::PaneView;
use crate::chrome::{
    state::{Page, RIGHT_DRAWER_RATIO, Slot},
    window::Window,
};
use crate::features::nav_drag::dnd::{self, Hover, Shape};
use gtk4::{gdk, prelude::*};
use std::{
    cell::{Cell, RefCell},
    collections::HashMap,
    rc::Rc,
};
use zenterm_core::panes::{PaneFloor, PaneNode, PaneRect, PaneSize, PaneTree, SplitAxis};

const MARK: &str = "mark";
const DRAWER_HANDLE: &str = "bottom-drawer";
const RIGHT_HANDLE: &str = "right-drawer";
// The Mac's Scratch card, `ToolFloat.scratch`'s fractions, which a float pane shows on too.
pub const PANE_FLOAT_SHARE: (f64, f64) = (0.7, 0.6);

struct Layout {
    tree: PaneTree,
    panels: [Option<i64>; 3],
    zoom: Option<i64>,
    mark: Option<PaneRect>,
    gap: f64,
    bottom_ratio: f64,
    right_ratio: f64,
}
impl Layout {
    fn from(page: &Page) -> Self {
        let mut panels = page.panels;
        for (id, shown) in panels.iter_mut().zip(page.shown) {
            if !shown {
                *id = None
            }
        }
        panels[Slot::Scratch as usize] = page.floating;
        Self {
            tree: page.tree.clone(),
            panels,
            zoom: page.zoom.then_some(page.focus),
            mark: None,
            gap: page.gap,
            bottom_ratio: page.bottom_ratio,
            right_ratio: page.right_ratio.unwrap_or(RIGHT_DRAWER_RATIO),
        }
    }
    fn docked(&self, slot: Slot) -> bool {
        self.panels[slot as usize].is_some() && self.zoom.is_none()
    }
    fn tree_minimum(&self) -> (f64, f64) {
        (
            self.tree.root.minimum_extent(SplitAxis::Vertical, self.gap),
            self.tree
                .root
                .minimum_extent(SplitAxis::Horizontal, self.gap),
        )
    }
    fn minimum(&self) -> (f64, f64) {
        if self.zoom.is_some() {
            return (PaneFloor::WIDTH, PaneFloor::HEIGHT);
        }
        let (w, h) = self.tree_minimum();
        let beside = |slot, floor| {
            if self.docked(slot) {
                floor + self.gap
            } else {
                0.
            }
        };
        (
            w + beside(Slot::Right, PaneFloor::WIDTH),
            h + beside(Slot::Bottom, PaneFloor::HEIGHT),
        )
    }
    fn bottom_height(&self, h: f64) -> f64 {
        let room = h - self.gap - self.tree_minimum().1;
        (h * self.bottom_ratio).min(room).max(PaneFloor::HEIGHT)
    }
    fn right_width(&self, w: f64) -> f64 {
        let room = w - self.gap - self.tree_minimum().0;
        (w * self.right_ratio).min(room).max(PaneFloor::WIDTH)
    }
    fn canvas(&self, w: f64, h: f64) -> PaneRect {
        let (min_w, min_h) = self.minimum();
        let (w, h) = (w.max(min_w), h.max(min_h));
        let right = if self.docked(Slot::Right) {
            self.right_width(w) + self.gap
        } else {
            0.
        };
        let bottom = if self.docked(Slot::Bottom) {
            self.bottom_height(h) + self.gap
        } else {
            0.
        };
        PaneRect::new(0., 0., w - right, h - bottom)
    }
    fn handle(&self, w: f64, h: f64) -> Option<PaneRect> {
        self.docked(Slot::Bottom).then(|| {
            let canvas = self.canvas(w, h);
            PaneRect::new(0., canvas.max_y(), canvas.width, self.gap)
        })
    }
    fn right_handle(&self, w: f64, h: f64) -> Option<PaneRect> {
        self.docked(Slot::Right).then(|| {
            let canvas = self.canvas(w, h);
            PaneRect::new(canvas.max_x(), 0., self.gap, h)
        })
    }
    fn scratch(&self, w: f64, h: f64) -> PaneRect {
        let size = PaneSize {
            width: w,
            height: h,
        };
        float_card(size, PANE_FLOAT_SHARE)
    }
    fn position(&self, id: i64, w: f64, h: f64) -> Option<PaneRect> {
        if self.zoom == Some(id) {
            return Some(PaneRect::new(0., 0., w, h));
        }
        let canvas = self.canvas(w, h);
        let [bottom, right, scratch] = self.panels;
        if bottom == Some(id) {
            let y = canvas.max_y() + self.gap;
            return Some(PaneRect::new(0., y, canvas.width, h.max(y) - y));
        }
        if right == Some(id) {
            let x = canvas.max_x() + self.gap;
            return Some(PaneRect::new(x, 0., w.max(x) - x, h));
        }
        if scratch == Some(id) {
            return Some(self.scratch(w, h));
        }
        let frames = self.tree.root.frames(canvas, self.gap)?;
        frames
            .get(&id)
            .copied()
            .or_else(|| self.tree.divider_band(id, &frames).map(|d| d.band))
    }
}

/// A float's card in a tab of `size`, centered at `share` of its width and height, as the Mac's `SurfaceFloatOverlay`
/// sizes one, and never under a pane's floor while the tab has room for one.
pub fn float_card(size: PaneSize, share: (f64, f64)) -> PaneRect {
    let fit = |extent: f64, share: f64, floor: f64| (extent * share).max(floor.min(extent));
    let width = fit(size.width, share.0, PaneFloor::WIDTH);
    let height = fit(size.height, share.1, PaneFloor::HEIGHT);
    PaneRect::new(
        (size.width - width) / 2.,
        (size.height - height) / 2.,
        width,
        height,
    )
}

pub fn canvas(page: &Page, size: PaneSize) -> PaneRect {
    Layout::from(page).canvas(size.width, size.height)
}

/// Where pane `id` sits in a tab of `size`, or None when it is not shown.
pub fn frame(page: &Page, id: i64, size: PaneSize) -> Option<PaneRect> {
    Layout::from(page).position(id, size.width, size.height)
}

/// True when a press at `x`, `y` in a tab of `size` lands beside the open Scratch, which hides it.
pub fn dismisses_scratch(page: &Page, x: f64, y: f64, size: PaneSize) -> bool {
    let layout = Layout::from(page);
    let open = layout.panels[Slot::Scratch as usize].is_some() && layout.zoom.is_none();
    let card = layout.scratch(size.width, size.height);
    let inside = x >= card.x && x <= card.max_x() && y >= card.y && y <= card.max_y();
    open && !inside
}

pub struct SplitView {
    pub root: gtk4::Overlay,
    pub panes: HashMap<i64, PaneView>,
    dividers: HashMap<i64, gtk4::Box>,
    drawer_handle: gtk4::Box,
    right_handle: gtk4::Box,
    layout: Rc<RefCell<Layout>>,
    mark: gtk4::Label,
}
impl SplitView {
    pub fn new(ui: &Rc<Window>, page: &Page) -> Self {
        let root = gtk4::Overlay::new();
        root.set_child(Some(&gtk4::Box::new(gtk4::Orientation::Vertical, 0)));
        let layout = Rc::new(RefCell::new(Layout::from(page)));
        let positions = layout.clone();
        let sized = std::cell::Cell::new((0, 0));
        let resized = Rc::downgrade(ui);
        root.connect_get_child_position(move |root, child| {
            if sized.replace((root.width(), root.height())) != (root.width(), root.height())
                && let Some(ui) = resized.upgrade()
            {
                gtk4::glib::idle_add_local_once(move || ui.size_unshown_now());
            }
            let name = child.widget_name();
            let layout = positions.borrow();
            let r = if name == MARK {
                layout.mark?
            } else if name == DRAWER_HANDLE {
                layout.handle(root.width() as f64, root.height() as f64)?
            } else if name == RIGHT_HANDLE {
                layout.right_handle(root.width() as f64, root.height() as f64)?
            } else {
                layout.position(
                    name.parse().ok()?,
                    root.width() as f64,
                    root.height() as f64,
                )?
            };
            Some(gdk::Rectangle::new(
                r.x.round() as i32,
                r.y.round() as i32,
                r.width.round() as i32,
                r.height.round() as i32,
            ))
        });
        dnd::canvas_target(ui, &root);
        let mark = gtk4::Label::new(None);
        mark.set_widget_name(MARK);
        mark.add_css_class("drop");
        mark.set_can_target(false);
        mark.set_visible(false);
        root.add_overlay(&mark);
        let drawer_handle = handle(false, DRAWER_HANDLE, {
            let weak = Rc::downgrade(ui);
            move |delta| {
                if let Some(ui) = weak.upgrade() {
                    ui.resize_bottom(delta)
                }
            }
        });
        root.add_overlay(&drawer_handle);
        let right_handle = handle(true, RIGHT_HANDLE, {
            let weak = Rc::downgrade(ui);
            move |delta| {
                if let Some(ui) = weak.upgrade() {
                    ui.resize_right(delta)
                }
            }
        });
        root.add_overlay(&right_handle);
        let outside = gtk4::GestureClick::new();
        outside.set_propagation_phase(gtk4::PropagationPhase::Capture);
        let weak = Rc::downgrade(ui);
        outside.connect_pressed(move |gesture, _, x, y| {
            if let Some(ui) = weak.upgrade()
                && ui.dismiss_scratch(x, y)
            {
                gesture.set_state(gtk4::EventSequenceState::Claimed);
            }
        });
        root.add_controller(outside);
        Self {
            root,
            panes: HashMap::new(),
            dividers: HashMap::new(),
            drawer_handle,
            right_handle,
            layout,
            mark,
        }
    }
    pub fn size(&self) -> PaneSize {
        PaneSize {
            width: self.root.width() as f64,
            height: self.root.height() as f64,
        }
    }
    pub fn mark(&self, hover: Option<&Hover>) {
        self.layout.borrow_mut().mark = hover.map(|hover| hover.rect);
        self.mark.set_visible(hover.is_some());
        if let Some(hover) = hover {
            self.mark.set_label(hover.label);
            for (class, on) in [
                ("line", hover.shape == Shape::Line),
                ("refused", hover.refused),
            ] {
                if on {
                    self.mark.add_css_class(class)
                } else {
                    self.mark.remove_css_class(class)
                }
            }
            self.root.queue_allocate()
        }
    }
    pub fn marked(&self) -> Option<PaneRect> {
        let mark = &self.mark;
        let bounds = mark
            .compute_bounds(&self.root)
            .filter(|_| mark.is_mapped())?;
        Some(PaneRect::new(
            bounds.x().into(),
            bounds.y().into(),
            bounds.width().into(),
            bounds.height().into(),
        ))
    }
    pub fn release(&mut self, id: i64) -> Option<PaneView> {
        let view = self.panes.remove(&id)?;
        self.root.remove_overlay(&view.card);
        Some(view)
    }
    pub fn adopt(&mut self, view: PaneView) {
        self.root.add_overlay(&view.card);
        self.panes.insert(view.id, view);
    }
    pub fn canvas(&self) -> PaneRect {
        self.layout
            .borrow()
            .canvas(self.root.width() as f64, self.root.height() as f64)
    }
    fn arrange(&self, page: &Page) {
        let mark = self.layout.borrow().mark;
        self.layout.replace(Layout {
            mark,
            ..Layout::from(page)
        });
    }
    pub fn resize(&self, page: &Page) {
        self.arrange(page);
        self.root.queue_allocate();
    }
    pub fn update(
        &mut self,
        ui: &Rc<Window>,
        page: &Page,
        headers: bool,
        workspace: &str,
    ) -> Result<(), String> {
        self.arrange(page);
        let (w, h) = self.layout.borrow().minimum();
        self.root.set_size_request(w as i32, h as i32);
        self.panes.retain(|id, view| {
            let keep = page.terminals.contains_key(id);
            if !keep {
                self.root.remove_overlay(&view.card)
            }
            keep
        });
        for &id in page.terminals.keys() {
            let view = match self.panes.entry(id) {
                std::collections::hash_map::Entry::Occupied(e) => e.into_mut(),
                std::collections::hash_map::Entry::Vacant(e) => {
                    let view = PaneView::new(ui, page, id)?;
                    self.root.add_overlay(&view.card);
                    e.insert(view)
                }
            };
            view.update(page, headers, workspace);
        }
        let mut splits = vec![];
        collect(&page.tree.root, &mut splits);
        self.dividers.retain(|id, handle| {
            let keep = splits.iter().any(|(key, _)| key == id);
            if !keep {
                self.root.remove_overlay(handle)
            }
            keep
        });
        for (id, axis) in splits {
            self.dividers
                .entry(id)
                .or_insert_with(|| {
                    let handle = divider(ui, id, axis);
                    self.root.add_overlay(&handle);
                    handle
                })
                .set_visible(!page.zoom);
        }
        self.drawer_handle
            .set_visible(self.layout.borrow().docked(Slot::Bottom));
        self.right_handle
            .set_visible(self.layout.borrow().docked(Slot::Right));
        if let Some(id) = page.floating {
            self.panes[&id]
                .card
                .insert_before(&self.root, None::<&gtk4::Widget>);
        }
        self.mark.insert_before(&self.root, None::<&gtk4::Widget>);
        self.root.queue_allocate();
        Ok(())
    }
}
fn collect(node: &PaneNode, items: &mut Vec<(i64, SplitAxis)>) {
    if let PaneNode::Split { id, axis, a, b, .. } = node {
        items.push((*id, *axis));
        collect(a, items);
        collect(b, items)
    }
}
fn divider(ui: &Rc<Window>, id: i64, axis: SplitAxis) -> gtk4::Box {
    let weak = Rc::downgrade(ui);
    handle(axis == SplitAxis::Vertical, &id.to_string(), move |delta| {
        if let Some(ui) = weak.upgrade() {
            ui.resize(id, delta)
        }
    })
}
fn handle(along_x: bool, name: &str, moved: impl Fn(f64) + 'static) -> gtk4::Box {
    let handle = gtk4::Box::new(gtk4::Orientation::Vertical, 0);
    handle.set_widget_name(name);
    handle.add_css_class("divider");
    handle.set_cursor_from_name(Some(if along_x { "col-resize" } else { "row-resize" }));
    let drag = gtk4::GestureDrag::new();
    let coordinate = move |drag: &gtk4::GestureDrag| {
        let (x, y) = drag.current_event()?.position()?;
        Some(if along_x { x } else { y })
    };
    let previous = Rc::new(Cell::new(None));
    let start = previous.clone();
    drag.connect_drag_begin(move |drag, _, _| start.set(coordinate(drag)));
    drag.connect_drag_update(move |drag, _, _| {
        if let Some(now) = coordinate(drag)
            && let Some(last) = previous.replace(Some(now))
        {
            moved(now - last)
        }
    });
    handle.add_controller(drag);
    handle
}
