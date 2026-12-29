use super::document::{Axis, Drawers, Float, Pane, Recipe, Tab, Terminal};
use std::collections::{HashMap, HashSet};
use uuid::Uuid;

#[derive(Debug, Clone, PartialEq, Eq, Hash)]
enum PaneIdentity {
    Terminal(String),
    Page(i64),
    Unserved { cwd: Option<String>, index: usize },
}

impl PaneIdentity {
    fn is_served(&self) -> bool {
        !matches!(self, Self::Unserved { .. })
    }
}

fn identified<'a>(terminals: &[&'a Terminal]) -> Vec<(PaneIdentity, &'a Terminal)> {
    let mut unserved: HashMap<Option<&str>, usize> = HashMap::new();
    terminals
        .iter()
        .map(|&terminal| {
            if let Some(ref addr) = terminal.terminal {
                return (PaneIdentity::Terminal(addr.clone()), terminal);
            }
            if let Some(token) = terminal.page.as_ref().and_then(|p| p.token) {
                return (PaneIdentity::Page(token), terminal);
            }
            let entry = unserved.entry(terminal.cwd.as_deref()).or_insert(0);
            let index = *entry;
            *entry += 1;
            (
                PaneIdentity::Unserved {
                    cwd: terminal.cwd.clone(),
                    index,
                },
                terminal,
            )
        })
        .collect()
}

fn by_id<'a>(terminals: &[&'a Terminal]) -> HashMap<PaneIdentity, &'a Terminal> {
    let mut map = HashMap::new();
    for (id, terminal) in identified(terminals) {
        map.entry(id).or_insert(terminal);
    }
    map
}

fn served(terminals: &[&Terminal]) -> HashSet<PaneIdentity> {
    identified(terminals)
        .into_iter()
        .filter_map(|(id, _)| id.is_served().then_some(id))
        .collect()
}

fn same_pane(one: &Pane, other: &Pane) -> bool {
    one.map_terminals(&mut |t| t.without_page_session_state())
        == other.map_terminals(&mut |t| t.without_page_session_state())
}

fn changed_terminal(base: Option<&Terminal>, mine: &Terminal, stored: &Terminal) -> Terminal {
    if base.map(Terminal::without_page_session_state).as_ref()
        == Some(&mine.without_page_session_state())
    {
        stored.clone()
    } else {
        mine.clone()
    }
}

fn changed_opt_terminal(
    base: Option<&Terminal>,
    mine: Option<&Terminal>,
    stored: Option<&Terminal>,
) -> Option<Terminal> {
    if base.map(Terminal::without_page_session_state)
        == mine.map(Terminal::without_page_session_state)
    {
        stored.cloned()
    } else {
        mine.cloned()
    }
}

fn changed_opt_val<T: PartialEq + Clone>(
    base: Option<&T>,
    mine: Option<&T>,
    stored: Option<&T>,
) -> Option<T> {
    if base == mine {
        stored.cloned()
    } else {
        mine.cloned()
    }
}

fn outside_tree(tab: &Tab) -> Vec<&Terminal> {
    [
        tab.drawers.bottom.as_ref(),
        tab.drawers.right.as_ref(),
        tab.scratch.as_ref(),
    ]
    .into_iter()
    .flatten()
    .collect()
}

fn moved_out_of_scratch(base: Option<&Tab>, sides: &[&Tab]) -> HashSet<PaneIdentity> {
    let Some(scratch) = base
        .and_then(|t| t.scratch.as_ref())
        .filter(|t| t.page.is_none())
    else {
        return HashSet::new();
    };
    let mut elsewhere_terms = Vec::new();
    for side in sides {
        elsewhere_terms.extend(side.panes.terminals());
        if let Some(ref b) = side.drawers.bottom {
            elsewhere_terms.push(b);
        }
        if let Some(ref r) = side.drawers.right {
            elsewhere_terms.push(r);
        }
        for fl in &side.floats {
            elsewhere_terms.push(&fl.pane);
        }
    }
    let scratch_ids = served(&[scratch]);
    let elsewhere_ids = served(&elsewhere_terms);
    scratch_ids.intersection(&elsewhere_ids).cloned().collect()
}

