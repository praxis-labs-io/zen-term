// Refuses a change to an offline machine's workspace, as the Mac's OfflineMachineGate does.
use crate::chrome::state::{Shell, Slot};
use crate::features::sidebar::workspace_order::Refusal;
use crate::sync::Reach;
use std::collections::HashMap;
use std::time::{Duration, Instant};
use zenterm_core::{commands::CommandId as C, keymap::KeyAction as Action};

/// A change the gate refuses, titled as the Mac's `OfflineMachineGate.Action`.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum OfflineAction {
    Split,
    OpenTab,
    Rename,
    Move,
    Close,
    OpenDrawer,
    CloseFloat,
}

impl OfflineAction {
    fn title(self) -> &'static str {
        match self {
            Self::Split => "Split",
            Self::OpenTab => "Open a Tab",
            Self::Rename => "Rename",
            Self::Move => "Move",
            Self::Close => "Close",
            Self::OpenDrawer => "Open a Drawer",
            Self::CloseFloat => "Close Float",
        }
    }
}

/// The Mac's `OfflineRefusal.message`.
pub fn message(machine: &str) -> String {
    format!("{machine} is not connected, so its workspaces can't change.")
}

// Held chords auto-repeat, so the Mac's ToastThrottle shows one refusal once in this long.
const THROTTLE: Duration = Duration::from_secs(3);

/// When each machine's refusal of each action last showed, by machine id, so a held chord shows one notice.
#[derive(Default)]
pub struct OfflineNotices {
    shown: HashMap<(String, OfflineAction), Instant>,
}

impl OfflineNotices {
    /// Whether a refusal from the gate shows at `now`. Any other refusal always shows.
    pub fn allows(&mut self, refusal: &Refusal, now: Instant) -> bool {
        let Some(key) = refusal.offline.clone() else {
            return true;
        };
        if let Some(&at) = self.shown.get(&key)
            && now.saturating_duration_since(at) < THROTTLE
        {
            return false;
        }
        self.shown.insert(key, now);
        true
    }
}

impl Shell {
    /// The refusal of `action` on the workspace at `space` while its machine is unreachable, needs a login or needs
    /// an update. A machine that is connecting refuses nothing: a dropped line redials in under a second.
    pub fn offline_refusal(&self, space: usize, action: OfflineAction) -> Option<Refusal> {
        let id = &self.spaces.get(space)?.machine.as_ref()?.id;
        let listed = self.machines.iter().find(|l| l.machine.id == *id)?;
        (listed.reach == Reach::Offline).then(|| Refusal {
            title: format!("Can't {}", action.title()),
            message: message(&listed.machine.name),
            offline: Some((id.clone(), action)),
        })
    }

