// Says why a command finds nothing to do in the tab that shows, in the core's words.

use super::state::{Shell, Slot, direction};
use crate::features::palette::palette::{CATALOG, chord_label};
use zenterm_core::{
    commands::{CommandId as C, RegistryCommand},
    keymap::KeyAction as Action,
    notices::{
        Notice, NoticeRearrangeRefusal, OverFloat, command_over_float, notice_float_open,
        notice_focus_mode_blocks, notice_focus_mode_unavailable, notice_no_pane,
        notice_rearrange_refused, notice_sidebar_hint,
    },
    panes::{Direction, PaneRect, nearest_leaf},
};

/// The float over the panes.
pub struct OpenFloat {
    /// Whether it holds a pane, not a tool.
    pub pane: bool,
    pub name: String,
}

fn title(cmd: C) -> String {
    let mut listed = CATALOG.iter();
    let row = listed.find(|(command, ..)| *command == RegistryCommand::Plain(cmd));
    row.map_or_else(String::new, |(_, title, _)| (*title).into())
}

fn label(shell: &Shell, cmd: C) -> Option<String> {
    let chords = shell.keymap.chords(&Action::Command(cmd));
    chords.first().map(|chord| chord_label(chord))
}

/// Why `action` does nothing under `float` in a tab whose canvas is `rect`. `None` when it has something to do, when
/// the offline gate answers for it, or when Linux can't yet reach what the Mac would.
pub fn refusal(
    shell: &Shell,
    action: &Action,
    rect: PaneRect,
    float: Option<OpenFloat>,
) -> Option<Notice> {
    let &Action::Command(cmd) = action else {
        return None;
    };
    let navigates = matches!(cmd, C::NavLeft | C::NavRight | C::NavUp | C::NavDown);
    if navigates && shell.sidebar_cursor.is_some() {
        return None;
    }
    if let Some(float) = float {
        let refused = command_over_float(cmd) == OverFloat::Refused;
        let notice = || notice_float_open(float.pane, Some(float.name));
        return (refused && (float.pane || !navigates)).then(notice);
    }
    let page = shell.page();
    let to_sidebar = cmd == C::NavLeft && shell.sidebar && page.at_left_edge(rect);
    if to_sidebar || shell.offline_refuses(action).is_some() {
        return None;
    }
    if page.zoom {
        return notice_focus_mode_blocks(cmd, label(shell, C::ToggleFocusMode));
    }
    let tiled = page.tree.contains(page.focus);
    let refuse = |why| Some(notice_rearrange_refused(title(cmd), why));
    match cmd {
        C::ToggleFocusMode if !page.shared() => Some(notice_focus_mode_unavailable()),
        C::NavLeft | C::NavRight | C::NavUp | C::NavDown if tiled => {
            let direction = direction(cmd)?;
            let drawer = match direction {
                Direction::Down => page.shown[Slot::Bottom as usize],
                Direction::Right => page.shown[Slot::Right as usize],
                _ => false,
            };
            let frames = page.tree.root.frames(rect, page.gap)?;
            if drawer || nearest_leaf(page.focus, &frames, direction).is_some() {
                return None;
            }
            let hint =
                notice_sidebar_hint(direction, shell.sidebar, label(shell, C::ToggleSidebar));
            Some(notice_no_pane(title(cmd), direction, hint))
        }
        C::MovePaneLeft
        | C::MovePaneRight
        | C::MovePaneUp
        | C::MovePaneDown
        | C::FlipVertical
        | C::FlipHorizontal
        | C::EqualizePanes
            if !tiled =>
        {
            refuse(NoticeRearrangeRefusal::Drawer)
        }
        _ if tiled => {
            let mut minted = i64::MIN;
            let next = page.rearranged(cmd, rect, || {
                minted += 1;
                minted
            })?;
            let fits = next
                .root
                .keeps_floors(rect.size(), page.gap, &page.tree.root);
            if fits {
                None
            } else {
                refuse(NoticeRearrangeRefusal::TooSmall)
            }
        }
        _ => None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::chrome::state::Effect;
    use zenterm_core::layout::LayoutDocument;

    fn shell() -> Shell {
        let doc = LayoutDocument {
            core: None,
            workspaces: vec![],
        };
        let mut shell = Shell::load(doc, "/work".into());
        shell.sidebar = false;
        shell
    }

    fn rect() -> PaneRect {
        PaneRect::new(0., 0., 1200., 900.)
    }

    fn run(shell: &mut Shell, cmd: C) {
        let effect = shell.dispatch(Action::Command(cmd), rect());
        assert_eq!(effect, Effect::Render);
    }

    fn said_in(shell: &Shell, cmd: C, rect: PaneRect) -> Option<(String, String)> {
        refusal(shell, &Action::Command(cmd), rect, None).map(|n| (n.title, n.message))
    }

    fn said(shell: &Shell, cmd: C) -> Option<String> {
        said_in(shell, cmd, rect()).map(|(_, message)| message)
    }

    #[test]
    fn a_focus_with_no_pane_that_way_names_the_way_and_left_offers_a_hidden_sidebar() {
        let mut shell = shell();
        run(&mut shell, C::SplitVertical);
        assert_eq!(said(&shell, C::NavLeft), None);
        assert_eq!(
            said(&shell, C::NavUp).as_deref(),
            Some("No pane up to focus")
        );
        run(&mut shell, C::NavLeft);
        let (title, message) = said_in(&shell, C::NavLeft, rect()).unwrap();
        let chord = label(&shell, C::ToggleSidebar).unwrap();
        assert_eq!(title, "Focus Pane Left");
        assert_eq!(
            message,
            format!("No pane left to focus\nPress {chord} to show the sidebar.")
        );
        shell.sidebar = true;
        assert_eq!(said(&shell, C::NavLeft), None, "it goes to the sidebar");
        run(&mut shell, C::ToggleBottomDrawer);
        shell.page_mut().focus(1);
        let tiled = shell.page().tree.focused_leaf;
        shell.page_mut().focus(tiled);
        assert_eq!(said(&shell, C::NavDown), None, "a drawer lies that way");
    }

    #[test]
    fn focus_mode_refuses_what_needs_other_panes_and_needs_one_itself() {
        let mut shell = shell();
        assert_eq!(
            said(&shell, C::ToggleFocusMode).as_deref(),
            Some("Focus Mode needs a second pane or an open drawer.")
        );
        run(&mut shell, C::SplitVertical);
        assert_eq!(said(&shell, C::ToggleFocusMode), None);
        run(&mut shell, C::ToggleFocusMode);
        let chord = label(&shell, C::ToggleFocusMode).unwrap();
        assert_eq!(
            said(&shell, C::SplitBestFit),
            Some(format!("Exit Focus Mode ({chord}) to split."))
        );
        assert_eq!(said(&shell, C::ToggleFocusMode), None);
        assert_eq!(said(&shell, C::NewTab), None);
    }

    #[test]
    fn a_rearrangement_is_refused_from_a_drawer_and_when_the_panes_would_not_fit() {
        let mut shell = shell();
        run(&mut shell, C::SplitVertical);
        run(&mut shell, C::SplitHorizontal);
        assert_eq!(said(&shell, C::MovePaneLeft), None);
        let narrow = PaneRect::new(0., 0., 600., 900.);
        let (title, message) = said_in(&shell, C::MovePaneLeft, narrow).unwrap();
        assert_eq!(title, "Move Pane Left");
        assert!(message.starts_with("The panes don't fit that way."));
        run(&mut shell, C::ToggleBottomDrawer);
        for (cmd, refused) in [(C::MovePaneLeft, true), (C::EqualizeAllPanes, false)] {
            assert_eq!(said(&shell, cmd).is_some(), refused, "{cmd:?}");
        }
    }

    #[test]
    fn a_float_over_the_panes_refuses_what_needs_them_and_a_tool_says_nothing_of_a_navigation() {
        let mut shell = shell();
        let over = |shell: &Shell, cmd, pane| {
            let float = OpenFloat {
                pane,
                name: "Git".into(),
            };
            refusal(shell, &Action::Command(cmd), rect(), Some(float)).map(|n| n.title)
        };
        assert_eq!(
            over(&shell, C::SplitVertical, false).as_deref(),
            Some("Tool Float")
        );
        assert_eq!(
            over(&shell, C::NavLeft, true).as_deref(),
            Some("Float Pane")
        );
        assert_eq!(over(&shell, C::NavLeft, false), None);
        assert_eq!(over(&shell, C::NewTab, false), None);
        shell.sidebar_cursor = Some(0);
        let leaves = over(&shell, C::NavRight, true);
        assert_eq!(leaves, None, "it leaves the sidebar");
    }
}
