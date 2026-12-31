use super::document::{LayoutDocument, Tab, Workspace};
use super::tab_merge;
use std::collections::{HashMap, HashSet};
use uuid::Uuid;

pub fn merged(
    base: &LayoutDocument,
    mine: &LayoutDocument,
    stored: &LayoutDocument,
) -> LayoutDocument {
    let all_base_tabs: Vec<&Tab> = base.workspaces.iter().flat_map(|w| &w.tabs).collect();
    let all_mine_tabs: Vec<&Tab> = mine.workspaces.iter().flat_map(|w| &w.tabs).collect();
    let all_stored_tabs: Vec<&Tab> = stored.workspaces.iter().flat_map(|w| &w.tabs).collect();

    let merged_workspaces = merged_list(
        &base.workspaces,
        &mine.workspaces,
        &stored.workspaces,
        |w| w.key,
        |b, m, s| {
            Some(merged_workspace(
                b,
                m,
                s,
                &all_base_tabs,
                &all_mine_tabs,
                &all_stored_tabs,
            ))
        },
        |b, changed, from_mine| {
            let elsewhere = if from_mine {
                &all_stored_tabs
            } else {
                &all_mine_tabs
            };
            added_workspace(b, changed, elsewhere, &all_base_tabs)
        },
    );

    let workspaces: Vec<Workspace> =
        holding_panes_once(merged_workspaces, &stored.workspaces, &base.workspaces)
            .into_iter()
            .filter(|w| !w.tabs.is_empty())
            .collect();

    let base_keys: Vec<Uuid> = base.workspaces.iter().map(|w| w.key).collect();
    let mine_keys: Vec<Uuid> = mine.workspaces.iter().map(|w| w.key).collect();
    let moved = moved_keys(&base_keys, &mine_keys);
    let open_here: HashSet<Uuid> = mine_keys.into_iter().collect();

    LayoutDocument {
        workspaces: gathering_blocks(workspaces, &moved, &open_here),
        core: changed(&base.core, &mine.core, &stored.core),
    }
}

fn holding_panes_once(
    workspaces: Vec<Workspace>,
    stored: &[Workspace],
    base: &[Workspace],
) -> Vec<Workspace> {
    let flat_tabs: Vec<Tab> = workspaces
        .iter()
        .flat_map(|w| w.tabs.iter().cloned())
        .collect();
    let stored_tabs: Vec<&Tab> = stored.iter().flat_map(|w| w.tabs.iter()).collect();
    let base_tabs: Vec<&Tab> = base.iter().flat_map(|w| w.tabs.iter()).collect();
    let mut kept_tabs = tab_merge::holding_once(&flat_tabs, &stored_tabs, &base_tabs).into_iter();
    workspaces
        .into_iter()
        .map(|mut ws| {
            let count = ws.tabs.len();
            ws.tabs = kept_tabs.by_ref().take(count).flatten().collect();
            ws
        })
        .collect()
}

pub(crate) fn normalize_posix_path(path: &str) -> String {
    let is_abs = path.starts_with('/');
    let mut parts: Vec<&str> = Vec::new();
    for segment in path.split('/') {
        match segment {
            "" | "." => {}
            ".." => {
                if let Some(&last) = parts.last() {
                    if last != ".." {
                        parts.pop();
                    } else if !is_abs {
                        parts.push("..");
                    }
                } else if !is_abs {
                    parts.push("..");
                }
            }
            s => parts.push(s),
        }
    }
    if is_abs {
        if parts.is_empty() {
            "/".into()
        } else {
            format!("/{}", parts.join("/"))
        }
    } else if parts.is_empty() {
        ".".into()
    } else {
        parts.join("/")
    }
}

fn group_folder(ws: &Workspace) -> Option<String> {
    let raw = ws
        .worktree
        .as_ref()
        .map(|wt| wt.parent_folder.as_str())
        .or_else(|| ws.configured.then_some(ws.folder.as_str()))?;
    Some(normalize_posix_path(raw))
}

fn workspace_blocks(workspaces: &[Workspace]) -> Vec<Vec<Workspace>> {
    let mut blocks: Vec<Vec<Workspace>> = Vec::new();
    let mut by_folder: HashMap<String, usize> = HashMap::new();
    let mut led: HashSet<String> = HashSet::new();
    for ws in workspaces {
        let Some(folder) = group_folder(ws) else {
            blocks.push(vec![ws.clone()]);
            continue;
        };
        let is_worktree = ws.worktree.is_some();
        if !is_worktree && !led.insert(folder.clone()) {
            blocks.push(vec![ws.clone()]);
            continue;
        }
        if let Some(&at) = by_folder.get(&folder) {
            blocks[at].push(ws.clone());
        } else {
            by_folder.insert(folder, blocks.len());
            blocks.push(vec![ws.clone()]);
        }
    }
    blocks
}

