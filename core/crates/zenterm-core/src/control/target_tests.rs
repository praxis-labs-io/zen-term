use super::*;
use ControlErrorCode as Code;
use std::collections::HashMap;

fn terminal(token: i64, name: &str, own: bool) -> TargetPane {
    TargetPane {
        token: Some(token),
        address: Some(format!("t{token}")),
        name: Some(name.to_string()),
        started_by_caller: own,
        page: None,
    }
}

fn page(token: i64, name: &str, own: bool) -> TargetPane {
    TargetPane {
        address: None,
        page: Some(PageOwner::default()),
        ..terminal(token, name, own)
    }
}

fn opened_by(opener: i64, agent: &str) -> Option<PageOwner> {
    Some(PageOwner {
        agent: Some(agent.to_string()),
        opener: Some(opener),
    })
}

fn named(name: &str) -> PaneAddress {
    PaneAddress::Name(name.to_string())
}

fn refusal(code: Code, message: &str) -> ControlError {
    ControlError::new(code, message)
}

fn reach(caller: i64, agent: Option<&str>, parents: &[(i64, i64)]) -> PageReach {
    PageReach {
        caller,
        agent: agent.map(str::to_string),
        parents: HashMap::from_iter(parents.iter().copied()),
    }
}

#[test]
fn a_name_reaches_the_callers_own_pane_then_the_only_pane_with_it() {
    let panes = [
        terminal(1, "review", false),
        terminal(2, "review", true),
        terminal(3, "index", false),
    ];
    assert_eq!(pane_target(&named("review"), &panes, false), Ok(1));
    assert_eq!(pane_target(&named("index"), &panes, false), Ok(2));
    assert_eq!(pane_target(&named("t1"), &panes, false), Ok(0));
    assert_eq!(pane_target(&PaneAddress::Token(3), &panes, false), Ok(2));
    assert_eq!(
        pane_target(&named("missing"), &panes, false),
        Err(refusal(Code::NotFound, "There is no pane named missing."))
    );
    assert_eq!(
        pane_target(&PaneAddress::Token(9), &panes, false),
        Err(refusal(Code::NotFound, "There is no pane 9."))
    );
}

#[test]
fn a_name_or_token_several_panes_have_is_ambiguous() {
    let panes = [terminal(1, "review", false), terminal(2, "review", false)];
    assert_eq!(
        pane_target(&named("review"), &panes, false),
        Err(refusal(Code::Ambiguous, "2 panes are named review."))
    );
    let mut away = terminal(1, "index", false);
    away.address = Some("air/t1".to_string());
    assert_eq!(
        pane_target(&PaneAddress::Token(1), &[panes[0].clone(), away], false),
        Err(refusal(
            Code::Ambiguous,
            "2 panes are pane 1: t1, air/t1. Name one by its address."
        ))
    );
}

#[test]
fn a_close_a_send_keys_and_an_interrupt_find_by_name_only_a_pane_the_caller_started() {
    let others = [terminal(1, "review", false), terminal(2, "index", true)];
    let refused = refusal(
        Code::Refused,
        "You started no pane named review. Pane t1 has that name. Name it by its address.",
    );
    assert_eq!(
        pane_target(&named("review"), &others, true),
        Err(refused.clone())
    );
    assert_eq!(pane_target(&named("review"), &others, false), Ok(0));
    assert_eq!(pane_target(&named("index"), &others, true), Ok(1));
    for address in [named("t1"), PaneAddress::Token(1)] {
        assert_eq!(pane_target(&address, &others, true), Ok(0));
    }
    let two = [
        terminal(1, "review", false),
        terminal(3, "review", false),
        terminal(4, "review", false),
    ];
    assert_eq!(
        pane_target(&named("review"), &two, true),
        Err(refusal(
            Code::Refused,
            "You started no pane named review. Panes t1, t3 and t4 have that name. Name one by its address."
        ))
    );
    assert_eq!(
        pane_target(&named("missing"), &two, true),
        Err(refusal(Code::NotFound, "There is no pane named missing."))
    );
}

#[test]
fn the_callers_own_page_never_lends_its_name_to_another_callers_pane() {
    let refused = refusal(
        Code::Refused,
        "You started no terminal named review. Pane t1 has that name. Name it by its address.",
    );
    let beside_a_terminal = [terminal(1, "review", false), page(50, "review", true)];
    assert_eq!(
        pane_target(&named("review"), &beside_a_terminal, true),
        Err(refused)
    );
    assert_eq!(
        pane_target(&named("review"), &[page(50, "review", true)], true),
        Err(refusal(Code::NotFound, "There is no pane named review."))
    );
}

