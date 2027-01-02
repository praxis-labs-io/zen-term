use super::*;
use crate::commands::CommandId;
use crate::config::ToastDismissal::{Auto, Off, Sticky};
use crate::panes::Direction;

fn arrive(id: i64) -> NoticePileChange {
    NoticePileChange::Arrive {
        id,
        dismissible: true,
        counts_down: true,
    }
}

fn pile(changes: impl IntoIterator<Item = NoticePileChange>) -> NoticePile {
    changes
        .into_iter()
        .fold(NoticePile::default(), notice_pile_changed)
}

#[test]
fn the_newest_notice_is_in_front_and_two_plates_stand_behind_it_at_most() {
    let view = pile((1..=5).map(arrive)).view();
    assert_eq!(view.order, [5, 4, 3, 2, 1]);
    assert_eq!(view.depth, 2);
    assert_eq!(pile([arrive(1)]).view().depth, 0);
}

#[test]
fn a_notice_brought_forward_is_in_front_of_newer_ones_unless_it_is_leaving() {
    let mut pile = pile([arrive(1), arrive(2), arrive(3)]);
    pile.apply(NoticePileChange::BringForward { id: 1 });
    assert_eq!(pile.view().order, [1, 3, 2]);
    pile.apply(NoticePileChange::Leave { id: 3 });
    pile.apply(NoticePileChange::BringForward { id: 3 });
    assert_eq!(pile.view().order, [1, 2]);
}

#[test]
fn only_the_front_notice_counts_down_and_only_while_it_is_watched() {
    let mut pile = pile([arrive(1), arrive(2)]);
    assert_eq!(pile.counting(true), Some(2));
    assert_eq!(pile.counting(false), None);
    pile.apply(NoticePileChange::Leave { id: 1 });
    assert_eq!(pile.counting(true), Some(2), "a covered one left");
    pile.apply(NoticePileChange::Leave { id: 2 });
    assert_eq!(pile.counting(true), None);
}

#[test]
fn a_notice_that_stays_holds_the_one_behind_it() {
    let mut pile = pile([arrive(1)]);
    pile.apply(NoticePileChange::Arrive {
        id: 2,
        dismissible: true,
        counts_down: false,
    });
    assert_eq!(pile.counting(true), None);
    pile.apply(NoticePileChange::Leave { id: 2 });
    assert_eq!(pile.counting(true), Some(1));
}

#[test]
fn an_unfolded_pile_counts_nothing_down_and_folds_when_one_notice_is_left() {
    let mut pile = pile([arrive(1), NoticePileChange::Unfold]);
    assert!(!pile.unfolded, "one notice is not a list");
    pile.apply(arrive(2));
    pile.apply(NoticePileChange::Unfold);
    assert!(pile.unfolded);
    assert_eq!(pile.counting(true), None);
    pile.apply(NoticePileChange::Leave { id: 1 });
    assert!(!pile.unfolded);
    assert_eq!(pile.counting(true), Some(2));
}

#[test]
fn dismissing_takes_the_oldest_first_and_passes_by_one_its_buttons_must_answer() {
    let mut pile = pile([NoticePileChange::Arrive {
        id: 1,
        dismissible: false,
        counts_down: false,
    }]);
    pile.apply(arrive(2));
    pile.apply(arrive(3));
    assert_eq!(pile.view().dismissible, [2, 3]);
    pile.apply(NoticePileChange::Leave { id: 2 });
    assert_eq!(pile.view().dismissible, [3]);
    pile.apply(NoticePileChange::Remove { id: 2 });
    assert_eq!(pile.notices.len(), 2);
}

#[test]
fn the_same_notice_is_refused_for_three_seconds() {
    assert!(notice_repeats(true, 2.9));
    assert!(!notice_repeats(true, 3.0));
    assert!(!notice_repeats(false, 0.0));
}

#[test]
fn each_cause_follows_its_own_setting() {
    let card = |cause| notice_card_dismissal(cause, Sticky, Auto, false, false);
    assert_eq!(card(NoticeCardCause::Ask), Some(Sticky));
    assert_eq!(card(NoticeCardCause::TurnEnd), Some(Sticky));
    assert_eq!(card(NoticeCardCause::Completed), Some(Auto));
}

#[test]
fn a_finished_turn_never_replaces_an_ask_whose_card_is_up_or_off() {
    let turn_end = |attention, asking, card_up| {
        notice_card_dismissal(NoticeCardCause::TurnEnd, attention, Off, asking, card_up)
    };
    assert_eq!(turn_end(Auto, true, true), None);
    assert_eq!(turn_end(Off, true, false), None);
    assert_eq!(turn_end(Auto, true, false), Some(Auto), "its card ran out");
    assert_eq!(turn_end(Auto, false, true), Some(Auto));
}