fn gathering_blocks(
    workspaces: Vec<Workspace>,
    moved: &HashSet<Uuid>,
    open_here: &HashSet<Uuid>,
) -> Vec<Workspace> {
    let blocks = workspace_blocks(&workspaces);
    let mut followers: HashSet<Uuid> = HashSet::new();
    let mut led: HashMap<Uuid, Vec<Workspace>> = HashMap::new();
    for block in blocks {
        let Some(anchor) = block.iter().find(|ws| moved.contains(&ws.key)) else {
            continue;
        };
        let anchor_key = anchor.key;
        let mut rest: Vec<Workspace> = block
            .iter()
            .filter(|ws| open_here.contains(&ws.key))
            .cloned()
            .collect();
        rest.extend(
            block
                .iter()
                .filter(|ws| !open_here.contains(&ws.key))
                .cloned(),
        );
        for ws in &rest {
            if ws.key != anchor_key {
                followers.insert(ws.key);
            }
        }
        led.insert(anchor_key, rest);
    }
    workspaces
        .into_iter()
        .filter(|ws| !followers.contains(&ws.key))
        .flat_map(|ws| match led.remove(&ws.key) {
            Some(group) => group,
            None => vec![ws],
        })
        .collect()
}

fn merged_workspace(
    base: Option<&Workspace>,
    mine: &Workspace,
    stored: &Workspace,
    all_base_tabs: &[&Tab],
    all_mine_tabs: &[&Tab],
    all_stored_tabs: &[&Tab],
) -> Workspace {
    let base_tabs = base.map(|b| b.tabs.as_slice()).unwrap_or(&[]);
    let tabs = merged_list(
        base_tabs,
        &mine.tabs,
        &stored.tabs,
        |t| t.key,
        merged_tab,
        |b, changed, from_mine| {
            let elsewhere = if from_mine {
                all_stored_tabs
            } else {
                all_mine_tabs
            };
            tab_merge::added(b, changed, elsewhere, all_base_tabs)
        },
    );
    let Some(base) = base else {
        let mut ws = mine.clone();
        ws.tabs = tabs;
        return ws;
    };
    Workspace {
        key: stored.key,
        folder: changed(&base.folder, &mine.folder, &stored.folder),
        configured: changed(&base.configured, &mine.configured, &stored.configured),
        name: changed(&base.name, &mine.name, &stored.name),
        pinned_name: changed(&base.pinned_name, &mine.pinned_name, &stored.pinned_name),
        worktree: changed(&base.worktree, &mine.worktree, &stored.worktree),
        tabs,
    }
}

fn added_workspace(
    base: &Workspace,
    workspace: &Workspace,
    elsewhere: &[&Tab],
    all_base_tabs: &[&Tab],
) -> Option<Workspace> {
    let mut before: HashMap<Uuid, &Tab> = HashMap::new();
    for tab in &base.tabs {
        before.entry(tab.key).or_insert(tab);
    }
    let tabs: Vec<Tab> = workspace
        .tabs
        .iter()
        .filter_map(|tab| match before.get(&tab.key) {
            Some(base_tab) => tab_merge::added(base_tab, tab, elsewhere, all_base_tabs),
            None => Some(tab.clone()),
        })
        .collect();
    if tabs.is_empty() {
        None
    } else {
        let mut added = workspace.clone();
        added.tabs = tabs;
        Some(added)
    }
}

fn merged_tab(base: Option<&Tab>, mine: &Tab, stored: &Tab) -> Option<Tab> {
    let layout = tab_merge::merged(base, mine, stored)?;
    let before = base.map(Tab::pages_by_token).unwrap_or_default();
    let local = mine.pages_by_token();
    let remote = stored.pages_by_token();
    let navigated_elsewhere: HashMap<i64, super::document::Terminal> = stored
        .page_terminals_by_token()
        .into_iter()
        .filter(|(token, terminal)| {
            let Some(theirs) = terminal
                .page
                .as_ref()
                .and_then(|p| p.agent_navigation.as_ref())
            else {
                return false;
            };
            let before_nav = before.get(token).and_then(|p| p.agent_navigation.as_ref());
            let local_nav = local.get(token).and_then(|p| p.agent_navigation.as_ref());
            Some(theirs) != before_nav && local_nav == before_nav
        })
        .collect();

    Some(layout.map_terminals(&mut |terminal| {
        let Some(ref page) = terminal.page else {
            return terminal.clone();
        };
        let Some(token) = page.token else {
            return terminal.clone();
        };
        if let Some(navigated) = navigated_elsewhere.get(&token)
            && navigated.page.as_ref().map(|p| &p.agent_id) == Some(&page.agent_id)
        {
            return navigated.clone();
        }
        let local_page = local.get(&token);
        let remote_page = remote.get(&token);
        let mut out = terminal.clone();
        if let Some(lp) = local_page
            && lp.matches_session(page)
            && Some(lp) != before.get(&token)
            && let Some(ref state) = lp.session_state
        {
            if let Some(ref mut p) = out.page {
                p.session_state = Some(state.clone());
            }
        } else if let Some(rp) = remote_page
            && rp.matches_session(page)
            && let Some(ref mut p) = out.page
        {
            p.session_state = rp.session_state.clone();
        }
        out
    }))
}