#[test]
fn a_close_finds_by_name_only_a_page_the_caller_opened() {
    let panes = [page(50, "docs", false), page(51, "notes", true)];
    let refused = |command, address| page_target_refusal(command, &address, &panes, None, None);
    let close = ControlCommand::PaneClose;
    assert_eq!(
        refused(close, named("docs")),
        Some(refusal(
            Code::Refused,
            "You started no pane named docs. Pane 50 has that name. Name it by its address."
        ))
    );
    assert_eq!(refused(close, PaneAddress::Token(50)), None);
    assert_eq!(refused(close, named("notes")), None);
    assert_eq!(refused(ControlCommand::PageRead, named("docs")), None);
}

#[test]
fn a_name_two_of_the_callers_own_panes_have_is_ambiguous_for_every_command() {
    let panes = [
        terminal(1, "review", true),
        terminal(2, "review", true),
        terminal(3, "review", false),
    ];
    let both = refusal(
        Code::Ambiguous,
        "2 of your panes are named review: t1 and t2. Name one by its address.",
    );
    for only_callers in [true, false] {
        assert_eq!(
            pane_target(&named("review"), &panes, only_callers),
            Err(both.clone())
        );
        assert_eq!(pane_target(&named("t2"), &panes, only_callers), Ok(1));
    }
    let panes = [terminal(1, "docs", true), page(50, "docs", true)];
    for &command in PAGE_COMMANDS {
        assert_eq!(
            page_target_refusal(command, &named("docs"), &panes, None, None),
            Some(refusal(
                Code::Ambiguous,
                "2 of your panes are named docs: t1 and 50. Name one by its address."
            ))
        );
    }
}

#[test]
fn a_name_that_is_another_terminals_address_is_ambiguous() {
    let panes = [terminal(1, "t2", true), terminal(2, "index", false)];
    let both = refusal(
        Code::Ambiguous,
        "t2 is the name of pane 1 and the address of pane 2.",
    );
    assert_eq!(pane_target(&named("t2"), &panes, false), Err(both.clone()));
    let panes = [page(1, "t2", true), terminal(2, "index", false)];
    let refused = |command| page_target_refusal(command, &named("t2"), &panes, None, None);
    assert_eq!(refused(ControlCommand::PaneClose), Some(both.clone()));
    assert_eq!(refused(ControlCommand::PaneFocus), Some(both));
    assert_eq!(refused(ControlCommand::PageOpen), None);
    let itself = [terminal(2, "t2", false)];
    assert_eq!(pane_target(&named("t2"), &itself, false), Ok(0));
}

#[test]
fn a_relayed_callers_address_names_a_terminal_on_its_own_machine() {
    let mut there = terminal(2, "index", false);
    there.address = Some("air/t2".to_string());
    let panes = [page(1, "t2", true), there, page(3, "t4", true)];
    let refused = |name: &str, machine| {
        let close = ControlCommand::PaneClose;
        page_target_refusal(close, &named(name), &panes, None, machine).map(|error| error.code)
    };
    assert_eq!(refused("t2", Some("air")), Some(Code::Ambiguous));
    assert_eq!(refused("t2", None), None);
    assert_eq!(refused("t4", Some("air")), None);
}

#[test]
fn a_page_answers_to_a_name_no_terminal_has_unless_the_page_is_the_callers() {
    let find = |panes: &[TargetPane]| {
        page_target(ControlCommand::PaneFocus, &named("preview"), panes, None)
    };
    assert_eq!(find(&[page(1, "preview", false)]), Some(0));
    assert_eq!(
        find(&[page(1, "preview", false), page(2, "preview", true)]),
        Some(1)
    );
    assert_eq!(
        find(&[page(1, "preview", false), terminal(2, "preview", false)]),
        None
    );
    assert_eq!(
        find(&[terminal(2, "preview", true), page(1, "preview", true)]),
        Some(1)
    );
    assert_eq!(find(&[terminal(2, "preview", true)]), None);
}

#[test]
fn a_page_the_caller_cannot_reach_gives_way_to_one_it_can_and_is_refused_alone() {
    let mut theirs = page(1, "docs", false);
    theirs.page = opened_by(8, "b");
    let mut helpers = page(2, "docs", false);
    helpers.page = opened_by(6, "a");
    let reach = reach(5, Some("a"), &[(6, 5)]);
    let panes = [theirs, helpers];
    let read = ControlCommand::PageRead;
    let docs = named("docs");
    assert_eq!(page_target(read, &docs, &panes, Some(&reach)), Some(1));
    assert_eq!(
        page_target_refusal(read, &docs, &panes, Some(&reach), None),
        None
    );
    let alone = &panes[..1];
    let refused = refusal(
        Code::NotFound,
        "You can use only pages you or your helpers opened.",
    );
    for address in [docs, PaneAddress::Token(1)] {
        assert_eq!(
            page_target_refusal(read, &address, alone, Some(&reach), None),
            Some(refused.clone())
        );
        assert_eq!(page_target_refusal(read, &address, alone, None, None), None);
    }
}