    /// What the gate checks before the selected workspace runs `action`, as the Mac's shortcuts, buttons and palette
    /// commands check it. A drawer that holds its terminal opens, a float pane minimizes, and a shown tool float takes
    /// the pane chords.
    pub(crate) fn gated(&self, action: &Action) -> Option<OfflineAction> {
        let Action::Command(cmd) = action else {
            return None;
        };
        let page = self.page();
        let tool = self.tools.shown().is_some();
        let empty = |slot: Slot| page.panels[slot as usize].is_none();
        let minimizes = page.is_float(page.focus);
        let scratch = page.slot(page.focus) == Some(Slot::Scratch);
        Some(match cmd {
            C::SplitVertical | C::SplitHorizontal | C::SplitBestFit if !tool => {
                OfflineAction::Split
            }
            C::MovePaneLeft
            | C::MovePaneRight
            | C::MovePaneUp
            | C::MovePaneDown
            | C::FlipHorizontal
            | C::FlipVertical
            | C::EqualizePanes
            | C::EqualizeAllPanes
                if !tool =>
            {
                OfflineAction::Move
            }
            C::MoveTabLeft | C::MoveTabRight => OfflineAction::Move,
            C::MoveWorkspaceUp | C::MoveWorkspaceDown => OfflineAction::Move,
            C::NewTab => OfflineAction::OpenTab,
            C::ClosePane if tool || minimizes => return None,
            C::ClosePane if scratch => OfflineAction::CloseFloat,
            C::ClosePane | C::CloseTab | C::CloseWorkspace => OfflineAction::Close,
            C::RenameTab | C::RenameWorkspace => OfflineAction::Rename,
            C::ToggleBottomDrawer if empty(Slot::Bottom) => OfflineAction::OpenDrawer,
            C::ToggleRightDrawer if empty(Slot::Right) => OfflineAction::OpenDrawer,
            _ => return None,
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::chrome::state::{Effect, Machine};
    use crate::features::sidebar::workspace_order::Listed;
    use zenterm_core::keymap::SCRATCH_FLOAT_ID;
    use zenterm_core::layout::{LayoutDocument, Workspace};
    use zenterm_core::panes::PaneRect;

    fn workspace(name: &str) -> Workspace {
        Workspace {
            key: gtk4::glib::uuid_string_random().parse().unwrap(),
            folder: "/work".into(),
            configured: false,
            name: Some(name.into()),
            pinned_name: None,
            worktree: None,
            tabs: vec![],
        }
    }

    fn reach(shell: &mut Shell, reach: Reach) {
        let machine = Machine {
            id: "core-air".into(),
            name: "air".into(),
        };
        shell.list_machines(vec![Listed {
            machine,
            reach,
            home: None,
            newer_layout: false,
        }]);
    }

    fn air(state: Reach) -> Shell {
        let doc = LayoutDocument {
            core: None,
            workspaces: vec![workspace("notes")],
        };
        let mut shell = Shell::load(doc, "/work".into());
        let machine = Machine {
            id: "core-air".into(),
            name: "air".into(),
        };
        shell.reconcile(Some(machine), vec![workspace("web")]);
        reach(&mut shell, state);
        shell.selected = 1;
        shell
    }

    fn run(shell: &mut Shell, action: Action) -> Effect {
        shell.dispatch(action, PaneRect::new(0., 0., 1200., 900.))
    }

    fn command(shell: &mut Shell, cmd: C) -> Option<String> {
        match run(shell, Action::Command(cmd)) {
            Effect::Refused(refusal) => {
                let message = "air is not connected, so its workspaces can't change.";
                assert_eq!(refusal.message, message);
                Some(refusal.title)
            }
            _ => None,
        }
    }

    #[test]
    fn an_offline_machines_workspace_refuses_each_change_in_the_macs_words_and_a_connecting_one_refuses_none()
     {
        let gated = [
            (C::SplitVertical, "Can't Split"),
            (C::SplitBestFit, "Can't Split"),
            (C::MovePaneLeft, "Can't Move"),
            (C::FlipVertical, "Can't Move"),
            (C::EqualizeAllPanes, "Can't Move"),
            (C::MoveTabRight, "Can't Move"),
            (C::NewTab, "Can't Open a Tab"),
            (C::CloseTab, "Can't Close"),
            (C::CloseWorkspace, "Can't Close"),
            (C::ClosePane, "Can't Close"),
            (C::RenameTab, "Can't Rename"),
            (C::RenameWorkspace, "Can't Rename"),
            (C::ToggleBottomDrawer, "Can't Open a Drawer"),
            (C::ToggleRightDrawer, "Can't Open a Drawer"),
        ];
        for (cmd, title) in gated {
            let mut shell = air(Reach::Offline);
            let before = shell.snapshot();
            assert_eq!(command(&mut shell, cmd).as_deref(), Some(title), "{cmd:?}");
            assert_eq!(shell.snapshot(), before, "{cmd:?}");
            for state in [Reach::Connecting, Reach::Connected] {
                let mut shell = air(state);
                assert_eq!(command(&mut shell, cmd), None, "{cmd:?} {state:?}");
            }
        }
        let mut shell = air(Reach::Offline);
        let Effect::Refused(refusal) = run(&mut shell, Action::Command(C::SplitVertical)) else {
            panic!("not refused")
        };
        assert_eq!(
            refusal.offline,
            Some(("core-air".into(), OfflineAction::Split))
        );
        shell.selected = 0;
        assert_eq!(command(&mut shell, C::SplitVertical), None);
    }

    #[test]
    fn a_drawer_that_holds_its_terminal_opens_and_a_drawer_or_scratch_pane_closes_as_the_mac_names_it()
     {
        let mut shell = air(Reach::Connected);
        command(&mut shell, C::ToggleBottomDrawer);
        command(&mut shell, C::ToggleBottomDrawer);
        run(&mut shell, Action::ToggleFloat(SCRATCH_FLOAT_ID.into()));
        reach(&mut shell, Reach::Offline);
        assert_eq!(
            command(&mut shell, C::ClosePane).as_deref(),
            Some("Can't Close Float")
        );
        assert_eq!(command(&mut shell, C::ToggleBottomDrawer), None);
        assert!(shell.page().toggled(Slot::Bottom));
        assert_eq!(
            command(&mut shell, C::ClosePane).as_deref(),
            Some("Can't Close")
        );
        let right = command(&mut shell, C::ToggleRightDrawer);
        assert_eq!(right.as_deref(), Some("Can't Open a Drawer"));
    }

    #[test]
    fn a_rename_typed_while_its_machine_was_connected_is_refused_once_it_goes_offline() {
        let mut shell = air(Reach::Connected);
        assert_eq!(command(&mut shell, C::RenameTab), None);
        reach(&mut shell, Reach::Offline);
        assert_eq!(
            shell.rename(false, "film").unwrap_err().title,
            "Can't Rename"
        );
        assert_eq!(shell.page().tab.name, None);
        reach(&mut shell, Reach::Connected);
        assert_eq!(shell.rename(false, "film"), Ok(()));
        assert_eq!(shell.page().tab.name.as_deref(), Some("film"));
    }

    fn refusal(machine: &str, action: OfflineAction) -> Refusal {
        Refusal {
            title: String::new(),
            message: String::new(),
            offline: Some((machine.into(), action)),
        }
    }

    #[test]
    fn a_refusal_shows_once_per_machine_and_action_in_three_seconds() {
        let mut notices = OfflineNotices::default();
        let start = Instant::now();
        let at = |ms| start + Duration::from_millis(ms);
        let split = refusal("core-air", OfflineAction::Split);
        assert!(notices.allows(&split, at(0)));
        assert!(!notices.allows(&split, at(2999)));
        assert!(notices.allows(&refusal("core-air", OfflineAction::Close), at(10)));
        assert!(notices.allows(&refusal("core-book", OfflineAction::Split), at(20)));
        assert!(notices.allows(&split, at(3000)));
        let other = Refusal {
            offline: None,
            ..split.clone()
        };
        assert!(notices.allows(&other, at(3001)));
        assert!(notices.allows(&other, at(3002)));
    }
}
