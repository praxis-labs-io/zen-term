use super::{
    dnd::{self, Hover, Shape},
    pane_view::PaneView,
    state::{GAP, Page},
    window::Window,
};
use gtk4::{gdk, prelude::*};
use std::{
    cell::{Cell, RefCell},
    collections::HashMap,
    rc::Rc,
};
use zenterm_core::panes::{PaneFloor, PaneNode, PaneRect, PaneSize, PaneTree, SplitAxis};

const MARK: &str = "mark";

struct Layout {
    tree: PaneTree,
    panels: [Option<i64>; 3],
    zoom: Option<i64>,
    mark: Option<PaneRect>,
}
impl Layout {
    fn from(page: &Page) -> Self {
        let mut panels = page.panels;
        for (id, shown) in panels.iter_mut().zip(page.shown) {
            if !shown {
                *id = None
            }
        }
        Self {
            tree: page.tree.clone(),
            panels,
            zoom: page.zoom.then_some(page.focus),
            mark: None,
        }
    }
    fn minimum(&self) -> (f64, f64) {
        if self.zoom.is_some() {
            return (PaneFloor::WIDTH, PaneFloor::HEIGHT);
        }
        (
            self.tree.root.minimum_extent(SplitAxis::Vertical, GAP)
                + self.panels[..2].iter().flatten().count() as f64 * (PaneFloor::WIDTH + GAP),
            self.tree.root.minimum_extent(SplitAxis::Horizontal, GAP),
        )
    }
    fn canvas(&self, w: f64, h: f64) -> PaneRect {
        let (min_w, min_h) = self.minimum();
        let inset = |i: usize| {
            if self.panels[i].is_some() && self.zoom.is_none() {
                PaneFloor::WIDTH + GAP
            } else {
                0.
            }
        };
        PaneRect::new(
            inset(0),
            0.,
            w.max(min_w) - inset(0) - inset(1),
            h.max(min_h),
        )
    }
    fn position(&self, id: i64, w: f64, h: f64) -> Option<PaneRect> {
        if self.zoom == Some(id) {
            return Some(PaneRect::new(0., 0., w, h));
        }
        let canvas = self.canvas(w, h);
        let [left, right, scratch] = self.panels;
        if left == Some(id) {
            return Some(PaneRect::new(0., 0., PaneFloor::WIDTH, h));
        }
        if right == Some(id) {
            return Some(PaneRect::new(canvas.max_x() + GAP, 0., PaneFloor::WIDTH, h));
        }
        if scratch == Some(id) {
            let width = (w * 0.68).max(PaneFloor::WIDTH);
            let height = (h * 0.65).max(PaneFloor::HEIGHT);
            return Some(PaneRect::new(
                (w - width) / 2.,
                (h - height) / 2.,
                width,
                height,
            ));
        }
        let frames = self.tree.root.frames(canvas, GAP)?;
        frames
            .get(&id)
            .copied()
            .or_else(|| self.tree.divider_band(id, &frames).map(|d| d.band))
    }
}

pub fn canvas(page: &Page, size: PaneSize) -> PaneRect {
    Layout::from(page).canvas(size.width, size.height)
}

pub struct SplitView {
    pub root: gtk4::Overlay,
    pub panes: HashMap<i64, PaneView>,
    dividers: HashMap<i64, gtk4::Box>,
    layout: Rc<RefCell<Layout>>,
    mark: gtk4::Label,
}
impl SplitView {
    pub fn new(ui: &Rc<Window>, page: &Page) -> Self {
        let root = gtk4::Overlay::new();
        root.set_child(Some(&gtk4::Box::new(gtk4::Orientation::Vertical, 0)));
        let layout = Rc::new(RefCell::new(Layout::from(page)));
        let positions = layout.clone();
        root.connect_get_child_position(move |root, child| {
            let name = child.widget_name();
            let layout = positions.borrow();
            let r = if name == MARK {
                layout.mark?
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
        Self {
            root,
            panes: HashMap::new(),
            dividers: HashMap::new(),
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
    pub fn update(&mut self, ui: &Rc<Window>, page: &Page, headers: bool) -> Result<(), String> {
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
            view.update(page, headers);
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
        if let Some(id) = page.panels[2] {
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
    let handle = gtk4::Box::new(gtk4::Orientation::Vertical, 0);
    handle.set_widget_name(&id.to_string());
    handle.add_css_class("divider");
    let vertical = axis == SplitAxis::Vertical;
    handle.set_cursor_from_name(Some(if vertical { "col-resize" } else { "row-resize" }));
    let drag = gtk4::GestureDrag::new();
    let coordinate = move |drag: &gtk4::GestureDrag| {
        let (x, y) = drag.current_event()?.position()?;
        Some(if vertical { x } else { y })
    };
    let previous = Rc::new(Cell::new(None));
    let start = previous.clone();
    drag.connect_drag_begin(move |drag, _, _| start.set(coordinate(drag)));
    let weak = Rc::downgrade(ui);
    drag.connect_drag_update(move |drag, _, _| {
        if let Some(now) = coordinate(drag)
            && let Some(last) = previous.replace(Some(now))
            && let Some(ui) = weak.upgrade()
        {
            ui.resize(id, now - last)
        }
    });
    handle.add_controller(drag);
    handle
}