#[test]
fn the_desktop_hears_only_while_the_person_is_in_another_app() {
    assert!(notice_reaches_desktop(false, true));
    assert!(!notice_reaches_desktop(true, true));
    assert!(!notice_reaches_desktop(false, false));
}

#[test]
fn a_card_names_its_workspace_only_among_several_and_what_in_the_tab_asks() {
    let title = |count| notice_card_title("build".into(), "zen-term".into(), count);
    assert_eq!(title(1), "build");
    assert_eq!(title(2), "zen-term: build");
    assert_eq!(notice_card_tail(NoticeCardPlace::Pane), None);
    assert_eq!(
        notice_card_tail(NoticeCardPlace::ToolFloat {
            title: "Lazygit".into()
        }),
        Some(": Lazygit".into())
    );
}

#[test]
fn a_command_says_how_it_ended_and_a_stop_is_not_a_crash() {
    let end = |code, seconds| {
        let end = notice_command_end(code, seconds);
        (end.message, end.variant, end.crashed, end.long)
    };
    let (positive, warning) = (NoticeVariant::Positive, NoticeVariant::Warning);
    assert_eq!(
        end(Some(0), 252.4),
        ("Finished in 4m 12s.".into(), positive, false, true)
    );
    assert_eq!(
        end(None, 9.9),
        ("Finished in 10s.".into(), positive, false, false)
    );
    assert_eq!(
        end(Some(1), 3_725.0),
        ("Exited 1 after 1h 2m 5s.".into(), warning, true, true)
    );
    assert_eq!(
        end(Some(130), 12.0),
        ("Stopped after 12s.".into(), warning, false, true)
    );
}

#[test]
fn a_blocked_focus_says_how_to_show_a_hidden_sidebar_on_the_left() {
    let hint = |direction, shown| notice_sidebar_hint(direction, shown, Some("⌘⇧E".into()));
    assert_eq!(hint(Direction::Left, true), None);
    assert_eq!(hint(Direction::Right, false), None);
    let notice = notice_no_pane(
        "Focus Pane Left".into(),
        Direction::Left,
        hint(Direction::Left, false),
    );
    assert_eq!(
        notice.message,
        "No pane left to focus\nPress ⌘⇧E to show the sidebar."
    );
    assert_eq!(notice_sidebar_hint(Direction::Left, false, None), None);
}

#[test]
fn focus_mode_names_its_shortcut_and_what_it_blocks_and_lets_the_rest_run() {
    let blocks =
        |command| notice_focus_mode_blocks(command, Some("⌘⏎".into())).map(|notice| notice.message);
    assert_eq!(
        blocks(CommandId::SplitBestFit).unwrap(),
        "Exit Focus Mode (⌘⏎) to split."
    );
    assert_eq!(blocks(CommandId::NavUp), blocks(CommandId::NavLeft));
    assert_eq!(blocks(CommandId::ToggleFocusMode), None);
}

#[test]
fn a_command_that_needs_the_panes_is_refused_over_a_float() {
    for (command, over) in [
        (CommandId::ClosePane, OverFloat::ClosesFloat),
        (CommandId::ToggleRightDrawer, OverFloat::Refused),
        (CommandId::ToggleCommandPalette, OverFloat::HidesFloat),
        (CommandId::NewTab, OverFloat::Runs),
        (CommandId::ReloadConfig, OverFloat::Ignored),
    ] {
        assert_eq!(command_over_float(command), over);
    }
}

#[test]
fn a_refused_change_names_the_size_each_pane_needs() {
    let notice = notice_rearrange_refused("Flip".into(), NoticeRearrangeRefusal::TooSmall);
    assert_eq!(
        notice.message,
        "The panes don't fit that way.\nEach needs 240 × 160 pt."
    );
}

#[test]
fn an_agent_in_another_window_comes_before_one_that_is_offline() {
    let title = |elsewhere, offline| notice_nothing_waiting(elsewhere, offline).title;
    assert_eq!(title(true, true), "Waiting in Another Window");
    assert_eq!(title(false, true), "Waiting Agent Is Offline");
    assert_eq!(title(false, false), "Nothing Is Waiting");
}

#[test]
fn a_font_size_shows_a_fraction_only_when_it_has_one() {
    assert_eq!(notice_font_size(14.0), "14pt");
    assert_eq!(notice_font_size(14.5), "14.5pt");
}