fn left_outside_tree(base: Option<&Tab>, mine: &Tab, stored: &Tab) -> Option<Terminal> {
    let mine_ids = served(&mine.terminals());
    let stored_ids = served(&stored.terminals());
    let base_tree_ids = base
        .map(|b| served(&b.panes.terminals()))
        .unwrap_or_default();
    let open: HashSet<PaneIdentity> = mine_ids
        .intersection(&stored_ids)
        .filter(|id| base_tree_ids.contains(*id))
        .cloned()
        .collect();
    outside_tree(mine)
        .into_iter()
        .chain(outside_tree(stored))
        .find(|t| !served(&[*t]).is_disjoint(&open))
        .cloned()
}

fn keeping(
    panes: &Pane,
    keeps: &impl Fn(&PaneIdentity) -> bool,
    mapping: &impl Fn(&PaneIdentity, &Terminal) -> Terminal,
) -> Option<Pane> {
    let ids: Vec<PaneIdentity> = identified(&panes.terminals())
        .into_iter()
        .map(|(id, _)| id)
        .collect();
    let mut cursor = 0usize;
    fn walk(
        pane: &Pane,
        ids: &[PaneIdentity],
        cursor: &mut usize,
        keeps: &impl Fn(&PaneIdentity) -> bool,
        mapping: &impl Fn(&PaneIdentity, &Terminal) -> Terminal,
    ) -> Option<Pane> {
        match pane {
            Pane::Leaf(terminal) => {
                let id = &ids[*cursor];
                *cursor += 1;
                keeps(id).then(|| Pane::Leaf(Box::new(mapping(id, terminal))))
            }
            Pane::Split { axis, ratio, a, b } => {
                let a = walk(a, ids, cursor, keeps, mapping);
                let b = walk(b, ids, cursor, keeps, mapping);
                match (a, b) {
                    (Some(a), Some(b)) => Some(Pane::Split {
                        axis: *axis,
                        ratio: *ratio,
                        a: Box::new(a),
                        b: Box::new(b),
                    }),
                    (Some(side), None) | (None, Some(side)) => Some(side),
                    (None, None) => None,
                }
            }
        }
    }
    walk(panes, &ids, &mut cursor, keeps, mapping)
}

fn inserting(terminal: &Terminal, id: &PaneIdentity, panes: &Pane, as_in: &Pane) -> Pane {
    let open: HashSet<PaneIdentity> = identified(&panes.terminals())
        .into_iter()
        .map(|(pid, _)| pid)
        .collect();
    let mine_ids: Vec<PaneIdentity> = identified(&as_in.terminals())
        .into_iter()
        .map(|(pid, _)| pid)
        .collect();
    let mut cursor = 0usize;
    let mut place: Option<(Axis, f64, bool, HashSet<PaneIdentity>)> = None;

    fn find(
        pane: &Pane,
        target: &PaneIdentity,
        open: &HashSet<PaneIdentity>,
        mine_ids: &[PaneIdentity],
        cursor: &mut usize,
        place: &mut Option<(Axis, f64, bool, HashSet<PaneIdentity>)>,
    ) -> HashSet<PaneIdentity> {
        match pane {
            Pane::Leaf(_) => {
                let pid = mine_ids[*cursor].clone();
                *cursor += 1;
                let mut set = HashSet::new();
                set.insert(pid);
                set
            }
            Pane::Split { axis, ratio, a, b } => {
                let first = find(a, target, open, mine_ids, cursor, place);
                let second = find(b, target, open, mine_ids, cursor, place);
                let is_first = first.contains(target);
                let is_second = second.contains(target);
                let beside: HashSet<PaneIdentity> = (if is_first { &second } else { &first })
                    .intersection(open)
                    .cloned()
                    .collect();
                if place.is_none() && (is_first || is_second) && !beside.is_empty() {
                    *place = Some((*axis, *ratio, is_first, beside));
                }
                first.union(&second).cloned().collect()
            }
        }
    }

    find(as_in, id, &open, &mine_ids, &mut cursor, &mut place);
    let (axis, ratio, is_first, beside) = place.unwrap_or((Axis::Vertical, 0.5, false, open));

    let pane_ids: Vec<PaneIdentity> = identified(&panes.terminals())
        .into_iter()
        .map(|(pid, _)| pid)
        .collect();
    let mut rem_cursor = 0usize;

    struct InsertSpec<'a> {
        terminal: &'a Terminal,
        axis: Axis,
        ratio: f64,
        is_first: bool,
        beside: &'a HashSet<PaneIdentity>,
        pane_ids: &'a [PaneIdentity],
    }

    fn insert(pane: &Pane, spec: &InsertSpec<'_>, rem_cursor: &mut usize) -> Pane {
        let count = pane.terminals().len();
        let within: HashSet<&PaneIdentity> = spec.pane_ids[*rem_cursor..*rem_cursor + count]
            .iter()
            .collect();
        if !spec.beside.iter().all(|b| within.contains(b)) {
            *rem_cursor += count;
            return pane.clone();
        }
        if let Pane::Split { axis, ratio, a, b } = pane {
            let a_count = a.terminals().len();
            let first: HashSet<&PaneIdentity> = spec.pane_ids[*rem_cursor..*rem_cursor + a_count]
                .iter()
                .collect();
            if spec.beside.iter().all(|item| first.contains(item)) {
                return Pane::Split {
                    axis: *axis,
                    ratio: *ratio,
                    a: Box::new(insert(a, spec, rem_cursor)),
                    b: b.clone(),
                };
            }
            if spec.beside.iter().all(|item| !first.contains(item)) {
                let new_a = insert(a, spec, rem_cursor);
                let new_b = insert(b, spec, rem_cursor);
                return Pane::Split {
                    axis: *axis,
                    ratio: *ratio,
                    a: Box::new(new_a),
                    b: Box::new(new_b),
                };
            }
        }
        let added = Pane::Leaf(Box::new(spec.terminal.clone()));
        let (first_child, second_child) = if spec.is_first {
            (added, pane.clone())
        } else {
            (pane.clone(), added)
        };
        Pane::Split {
            axis: spec.axis,
            ratio: spec.ratio,
            a: Box::new(first_child),
            b: Box::new(second_child),
        }
    }

    let spec = InsertSpec {
        terminal,
        axis,
        ratio,
        is_first,
        beside: &beside,
        pane_ids: &pane_ids,
    };
    insert(panes, &spec, &mut rem_cursor)
}

