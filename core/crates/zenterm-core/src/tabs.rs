#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TabListState {
    pub order: Vec<i64>,
    pub active_index: u64,
}

#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TabListCloseResult {
    pub state: TabListState,
    pub has_remaining: bool,
}

#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TabListMoveResult {
    pub state: TabListState,
    pub moved: bool,
}

/// Tab order and active tab index for one workspace. Discard once `close` returns false.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TabList {
    order: Vec<i64>,
    active_index: usize,
}

impl TabList {
    pub fn new(first: i64) -> Self {
        Self {
            order: vec![first],
            active_index: 0,
        }
    }

    pub fn from_state(state: TabListState) -> Self {
        let active_index = if state.order.is_empty() {
            0
        } else {
            usize::try_from(state.active_index)
                .unwrap_or(usize::MAX)
                .min(state.order.len() - 1)
        };
        Self {
            order: state.order,
            active_index,
        }
    }

    pub fn into_state(self) -> TabListState {
        TabListState {
            order: self.order,
            active_index: self.active_index as u64,
        }
    }

    pub fn order(&self) -> &[i64] {
        &self.order
    }

    pub fn active_index(&self) -> usize {
        self.active_index
    }

    pub fn active_id(&self) -> Option<i64> {
        self.order.get(self.active_index).copied()
    }

    /// Appends `id` while keeping the active tab unchanged.
    pub fn append(&mut self, id: i64) {
        self.order.push(id);
    }

    pub fn select(&mut self, id: i64) {
        if let Some(index) = self.order.iter().position(|&entry| entry == id) {
            self.active_index = index;
        }
    }

    /// Selects the tab at `index`, clamped into range.
    pub fn select_index(&mut self, index: i64) {
        if self.order.is_empty() {
            return;
        }
        let upper = (self.order.len() - 1) as i128;
        self.active_index = (index as i128).clamp(0, upper) as usize;
    }

    /// Closes `id` and returns false when the list becomes empty. Closing the active tab activates its right neighbor.
    pub fn close(&mut self, id: i64) -> bool {
        let Some(index) = self.order.iter().position(|&entry| entry == id) else {
            return true;
        };
        self.order.remove(index);
        if self.order.is_empty() {
            self.active_index = 0;
            return false;
        }
        if index < self.active_index {
            self.active_index -= 1;
        } else if index == self.active_index {
            self.active_index = index.min(self.order.len() - 1);
        }
        true
    }

    /// Moves `id` by `delta` slots, clamped. Returns false when nothing moved and keeps the active tab active.
    pub fn move_by(&mut self, id: i64, delta: i64) -> bool {
        let Some(index) = self.order.iter().position(|&entry| entry == id) else {
            return false;
        };
        let upper = (self.order.len() - 1) as i128;
        let requested = (index as i128) + (delta as i128);
        let target = requested.clamp(0, upper) as usize;
        if target == index {
            return false;
        }
        let still_active = self.order[self.active_index];
        self.order.remove(index);
        self.order.insert(target, id);
        self.active_index = self
            .order
            .iter()
            .position(|&entry| entry == still_active)
            .unwrap_or(target);
        true
    }
}

#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn tab_list_append(state: TabListState, id: i64) -> TabListState {
    let mut list = TabList::from_state(state);
    list.append(id);
    list.into_state()
}

#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn tab_list_select(state: TabListState, id: i64) -> TabListState {
    let mut list = TabList::from_state(state);
    list.select(id);
    list.into_state()
}

#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn tab_list_select_index(state: TabListState, index: i64) -> TabListState {
    let mut list = TabList::from_state(state);
    list.select_index(index);
    list.into_state()
}

#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn tab_list_close(state: TabListState, id: i64) -> TabListCloseResult {
    let mut list = TabList::from_state(state);
    let has_remaining = list.close(id);
    TabListCloseResult {
        state: list.into_state(),
        has_remaining,
    }
}

