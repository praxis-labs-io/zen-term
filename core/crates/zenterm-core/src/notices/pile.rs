use crate::theme::ChromeTheme;

/// A notice in a pile, by an id the app gives it.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct PiledNotice {
    pub id: i64,
    /// False for a notice whose buttons are its only way out.
    pub dismissible: bool,
    pub counts_down: bool,
    /// On its way out, so it is drawn and nothing else counts it.
    pub leaving: bool,
}

/// A window's notices, oldest first, folded behind the one in front or unfolded into a list.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct NoticePile {
    pub notices: Vec<PiledNotice>,
    pub unfolded: bool,
}

#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum NoticePileChange {
    Arrive {
        id: i64,
        dismissible: bool,
        counts_down: bool,
    },
    BringForward {
        id: i64,
    },
    /// Starts a notice's way out. `Remove` ends it.
    Leave {
        id: i64,
    },
    Remove {
        id: i64,
    },
    Unfold,
    Fold,
}

/// What a pile shows, without the notices that are leaving.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct NoticePileView {
    /// The front first, then newest to oldest.
    pub order: Vec<i64>,
    /// How many plates stand behind the front while the pile is folded.
    pub depth: u64,
    /// What Dismiss Notice and Clear take, oldest first.
    pub dismissible: Vec<i64>,
}

impl NoticePile {
    pub fn apply(&mut self, change: NoticePileChange) {
        match change {
            NoticePileChange::Arrive {
                id,
                dismissible,
                counts_down,
            } => self.notices.push(PiledNotice {
                id,
                dismissible,
                counts_down,
                leaving: false,
            }),
            NoticePileChange::BringForward { id } => {
                if let Some(at) = self.settled_at(id) {
                    let notice = self.notices.remove(at);
                    self.notices.push(notice);
                }
            }
            NoticePileChange::Leave { id } => {
                if let Some(at) = self.settled_at(id) {
                    self.notices[at].leaving = true;
                    self.unfolded &= self.settled().count() > 1;
                }
            }
            NoticePileChange::Remove { id } => self.notices.retain(|notice| notice.id != id),
            NoticePileChange::Unfold => self.unfolded |= self.settled().count() > 1,
            NoticePileChange::Fold => self.unfolded = false,
        }
    }

    pub fn view(&self) -> NoticePileView {
        let order: Vec<i64> = self.settled().rev().map(|notice| notice.id).collect();
        let behind = order.len().saturating_sub(1);
        NoticePileView {
            depth: behind.min(ChromeTheme::TOAST_RECESSION.len()) as u64,
            dismissible: self
                .settled()
                .filter(|notice| notice.dismissible)
                .map(|notice| notice.id)
                .collect(),
            order,
        }
    }

    /// The notice whose time runs: the front of a folded pile the person is looking at, with the pointer off it. Start
    /// its whole duration again each time it becomes this one.
    pub fn counting(&self, watched: bool) -> Option<i64> {
        let front = self.settled().next_back()?;
        (watched && !self.unfolded && front.counts_down).then_some(front.id)
    }

    fn settled(&self) -> impl DoubleEndedIterator<Item = &PiledNotice> {
        self.notices.iter().filter(|notice| !notice.leaving)
    }

    fn settled_at(&self, id: i64) -> Option<usize> {
        self.notices
            .iter()
            .position(|notice| notice.id == id && !notice.leaving)
    }
}

#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn notice_pile_changed(mut pile: NoticePile, change: NoticePileChange) -> NoticePile {
    pile.apply(change);
    pile
}

#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn notice_pile_view(pile: NoticePile) -> NoticePileView {
    pile.view()
}

/// `NoticePile::counting` for a caller that holds the pile as a record.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn notice_pile_counting(pile: NoticePile, watched: bool) -> Option<i64> {
    pile.counting(watched)
}