fn merged_aligned_tree(base: &Pane, mine: &Pane, stored: &Pane) -> Option<Pane> {
    let order: Vec<PaneIdentity> = identified(&base.terminals())
        .into_iter()
        .map(|(id, _)| id)
        .collect();
    if !order.iter().all(PaneIdentity::is_served) {
        return None;
    }
    let unique: HashSet<&PaneIdentity> = order.iter().collect();
    if unique.len() != order.len() {
        return None;
    }
    let mine_order: Vec<PaneIdentity> = identified(&mine.terminals())
        .into_iter()
        .map(|(id, _)| id)
        .collect();
    let stored_order: Vec<PaneIdentity> = identified(&stored.terminals())
        .into_iter()
        .map(|(id, _)| id)
        .collect();
    if mine_order != order || stored_order != order {
        return None;
    }

    fn walk(base: &Pane, mine: &Pane, stored: &Pane) -> Option<Pane> {
        match (base, mine, stored) {
            (Pane::Leaf(orig), Pane::Leaf(local), Pane::Leaf(remote)) => Some(Pane::Leaf(
                Box::new(changed_terminal(Some(orig), local, remote)),
            )),
            (
                Pane::Split {
                    axis,
                    ratio: orig,
                    a,
                    b,
                },
                Pane::Split {
                    axis: local_axis,
                    ratio: local,
                    a: local_a,
                    b: local_b,
                },
                Pane::Split {
                    axis: remote_axis,
                    ratio: remote,
                    a: remote_a,
                    b: remote_b,
                },
            ) => {
                if axis != local_axis || axis != remote_axis {
                    return None;
                }
                let first = walk(a, local_a, remote_a)?;
                let second = walk(b, local_b, remote_b)?;
                let take_local =
                    Pane::is_same_ratio(*orig, *remote) && !Pane::is_same_ratio(*orig, *local);
                Some(Pane::Split {
                    axis: *axis,
                    ratio: if take_local { *local } else { *remote },
                    a: Box::new(first),
                    b: Box::new(second),
                })
            }
            _ => None,
        }
    }

    walk(base, mine, stored)
}