fn changed<T: PartialEq + Clone>(base: &T, mine: &T, stored: &T) -> T {
    if base == mine {
        stored.clone()
    } else {
        mine.clone()
    }
}

fn merged_list<Item: Clone>(
    base: &[Item],
    mine: &[Item],
    stored: &[Item],
    key: impl Fn(&Item) -> Uuid,
    mut merge: impl FnMut(Option<&Item>, &Item, &Item) -> Option<Item>,
    mut added: impl FnMut(&Item, &Item, bool) -> Option<Item>,
) -> Vec<Item> {
    let mut base_by_key: HashMap<Uuid, &Item> = HashMap::new();
    for item in base {
        base_by_key.entry(key(item)).or_insert(item);
    }
    let mine_keys: HashSet<Uuid> = mine.iter().map(&key).collect();
    let mut stored_by_key: HashMap<Uuid, &Item> = HashMap::new();
    for item in stored {
        stored_by_key.entry(key(item)).or_insert(item);
    }
    let base_order: Vec<Uuid> = base.iter().map(&key).collect();
    let mine_order: Vec<Uuid> = mine.iter().map(&key).collect();
    let moved = moved_keys(&base_order, &mine_order);

    let mut result: Vec<Item> = stored
        .iter()
        .filter_map(|item| {
            let k = key(item);
            if mine_keys.contains(&k) {
                return Some(item.clone());
            }
            match base_by_key.get(&k) {
                Some(before) => added(before, item, false),
                None => Some(item.clone()),
            }
        })
        .collect();

    for (index, item) in mine.iter().enumerate() {
        let item_key = key(item);
        let base_item = base_by_key.get(&item_key).copied();
        let stored_item = stored_by_key.get(&item_key).copied();
        let merged = if let Some(stored_item) = stored_item {
            merge(base_item, item, stored_item)
        } else if let Some(base_item) = base_item {
            added(base_item, item, true)
        } else {
            Some(item.clone())
        };
        let Some(merged) = merged else {
            result.retain(|existing| key(existing) != item_key);
            continue;
        };
        if let Some(at) = result.iter().position(|existing| key(existing) == item_key) {
            if base_item.is_some() && !moved.contains(&item_key) {
                result[at] = merged;
                continue;
            }
            result.remove(at);
        }
        let mut placed: HashMap<Uuid, usize> = HashMap::new();
        for (pos, existing) in result.iter().enumerate() {
            placed.entry(key(existing)).or_insert(pos);
        }
        let predecessor = mine[..index]
            .iter()
            .rev()
            .find_map(|prev| placed.get(&key(prev)).copied());
        let insert_at = predecessor.map(|p| p + 1).unwrap_or(0);
        result.insert(insert_at, merged);
    }

    result
}

fn moved_keys(before: &[Uuid], after: &[Uuid]) -> HashSet<Uuid> {
    let before_set: HashSet<Uuid> = before.iter().copied().collect();
    let after_set: HashSet<Uuid> = after.iter().copied().collect();
    let shared: HashSet<Uuid> = before_set.intersection(&after_set).copied().collect();
    let old: Vec<Uuid> = before
        .iter()
        .copied()
        .filter(|k| shared.contains(k))
        .collect();
    let new: Vec<Uuid> = after
        .iter()
        .copied()
        .filter(|k| shared.contains(k))
        .collect();
    if old == new {
        return HashSet::new();
    }
    let m = old.len();
    let n = new.len();
    let mut lengths = vec![vec![0usize; n + 1]; m + 1];
    for i in (0..m).rev() {
        for j in (0..n).rev() {
            lengths[i][j] = if old[i] == new[j] {
                lengths[i + 1][j + 1] + 1
            } else {
                lengths[i + 1][j].max(lengths[i][j + 1])
            };
        }
    }
    let mut kept = HashSet::new();
    let (mut i, mut j) = (0, 0);
    while i < m && j < n {
        if old[i] == new[j] {
            kept.insert(old[i]);
            i += 1;
            j += 1;
        } else if lengths[i + 1][j] >= lengths[i][j + 1] {
            i += 1;
        } else {
            j += 1;
        }
    }
    shared.difference(&kept).copied().collect()
}