#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn tab_list_move(state: TabListState, id: i64, delta: i64) -> TabListMoveResult {
    let mut list = TabList::from_state(state);
    let moved = list.move_by(id, delta);
    TabListMoveResult {
        state: list.into_state(),
        moved,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn init_sets_active_to_first() {
        let list = TabList::new(1);
        assert_eq!(list.order(), &[1]);
        assert_eq!(list.active_index(), 0);
        assert_eq!(list.active_id(), Some(1));
    }

    #[test]
    fn append_does_not_change_active() {
        let mut list = TabList::new(1);
        list.append(2);
        list.append(3);
        assert_eq!(list.order(), &[1, 2, 3]);
        assert_eq!(list.active_id(), Some(1));
    }

    #[test]
    fn select_by_id_and_index_clamps() {
        let mut list = TabList::new(1);
        list.append(2);
        list.append(3);

        list.select(3);
        assert_eq!(list.active_index(), 2);
        list.select(99);
        assert_eq!(list.active_index(), 2);

        list.select_index(0);
        assert_eq!(list.active_id(), Some(1));
        list.select_index(-5);
        assert_eq!(list.active_id(), Some(1));
        list.select_index(99);
        assert_eq!(list.active_id(), Some(3));
    }

    #[test]
    fn close_adjusts_active_index_and_handles_last_tab() {
        let mut list = TabList::new(1);
        list.append(2);
        list.append(3);
        list.select(2);

        assert!(list.close(1));
        assert_eq!(list.order(), &[2, 3]);
        assert_eq!(list.active_id(), Some(2));
        assert_eq!(list.active_index(), 0);

        assert!(list.close(2));
        assert_eq!(list.order(), &[3]);
        assert_eq!(list.active_id(), Some(3));

        assert!(list.close(99));
        assert_eq!(list.order(), &[3]);

        assert!(!list.close(3));
        assert!(list.order().is_empty());
        assert_eq!(list.active_index(), 0);
        assert_eq!(list.active_id(), None);
        list.select_index(5);
        assert_eq!(list.active_index(), 0);
    }

    #[test]
    fn close_last_active_activates_left_neighbor() {
        let mut list = TabList::new(1);
        list.append(2);
        list.append(3);
        list.select(3);

        assert!(list.close(3));
        assert_eq!(list.order(), &[1, 2]);
        assert_eq!(list.active_id(), Some(2));
    }

    #[test]
    fn move_reorders_preserves_active_and_clamps_overflow() {
        let mut list = TabList::new(1);
        list.append(2);
        list.append(3);
        list.select(2);

        assert!(list.move_by(1, 2));
        assert_eq!(list.order(), &[2, 3, 1]);
        assert_eq!(list.active_id(), Some(2));
        assert_eq!(list.active_index(), 0);

        assert!(!list.move_by(2, -1));
        assert!(!list.move_by(99, 1));

        assert!(list.move_by(2, i64::MAX));
        assert_eq!(list.order(), &[3, 1, 2]);
        assert_eq!(list.active_id(), Some(2));
        assert_eq!(list.active_index(), 2);

        assert!(list.move_by(2, i64::MIN));
        assert_eq!(list.order(), &[2, 3, 1]);
        assert_eq!(list.active_id(), Some(2));
        assert_eq!(list.active_index(), 0);
    }

    #[test]
    fn ffi_round_trip_matches_methods() {
        let s = TabList::new(1).into_state();
        let s = tab_list_append(s, 2);
        let s = tab_list_append(s, 3);
        let s = tab_list_select(s, 2);
        let moved = tab_list_move(s, 3, -2);
        assert!(moved.moved);
        assert_eq!(moved.state.order, vec![3, 1, 2]);
        assert_eq!(moved.state.active_index, 2);

        let closed = tab_list_close(moved.state, 2);
        assert!(closed.has_remaining);
        assert_eq!(closed.state.order, vec![3, 1]);
        assert_eq!(closed.state.active_index, 1);

        let s = tab_list_select_index(closed.state, 0);
        assert_eq!(s.active_index, 0);
    }
}