fn merged_panes(base: Option<&Pane>, mine: &Pane, stored: &Pane) -> Option<Pane> {
    if let Some(base) = base {
        if same_pane(base, mine) {
            return Some(stored.clone());
        }
        if same_pane(base, stored) {
            return Some(mine.clone());
        }
        if let Some(aligned) = merged_aligned_tree(base, mine, stored) {
            return Some(aligned);
        }
    }
    let base_terms = base.map(Pane::terminals).unwrap_or_default();
    let mine_terms = mine.terminals();
    let stored_terms = stored.terminals();
    let before = by_id(&base_terms);
    let here = by_id(&mine_terms);
    let there = by_id(&stored_terms);
    let mut merged = keeping(
        stored,
        &|id| !before.contains_key(id) || here.contains_key(id),
        &|id, terminal| match here.get(id) {
            Some(local) => changed_terminal(before.get(id).copied(), local, terminal),
            None => terminal.clone(),
        },
    );
    for (id, terminal) in identified(&mine_terms) {
        if !before.contains_key(&id) && !there.contains_key(&id) {
            merged = Some(match merged {
                Some(ref current) => inserting(terminal, &id, current, mine),
                None => Pane::Leaf(Box::new(terminal.clone())),
            });
        }
    }
    merged
}

fn merged_floats(base: &[Float], mine: &[Float], stored: &[Float]) -> Vec<Float> {
    let base_terms: Vec<&Terminal> = base.iter().map(|f| &f.pane).collect();
    let mine_terms: Vec<&Terminal> = mine.iter().map(|f| &f.pane).collect();
    let stored_terms: Vec<&Terminal> = stored.iter().map(|f| &f.pane).collect();
    let before = by_id(&base_terms);
    let here = by_id(&mine_terms);
    let there = by_id(&stored_terms);

    let mut result: Vec<Float> = identified(&stored_terms)
        .into_iter()
        .filter_map(|(id, terminal)| {
            let kept = match here.get(&id) {
                Some(local) => Some(changed_terminal(before.get(&id).copied(), local, terminal)),
                None => (!before.contains_key(&id)).then(|| terminal.clone()),
            };
            kept.map(|pane| Float { pane })
        })
        .collect();
    for (id, terminal) in identified(&mine_terms) {
        if !before.contains_key(&id) && !there.contains_key(&id) {
            result.push(Float {
                pane: terminal.clone(),
            });
        }
    }
    result
}

fn main_pane(tab: &Tab) -> Option<PaneIdentity> {
    let ids: Vec<PaneIdentity> = identified(&tab.panes.terminals())
        .into_iter()
        .map(|(id, _)| id)
        .collect();
    let index = tab.recipe.as_ref()?.main_pane?;
    usize::try_from(index)
        .ok()
        .and_then(|i| ids.get(i).cloned())
}

fn index_of(id: &PaneIdentity, panes: &Pane) -> Option<i64> {
    identified(&panes.terminals())
        .into_iter()
        .position(|(pid, _)| &pid == id)
        .map(|i| i as i64)
}

fn merged_recipe(base: Option<&Tab>, mine: &Tab, stored: &Tab, panes: &Pane) -> Option<Recipe> {
    let tab_idx = changed_opt_val(
        base.and_then(|b| b.recipe.as_ref()).map(|r| &r.tab),
        mine.recipe.as_ref().map(|r| &r.tab),
        stored.recipe.as_ref().map(|r| &r.tab),
    );
    let base_main = base.and_then(main_pane);
    let mine_main = main_pane(mine);
    let stored_main = main_pane(stored);
    let main = changed_opt_val(base_main.as_ref(), mine_main.as_ref(), stored_main.as_ref());
    tab_idx.map(|tab| Recipe {
        tab,
        main_pane: main.as_ref().and_then(|id| index_of(id, panes)),
    })
}