#[test]
fn an_agent_reaches_its_own_pages_and_its_descendants_pages() {
    let reach = reach(
        5,
        Some("server/t3"),
        &[(6, 5), (7, 6), (5, 3), (8, 9), (9, 8)],
    );
    let refused = |command, agent: Option<&str>, opener| {
        let owner = PageOwner {
            agent: agent.map(str::to_string),
            opener,
        };
        page_reach_refusal(command, &owner, &reach).map(|error| error.code)
    };
    for &command in PAGE_COMMANDS {
        let agent = Some("server/t3");
        assert_eq!(refused(command, agent, Some(5)), None);
        assert_eq!(refused(command, agent, Some(7)), None);
        for opener in [Some(3), Some(8), None] {
            assert_eq!(refused(command, agent, opener), Some(Code::NotFound));
        }
        for agent in [Some("server/t6"), None] {
            assert_eq!(refused(command, agent, Some(5)), Some(Code::NotFound));
        }
    }
    assert_eq!(refused(ControlCommand::PaneFocus, None, Some(3)), None);
    assert_eq!(refused(ControlCommand::PageOpen, None, None), None);
}

#[test]
fn an_app_that_cannot_tell_agents_holds_a_pane_to_the_pages_at_or_below_it() {
    let reach = reach(3, None, &[(7, 3), (3, 1)]);
    let refused = |opener| {
        let owner = opened_by(opener, "server/t3").unwrap();
        page_reach_refusal(ControlCommand::PageNavigate, &owner, &reach).is_some()
    };
    assert!(!refused(3));
    assert!(!refused(7));
    assert!(refused(1));
}

#[test]
fn a_relayed_caller_opens_a_page_beside_itself_and_reaches_only_the_pages_it_opened() {
    let pane = Some(PaneAddress::Token(8));
    let code = |command, pane: &Option<PaneAddress>, own| {
        relayed_refusal(command, pane.as_ref(), own).map(|error| error.code)
    };
    assert_eq!(code(ControlCommand::PageOpen, &None, false), None);
    assert_eq!(
        code(ControlCommand::PageOpen, &pane, false),
        Some(Code::Refused)
    );
    for &command in PAGE_COMMANDS {
        assert_eq!(code(command, &pane, true), None);
        assert_eq!(code(command, &pane, false), Some(Code::NotFound));
        assert_eq!(code(command, &None, true), Some(Code::NotFound));
    }
    let others = ControlCommand::ALL
        .iter()
        .filter(|c| **c != ControlCommand::PageOpen && !PAGE_COMMANDS.contains(c));
    for &command in others {
        assert_eq!(code(command, &pane, true), Some(Code::Refused));
    }
}

#[test]
fn a_tab_answers_to_its_address_alone() {
    let tabs = [
        TargetTab { window: 1, tab: 3 },
        TargetTab { window: 2, tab: 4 },
    ];
    assert_eq!(tab_target("w2.t4", &tabs), Ok(1));
    assert_eq!(
        tab_target("w1.t4", &tabs),
        Err(refusal(Code::NotFound, "There is no tab w1.t4."))
    );
    assert_eq!(
        tab_target("docs", &tabs),
        Err(refusal(
            Code::BadRequest,
            "docs is not a tab address like w1.t3."
        ))
    );
}

#[test]
fn a_workspace_answers_to_its_title_or_its_folder_on_this_machine() {
    let open = |title: &str, folder: &str, is_elsewhere| TargetWorkspace {
        title: title.to_string(),
        folder: folder.to_string(),
        is_elsewhere,
    };
    let workspaces = [
        open("app", "/src/app", false),
        open("web", "/src/web", true),
        open("api", "/src/api", false),
        open("api", "/src/api-2", false),
    ];
    let find = |address: &str| workspace_target(address, address, &workspaces);
    assert_eq!(find("app"), Ok(0));
    assert_eq!(find("web"), Ok(1));
    assert_eq!(find("/src/web/../app/"), Ok(0));
    assert_eq!(
        find("/src/web"),
        Err(refusal(Code::NotFound, "No workspace is open at /src/web."))
    );
    assert_eq!(
        find("api"),
        Err(refusal(Code::Ambiguous, "api names 2 open workspaces."))
    );
    assert_eq!(
        workspace_target("/private/src/app", "/src/app", &workspaces),
        Ok(0)
    );
}

#[test]
fn a_close_outside_a_pane_names_its_target() {
    let close = ControlCommand::TabClose;
    assert_eq!(
        unnamed_close_refusal(close, false, false),
        Some(refusal(
            Code::BadRequest,
            "Name the tab to close: outside a pane, zen has no tab of its own."
        ))
    );
    assert_eq!(unnamed_close_refusal(close, true, false), None);
    assert_eq!(unnamed_close_refusal(close, false, true), None);
    assert_eq!(
        unnamed_close_refusal(ControlCommand::PaneFocus, false, false),
        None
    );
}
