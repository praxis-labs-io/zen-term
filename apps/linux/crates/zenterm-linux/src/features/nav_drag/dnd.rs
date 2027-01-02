// What a dragged pane or tab lands on, how its drop rearranges the layout, and the GTK sources and targets for both.

use crate::chrome::{
    state::{Effect, Page, Shell, Slot},
    window::Window,
};
use crate::features::{machines::offline_gate::OfflineAction, panes::split_view};
use gtk4::{gdk, glib, prelude::*};
use std::rc::Rc;
use zenterm_core::panes::{Direction, PaneDrop, PanePoint, PaneRect, PaneSize, PaneSlot};

pub const REACH: f64 = 20.;
pub const BAR: f64 = 10.;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Payload {
    Pane(i64),
    Tab(i64),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Target {
    Slot(PaneSlot),
    Drawer(Slot),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Shape {
    Area,
    Line,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Hover {
    pub target: Target,
    pub rect: PaneRect,
    pub shape: Shape,
    pub refused: bool,
    pub label: &'static str,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum BarDrop {
    Reorder { tab: i64, gap: usize },
    Send { pane: i64, tab: i64 },
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Chip {
    pub tab: i64,
    pub start: f64,
    pub end: f64,
}

fn edge(canvas: PaneRect, side: Direction, gap: f64) -> PaneRect {
    let (x, y) = (canvas.min_x(), canvas.min_y());
    match side {
        Direction::Left => PaneRect::new(x, y, gap, canvas.height),
        Direction::Right => PaneRect::new(canvas.max_x() - gap, y, gap, canvas.height),
        Direction::Up => PaneRect::new(x, y, canvas.width, gap),
        Direction::Down => PaneRect::new(x, canvas.max_y() - gap, canvas.width, gap),
    }
}

fn reorder_delta(from: usize, gap: usize) -> i64 {
    (if gap > from { gap - 1 } else { gap }) as i64 - from as i64
}

pub fn bar_drop(payload: Payload, chips: &[Chip], active: i64, x: f64) -> Option<BarDrop> {
    match payload {
        Payload::Tab(tab) => {
            let from = chips.iter().position(|chip| chip.tab == tab)?;
            let gap = chips
                .iter()
                .filter(|chip| x > (chip.start + chip.end) / 2.)
                .count();
            (reorder_delta(from, gap) != 0).then_some(BarDrop::Reorder { tab, gap })
        }
        Payload::Pane(pane) => chips
            .iter()
            .find(|chip| chip.tab != active && (chip.start..chip.end).contains(&x))
            .map(|chip| BarDrop::Send {
                pane,
                tab: chip.tab,
            }),
    }
}

impl Page {
    pub fn draggable(&self, pane: i64) -> bool {
        !self.zoom && self.visible(pane) && !self.in_float_slot(pane)
    }

    pub fn hover(
        &self,
        pane: i64,
        point: PanePoint,
        size: PaneSize,
        canvas: PaneRect,
    ) -> Option<Hover> {
        if !self.draggable(pane) {
            return None;
        }
        let tiled = self.tree.contains(pane);
        let (w, h) = (size.width, size.height);
        for (slot, rect) in [
            (Slot::Bottom, PaneRect::new(0., h - BAR, w, BAR)),
            (Slot::Right, PaneRect::new(w - BAR, 0., BAR, h)),
        ] {
            if rect.contains(point) {
                let held = self.panels[slot as usize];
                if held == Some(pane) {
                    return None;
                }
                let refused = tiled && held.is_none() && self.tree.closing(pane).is_none();
                return Some(Hover {
                    target: Target::Drawer(slot),
                    rect,
                    shape: Shape::Area,
                    refused,
                    label: match (refused, held) {
                        (true, _) => "No Room",
                        (false, Some(_)) => "Swap",
                        (false, None) => "",
                    },
                });
            }
        }
        let gap = self.gap;
        let frames = self.tree.root.frames(canvas, gap)?;
        let slot = self
            .tree
            .slot(point, tiled.then_some(pane), false, &frames, canvas, REACH)?;
        let landing = self.tree.drop(pane, slot, canvas, gap)?;
        let (rect, shape) = match (slot, landing) {
            (PaneSlot::Divider { split }, _) => {
                (self.tree.divider_band(split, &frames)?.band, Shape::Line)
            }
            (PaneSlot::RootEdge { side }, _) => (edge(canvas, side, gap), Shape::Line),
            (PaneSlot::Swap { with }, _) => (frames[&with], Shape::Area),
            (_, PaneDrop::Lands { frame }) => (frame, Shape::Area),
            (PaneSlot::Edge { pane, .. }, PaneDrop::Refused) => (frames[&pane], Shape::Area),
            (PaneSlot::RootEnd, PaneDrop::Refused) => return None,
        };
        let refused = landing == PaneDrop::Refused;
        Some(Hover {
            target: Target::Slot(slot),
            rect,
            shape,
            refused,
            label: match (refused, slot) {
                (true, _) => "No Room",
                (false, PaneSlot::Swap { .. }) => "Swap",
                _ => "",
            },
        })
    }
}

impl Shell {
    pub fn land(&mut self, pane: i64, target: Target, canvas: PaneRect) -> bool {
        let ids = &mut self.ids;
        let space = &mut self.spaces[self.selected];
        let tab = space.active();
        let page = space.pages.get_mut(&tab).unwrap();
        if !page.draggable(pane) {
            return false;
        }
        let from = page.slot(pane);
        match target {
            Target::Slot(slot) => {
                let lands = matches!(
                    page.tree.drop(pane, slot, canvas, page.gap),
                    Some(PaneDrop::Lands { .. })
                );
                let Some(tree) = page
                    .tree
                    .placing(pane, slot, &mut || ids.next())
                    .filter(|_| lands)
                else {
                    return false;
                };
                page.tree = tree;
                if let Some(from) = from {
                    page.panels[from as usize] = None;
                    page.shown[from as usize] = false;
                }
            }
            Target::Drawer(to) => {
                let to = to as usize;
                let held = page.panels[to];
                if held == Some(pane) {
                    return false;
                }
                if let Some(from) = from {
                    let from = from as usize;
                    page.panels.swap(from, to);
                    page.shown[from] = page.shown[to] && held.is_some();
                } else {
                    let tree = match held {
                        Some(other) => {
                            let beside = PaneSlot::Edge {
                                pane,
                                side: Direction::Right,
                            };
                            page.tree
                                .placing(other, beside, &mut || ids.next())
                                .and_then(|tree| tree.closing(pane))
                        }
                        None => page.tree.closing(pane),
                    };
                    let Some(tree) = tree else {
                        return false;
                    };
                    page.tree = tree;
                    page.panels[to] = Some(pane);
                }
                page.shown[to] = true;
            }
        }
        page.focus(pane);
        true
    }

    pub fn send(&mut self, pane: i64, to: i64, canvas: PaneRect) -> bool {
        let ids = &mut self.ids;
        let space = &mut self.spaces[self.selected];
        let from = space.active();
        let Some(target) = space.pages.get(&to).filter(|_| to != from) else {
            return false;
        };
        let end = PaneSlot::RootEnd;
        let lands = matches!(
            target.tree.drop(pane, end, canvas, target.gap),
            Some(PaneDrop::Lands { .. })
        );
        let Some(placed) = target
            .tree
            .placing(pane, end, &mut || ids.next())
            .filter(|_| lands)
        else {
            return false;
        };
        let source = space.pages.get_mut(&from).unwrap();
        let alone = source.tree.contains(pane) && source.tree.closing(pane).is_none();
        if !source.draggable(pane) || (alone && source.terminals.len() > 1) {
            return false;
        }
        let emptied = if let Some(slot) = source.slot(pane) {
            source.panels[slot as usize] = None;
            source.shown[slot as usize] = false;
            false
        } else if let Some(tree) = source.tree.closing(pane) {
            source.tree = tree;
            false
        } else {
            true
        };
        let terminal = source.terminals.remove(&pane).unwrap();
        source.focus = source.tree.focused_leaf;
        if emptied {
            space.pages.remove(&from);
            space.tabs.close(from);
        }
        let target = space.pages.get_mut(&to).unwrap();
        target.tree = placed;
        target.terminals.insert(pane, terminal);
        target.zoom = false;
        target.focus(pane);
        space.tabs.select(to);
        true
    }

    pub fn reorder(&mut self, tab: i64, gap: usize) -> bool {
        let tabs = &mut self.spaces[self.selected].tabs;
        let Some(from) = tabs.order().iter().position(|&id| id == tab) else {
            return false;
        };
        tabs.move_by(tab, reorder_delta(from, gap))
    }
}

impl Window {
    fn pane_hover(&self, x: f64, y: f64) -> Option<Hover> {
        let Some(Payload::Pane(pane)) = self.drag.get() else {
            return None;
        };
        let shell = self.shell.borrow();
        let views = self.views.borrow();
        let view = views.get(&shell.space().active())?;
        shell
            .page()
            .hover(pane, PanePoint { x, y }, view.size(), view.canvas())
    }

    pub fn mark(&self, hover: Option<&Hover>) {
        let tab = self.shell.borrow().space().active();
        if let Some(view) = self.views.borrow().get(&tab) {
            view.mark(hover)
        }
    }

    pub fn hover(&self, x: f64, y: f64) -> Option<Hover> {
        let hover = self.pane_hover(x, y);
        self.mark(hover.as_ref());
        hover
    }

    pub fn drop_pane(self: &Rc<Self>, x: f64, y: f64) -> bool {
        if self.move_refused() {
            return false;
        }
        let hover = self.pane_hover(x, y).filter(|hover| !hover.refused);
        let landed = match (self.drag.get(), hover) {
            (Some(Payload::Pane(pane)), Some(hover)) => {
                let canvas = self.rect();
                self.shell.borrow_mut().land(pane, hover.target, canvas)
            }
            _ => false,
        };
        self.end_drag();
        if landed {
            self.refresh()
        }
        landed
    }

    fn chips(&self) -> Vec<(gtk4::Widget, Chip)> {
        let mut chips = vec![];
        let mut next = self.bar.first_child();
        while let Some(chip) = next {
            next = chip.next_sibling();
            if let Ok(tab) = chip.widget_name().parse()
                && let Some(bounds) = chip.compute_bounds(&self.bar)
            {
                let (start, width) = (f64::from(bounds.x()), f64::from(bounds.width()));
                let end = start + width;
                chips.push((chip, Chip { tab, start, end }))
            }
        }
        chips
    }

    pub fn bar_hover(&self, x: Option<f64>) -> Option<BarDrop> {
        let chips = self.chips();
        for (chip, _) in &chips {
            for class in ["drop", "insert-before", "insert-after"] {
                chip.remove_css_class(class)
            }
        }
        let places: Vec<_> = chips.iter().map(|(_, place)| *place).collect();
        let active = self.shell.borrow().space().active();
        let drop = bar_drop(self.drag.get()?, &places, active, x?)?;
        match drop {
            BarDrop::Reorder { gap, .. } => match chips.get(gap) {
                Some((chip, _)) => chip.add_css_class("insert-before"),
                None => chips.last()?.0.add_css_class("insert-after"),
            },
            BarDrop::Send { tab, .. } => chips
                .iter()
                .find(|(_, chip)| chip.tab == tab)?
                .0
                .add_css_class("drop"),
        }
        Some(drop)
    }

    pub fn send(self: &Rc<Self>, pane: i64, tab: i64) -> bool {
        let from = self.shell.borrow().space().active();
        let size = match self.views.borrow().get(&from) {
            Some(view) => view.size(),
            None => return false,
        };
        let canvas = match self.shell.borrow().space().pages.get(&tab) {
            Some(page) => split_view::canvas(page, size),
            None => return false,
        };
        if !self.shell.borrow_mut().send(pane, tab, canvas) {
            return false;
        }
        let mut views = self.views.borrow_mut();
        if let Some(moved) = views.get_mut(&from).and_then(|view| view.release(pane)) {
            self.view(&mut views, tab, self.shell.borrow().page())
                .adopt(moved)
        }
        true
    }

    pub fn bar_drop(self: &Rc<Self>, x: f64) -> bool {
        if self.move_refused() {
            return false;
        }
        let moved = match self.bar_hover(Some(x)) {
            Some(BarDrop::Reorder { tab, gap }) => self.shell.borrow_mut().reorder(tab, gap),
            Some(BarDrop::Send { pane, tab }) => self.send(pane, tab),
            None => false,
        };
        self.end_drag();
        if moved {
            self.refresh()
        }
        moved
    }

    // A drop onto an offline machine's workspace moves nothing, as the Mac's pane and tab drops refuse it.
    fn move_refused(self: &Rc<Self>) -> bool {
        let shell = self.shell.borrow();
        let refused = shell.offline_refusal(shell.selected, OfflineAction::Move);
        drop(shell);
        let Some(refusal) = refused else {
            return false;
        };
        self.end_drag();
        self.apply(Effect::Refused(refusal));
        true
    }

    pub fn end_drag(&self) {
        self.drag.set(None);
        for view in self.views.borrow().values() {
            view.mark(None)
        }
        self.bar_hover(None);
    }
}

fn action(accepted: bool) -> gdk::DragAction {
    if accepted {
        gdk::DragAction::MOVE
    } else {
        gdk::DragAction::empty()
    }
}

fn target() -> gtk4::DropTarget {
    gtk4::DropTarget::new(glib::Type::STRING, gdk::DragAction::MOVE)
}

pub fn source(ui: &Rc<Window>, handle: &impl IsA<gtk4::Widget>, payload: Payload) {
    let drag = gtk4::DragSource::new();
    drag.set_actions(gdk::DragAction::MOVE);
    let weak = Rc::downgrade(ui);
    drag.connect_prepare(move |_, _, _| {
        let ui = weak.upgrade()?;
        let allowed = match payload {
            Payload::Pane(pane) => ui.shell.borrow().page().draggable(pane),
            Payload::Tab(_) => true,
        };
        allowed.then(|| gdk::ContentProvider::for_value(&"zenterm".to_value()))
    });
    let weak = Rc::downgrade(ui);
    drag.connect_drag_begin(move |drag, _| {
        if let Some(ui) = weak.upgrade() {
            ui.drag.set(Some(payload))
        }
        if let Some(handle) = drag.widget() {
            drag.set_icon(Some(&gtk4::WidgetPaintable::new(Some(&handle))), 0, 0)
        }
    });
    let weak = Rc::downgrade(ui);
    drag.connect_drag_end(move |_, _, _| {
        if let Some(ui) = weak.upgrade() {
            ui.end_drag()
        }
    });
    let weak = Rc::downgrade(ui);
    drag.connect_drag_cancel(move |_, _, _| {
        if let Some(ui) = weak.upgrade() {
            ui.end_drag()
        }
        false
    });
    handle.add_controller(drag);
}

pub fn canvas_target(ui: &Rc<Window>, canvas: &gtk4::Overlay) {
    let target = target();
    let weak = Rc::downgrade(ui);
    target.connect_accept(move |_, _| {
        let drag = weak.upgrade().and_then(|ui| ui.drag.get());
        matches!(drag, Some(Payload::Pane(_)))
    });
    let weak = Rc::downgrade(ui);
    target.connect_motion(move |_, x, y| {
        let hover = weak.upgrade().and_then(|ui| ui.hover(x, y));
        action(hover.is_some_and(|hover| !hover.refused))
    });
    let weak = Rc::downgrade(ui);
    target.connect_leave(move |_| {
        if let Some(ui) = weak.upgrade() {
            ui.mark(None)
        }
    });
    let weak = Rc::downgrade(ui);
    target.connect_drop(move |_, _, x, y| weak.upgrade().is_some_and(|ui| ui.drop_pane(x, y)));
    canvas.add_controller(target);
}

pub fn bar_target(ui: &Rc<Window>, bar: &gtk4::Box) {
    let target = target();
    let weak = Rc::downgrade(ui);
    target.connect_accept(move |_, _| weak.upgrade().is_some_and(|ui| ui.drag.get().is_some()));
    let weak = Rc::downgrade(ui);
    target.connect_motion(move |_, x, _| {
        let drop = weak.upgrade().and_then(|ui| ui.bar_hover(Some(x)));
        action(drop.is_some())
    });
    let weak = Rc::downgrade(ui);
    target.connect_leave(move |_| {
        if let Some(ui) = weak.upgrade() {
            ui.bar_hover(None);
        }
    });
    let weak = Rc::downgrade(ui);
    target.connect_drop(move |_, _, x, _| weak.upgrade().is_some_and(|ui| ui.bar_drop(x)));
    bar.add_controller(target);
}