pub fn merged(base: Option<&Tab>, mine: &Tab, stored: &Tab) -> Option<Tab> {
    let base_served = base.map(|b| served(&b.terminals())).unwrap_or_default();
    let mine_served = served(&mine.terminals());
    let stored_served = served(&stored.terminals());
    let scratch_moved = moved_out_of_scratch(base, &[mine, stored]);
    let closed: HashSet<PaneIdentity> = base_served
        .into_iter()
        .filter(|id| !(mine_served.contains(id) && stored_served.contains(id)))
        .filter(|id| !scratch_moved.contains(id))
        .collect();

    let mut panes = merged_panes(base.map(|b| &b.panes), &mine.panes, &stored.panes)
        .and_then(|p| keeping(&p, &|id| !closed.contains(id), &|_, t| t.clone()))
        .or_else(|| left_outside_tree(base, mine, stored).map(|t| Pane::Leaf(Box::new(t))))?;

    let mut shown: HashSet<PaneIdentity> =
        served(&panes.terminals()).union(&closed).cloned().collect();
    let mut unshown = |terminal: Option<Terminal>| -> Option<Terminal> {
        let terminal = terminal?;
        let ids = served(&[&terminal]);
        if !shown.is_disjoint(&ids) {
            return None;
        }
        shown.extend(ids);
        Some(terminal)
    };

    let drawers = Drawers {
        bottom: unshown(changed_opt_terminal(
            base.and_then(|b| b.drawers.bottom.as_ref()),
            mine.drawers.bottom.as_ref(),
            stored.drawers.bottom.as_ref(),
        )),
        right: unshown(changed_opt_terminal(
            base.and_then(|b| b.drawers.right.as_ref()),
            mine.drawers.right.as_ref(),
            stored.drawers.right.as_ref(),
        )),
    };
    let scratch = unshown(changed_opt_terminal(
        base.and_then(|b| b.scratch.as_ref()),
        mine.scratch.as_ref(),
        stored.scratch.as_ref(),
    ));
    let floats: Vec<Float> = merged_floats(
        base.map(|b| b.floats.as_slice()).unwrap_or(&[]),
        &mine.floats,
        &stored.floats,
    )
    .into_iter()
    .filter(|fl| unshown(Some(fl.pane.clone())).is_some())
    .collect();

    for (id, terminal) in identified(&outside_tree(stored)) {
        if id.is_served() && shown.insert(id.clone()) {
            panes = inserting(terminal, &id, &panes, &stored.panes);
        }
    }

    let name = changed_opt_val(
        base.and_then(|b| b.name.as_ref()),
        mine.name.as_ref(),
        stored.name.as_ref(),
    );
    let recipe = merged_recipe(base, mine, stored, &panes);
    Some(Tab {
        key: stored.key,
        name,
        panes,
        drawers,
        scratch,
        floats,
        recipe,
    })
}

fn promote_auxiliary(
    bottom: &mut Option<Terminal>,
    right: &mut Option<Terminal>,
    scratch: &mut Option<Terminal>,
    floats: &mut Vec<Float>,
) -> Option<Pane> {
    if let Some(t) = bottom.take() {
        return Some(Pane::Leaf(Box::new(t)));
    }
    if let Some(t) = right.take() {
        return Some(Pane::Leaf(Box::new(t)));
    }
    if let Some(t) = scratch.take() {
        return Some(Pane::Leaf(Box::new(t)));
    }
    if !floats.is_empty() {
        let fl = floats.remove(0);
        return Some(Pane::Leaf(Box::new(fl.pane)));
    }
    None
}

