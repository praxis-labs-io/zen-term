use super::{
    ControlArgs, Drawer, PageViewport, PaneDirection, PaneExtent, page_open_args_refusal,
    page_place::{
        PageContainer, PagePlaceRefusal, PageReplacementFacts, page_open_refusal,
        page_replacement_refusal,
    },
};

const CONTAINERS: [PageContainer; 3] = [
    PageContainer::BottomDrawer,
    PageContainer::RightDrawer,
    PageContainer::Scratch,
];
const SHELL: i64 = 31;
const NEIGHBOR: i64 = 5;

fn terminal(container: PageContainer) -> PageReplacementFacts {
    PageReplacementFacts {
        container,
        held: SHELL,
        holds_page: false,
        opener: None,
        caller: Some(NEIGHBOR),
        caller_is_remote: false,
        names_pane: false,
        reach_refuses: false,
        in_callers_tab: true,
        force: false,
        needs_force: false,
    }
}

fn page(container: PageContainer, opener: i64) -> PageReplacementFacts {
    PageReplacementFacts {
        held: 40,
        holds_page: true,
        opener: Some(opener),
        ..terminal(container)
    }
}

fn refused(code: &str, message: &str) -> Option<PagePlaceRefusal> {
    Some(PagePlaceRefusal::Refused {
        code: code.into(),
        message: message.into(),
    })
}

#[test]
fn an_idle_shell_gives_way_and_a_running_program_only_with_force() {
    for container in CONTAINERS {
        assert_eq!(page_replacement_refusal(terminal(container)), None);
        let busy = PageReplacementFacts {
            needs_force: true,
            ..terminal(container)
        };
        assert_eq!(
            page_replacement_refusal(busy.clone()),
            Some(PagePlaceRefusal::ProgramRuns)
        );
        assert_eq!(
            page_replacement_refusal(PageReplacementFacts {
                force: true,
                ..busy
            }),
            None
        );
    }
}

#[test]
fn the_callers_own_pane_never_gives_way() {
    for container in CONTAINERS {
        for force in [false, true] {
            let own = PageReplacementFacts {
                caller: Some(SHELL),
                force,
                ..terminal(container)
            };
            let message = if container == PageContainer::Scratch {
                "This pane is in Scratch, so a page there would end it. Open the page in a drawer."
                    .to_string()
            } else {
                format!(
                    "This pane is {}, so a page there would end it. Open the page in the other drawer.",
                    container.name()
                )
            };
            assert_eq!(page_replacement_refusal(own), refused("refused", &message));
        }
    }
}

#[test]
fn outside_a_pane_what_it_holds_gives_way_only_to_a_named_panes_tab() {
    for container in CONTAINERS {
        for held in [terminal(container), page(container, NEIGHBOR)] {
            let unnamed = PageReplacementFacts {
                caller: None,
                ..held.clone()
            };
            let message = format!(
                "A page in {} would replace what it holds. Name a pane of the tab with --pane: outside a pane, zen \
                 has no tab of its own.",
                container.name()
            );
            assert_eq!(
                page_replacement_refusal(unnamed.clone()),
                refused("bad_request", &message)
            );
            let named = PageReplacementFacts {
                names_pane: true,
                ..unnamed
            };
            assert_eq!(page_replacement_refusal(named), None);
        }
    }
}

#[test]
fn from_another_machine_only_a_page_its_pane_opened_gives_way() {
    for container in CONTAINERS {
        let message = format!(
            "From another machine, a page replaces only a page its pane opened, and {} holds another pane.",
            container.name()
        );
        for held in [terminal(container), page(container, 6)] {
            let remote = PageReplacementFacts {
                caller_is_remote: true,
                ..held
            };
            assert_eq!(
                page_replacement_refusal(remote),
                refused("refused", &message)
            );
        }
        let own = PageReplacementFacts {
            caller_is_remote: true,
            ..page(container, NEIGHBOR)
        };
        assert_eq!(page_replacement_refusal(own), None);
    }
}

#[test]
fn a_caller_replaces_only_a_page_it_reaches_and_learns_of_another_only_in_its_own_tab() {
    for container in CONTAINERS {
        let flag = if container == PageContainer::Scratch {
            "--scratch"
        } else {
            "--drawer"
        };
        let others = PageReplacementFacts {
            reach_refuses: true,
            ..page(container, 6)
        };
        let message = format!(
            "A page this pane can't replace holds {}. Open yours with --tab in place of {flag}.",
            container.name()
        );
        assert_eq!(
            page_replacement_refusal(others.clone()),
            refused("refused", &message)
        );
        let hidden = PageReplacementFacts {
            in_callers_tab: false,
            ..others
        };
        assert_eq!(
            page_replacement_refusal(hidden),
            refused("not_found", "No page answers to that address.")
        );
        assert_eq!(page_replacement_refusal(page(container, NEIGHBOR)), None);
    }
}

fn opened(args: ControlArgs) -> Option<String> {
    let args = ControlArgs {
        address: Some("localhost:3000".into()),
        ..args
    };
    page_open_refusal(&args).map(|error| {
        assert_eq!(error.code.wire_name(), "bad_request");
        error.message
    })
}

#[test]
fn a_drawer_takes_no_other_place_or_size() {
    let drawer = || ControlArgs {
        drawer: Some(Drawer::Right),
        ..ControlArgs::default()
    };
    for args in [
        ControlArgs {
            dir: Some(PaneDirection::Right),
            ..drawer()
        },
        ControlArgs {
            new_tab: Some(true),
            ..drawer()
        },
        ControlArgs {
            width: Some(PaneExtent::Fraction(0.5)),
            ..drawer()
        },
        ControlArgs {
            height: Some(PaneExtent::Fraction(0.5)),
            ..drawer()
        },
    ] {
        assert_eq!(
            opened(args).as_deref(),
            Some(
                "page.open takes drawer without dir, new_tab, float, width or height: a drawer keeps its edge's size."
            )
        );
    }
    assert_eq!(opened(drawer()), None);
}

#[test]
fn scratch_takes_no_other_place_or_size() {
    let scratch = || ControlArgs {
        scratch: Some(true),
        ..ControlArgs::default()
    };
    for args in [
        ControlArgs {
            dir: Some(PaneDirection::Right),
            ..scratch()
        },
        ControlArgs {
            new_tab: Some(true),
            ..scratch()
        },
        ControlArgs {
            float: Some(true),
            ..scratch()
        },
        ControlArgs {
            drawer: Some(Drawer::Right),
            ..scratch()
        },
        ControlArgs {
            width: Some(PaneExtent::Fraction(0.5)),
            ..scratch()
        },
    ] {
        let message = opened(args).unwrap();
        assert!(
            message.starts_with("page.open takes scratch without")
                || message.starts_with("page.open takes float without")
                || message.starts_with("page.open takes drawer without"),
            "{message}"
        );
    }
    assert_eq!(
        opened(ControlArgs {
            dir: Some(PaneDirection::Right),
            ..scratch()
        })
        .as_deref(),
        Some(
            "page.open takes scratch without dir, new_tab, drawer, float, width or height: Scratch keeps its own size."
        )
    );
    assert_eq!(opened(scratch()), None);
}

#[test]
fn a_viewport_or_a_float_names_its_own_size() {
    let viewport = ControlArgs {
        viewport: Some(PageViewport::Fill),
        dir: Some(PaneDirection::Right),
        ..ControlArgs::default()
    };
    assert!(
        opened(viewport)
            .unwrap()
            .starts_with("page.open takes viewport without")
    );
    let float = ControlArgs {
        float: Some(true),
        wait_for: Some("Done".into()),
        ..ControlArgs::default()
    };
    assert_eq!(
        opened(float).as_deref(),
        Some("A page float waits for its URL with page.wait.")
    );
}

#[test]
fn page_open_needs_an_address_and_reads_its_arguments_as_the_wire_writes_them() {
    assert_eq!(
        page_open_refusal(&ControlArgs::default())
            .map(|e| e.message)
            .as_deref(),
        Some("page.open needs an address.")
    );
    assert_eq!(
        page_open_args_refusal(br#"{"address":"a.html","drawer":"right","new_tab":true}"#.to_vec()),
        refused(
            "bad_request",
            "page.open takes drawer without dir, new_tab, float, width or height: a drawer keeps its edge's size."
        )
    );
    assert_eq!(
        page_open_args_refusal(br#"{"address":"a.html","scratch":true}"#.to_vec()),
        None
    );
}