// Preserves panes added to a tab removed on the other side, distinguishing a pane move/handback from a tab close.
pub fn added(base: &Tab, tab: &Tab, shown_elsewhere: &[&Tab], base_known: &[&Tab]) -> Option<Tab> {
    let mut before: HashSet<PaneIdentity> = identified(&base.panes.terminals())
        .into_iter()
        .map(|(id, _)| id)
        .collect();
    before.extend(served(&base.terminals()));
    let known: HashSet<PaneIdentity> = base_known
        .iter()
        .flat_map(|t| served(&t.terminals()))
        .collect();
    let elsewhere_terms: Vec<&Terminal> =
        shown_elsewhere.iter().flat_map(|t| t.terminals()).collect();
    let elsewhere: HashSet<PaneIdentity> = served(&elsewhere_terms)
        .into_iter()
        .filter(|id| match id {
            PaneIdentity::Page(_) => known.contains(id),
            _ => true,
        })
        .collect();

    let old: HashSet<PaneIdentity> = served(&base.terminals())
        .union(&elsewhere)
        .cloned()
        .collect();
    let is_new = |terminal: &Terminal| {
        let ids = served(&[terminal]);
        !ids.is_empty() && ids.is_disjoint(&old)
    };

    let mut bottom = tab.drawers.bottom.as_ref().filter(|t| is_new(t)).cloned();
    let mut right = tab.drawers.right.as_ref().filter(|t| is_new(t)).cloned();
    let mut scratch = tab.scratch.as_ref().filter(|t| is_new(t)).cloned();
    let mut floats: Vec<Float> = tab
        .floats
        .iter()
        .filter(|fl| is_new(&fl.pane))
        .cloned()
        .collect();

    let base_tree_served = served(&base.panes.terminals());
    let is_pane_move = !base_tree_served.is_empty() && base_tree_served.is_subset(&elsewhere);

    let panes = keeping(
        &tab.panes,
        &|id| !before.contains(id) && !elsewhere.contains(id),
        &|_, t| t.clone(),
    )
    .or_else(|| {
        if is_pane_move {
            promote_auxiliary(&mut bottom, &mut right, &mut scratch, &mut floats)
        } else {
            None
        }
    })?;

    let main = main_pane(tab);
    let recipe = tab.recipe.as_ref().map(|r| Recipe {
        tab: r.tab,
        main_pane: main.as_ref().and_then(|id| index_of(id, &panes)),
    });

    Some(Tab {
        key: tab.key,
        name: tab.name.clone(),
        panes,
        drawers: Drawers { bottom, right },
        scratch,
        floats,
        recipe,
    })
}

pub fn holding_once(tabs: &[Tab], stored: &[&Tab], base: &[&Tab]) -> Vec<Option<Tab>> {
    let mut places: HashMap<PaneIdentity, usize> = HashMap::new();
    for tab in tabs {
        for id in served(&tab.terminals()) {
            *places.entry(id).or_insert(0) += 1;
        }
    }
    let known: HashSet<PaneIdentity> = base.iter().flat_map(|t| served(&t.terminals())).collect();
    let repeated: HashSet<PaneIdentity> = places
        .into_iter()
        .filter(|(_, count)| *count > 1)
        .map(|(id, _)| id)
        .filter(|id| match id {
            PaneIdentity::Page(_) => known.contains(id),
            _ => true,
        })
        .collect();
    if repeated.is_empty() {
        return tabs.iter().cloned().map(Some).collect();
    }

    let mut home: HashMap<PaneIdentity, Uuid> = HashMap::new();
    for tab in stored {
        for id in served(&tab.terminals()) {
            if repeated.contains(&id) {
                home.entry(id).or_insert(tab.key);
            }
        }
    }
    let mut held: HashSet<PaneIdentity> = HashSet::new();
    tabs.iter()
        .map(|tab| {
            let tab_served = served(&tab.terminals());
            let strays: HashSet<PaneIdentity> = tab_served
                .intersection(&repeated)
                .filter(|id| match home.get(*id) {
                    Some(&home_key) => home_key != tab.key,
                    None => !held.insert((*id).clone()),
                })
                .cloned()
                .collect();
            if strays.is_empty() {
                return Some(tab.clone());
            }

            let is_kept = |t: &Terminal| served(&[t]).is_disjoint(&strays);
            let mut bottom = tab.drawers.bottom.as_ref().filter(|t| is_kept(t)).cloned();
            let mut right = tab.drawers.right.as_ref().filter(|t| is_kept(t)).cloned();
            let mut scratch = tab.scratch.as_ref().filter(|t| is_kept(t)).cloned();
            let mut floats: Vec<Float> = tab
                .floats
                .iter()
                .filter(|fl| is_kept(&fl.pane))
                .cloned()
                .collect();

            let panes = keeping(&tab.panes, &|id| !strays.contains(id), &|_, t| t.clone())
                .or_else(|| {
                    promote_auxiliary(&mut bottom, &mut right, &mut scratch, &mut floats)
                })?;

            let main = main_pane(tab);
            let recipe = tab.recipe.as_ref().map(|r| Recipe {
                tab: r.tab,
                main_pane: main.as_ref().and_then(|id| index_of(id, &panes)),
            });

            Some(Tab {
                key: tab.key,
                name: tab.name.clone(),
                panes,
                drawers: Drawers { bottom, right },
                scratch,
                floats,
                recipe,
            })
        })
        .collect()
}
