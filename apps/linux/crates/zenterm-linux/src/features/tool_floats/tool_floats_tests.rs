use super::*;

#[test]
fn only_gits_own_words_put_a_folder_outside_a_repository_as_on_the_mac() {
    let ran = |code, stdout: &str, stderr: &str| Ran {
        code,
        stdout: stdout.into(),
        stderr: stderr.into(),
    };
    let root = ran(0, "/work/app\n", "");
    assert_eq!(repo(Some(&root)), Repo::Root("/work/app".into()));
    let outside = "fatal: not a git repository (or any of the parent directories): .git\n";
    assert_eq!(repo(Some(&ran(128, "", outside))), Repo::Outside);
    let gone = "fatal: cannot change to '/gone': No such file or directory\n";
    assert_eq!(repo(Some(&ran(128, "", gone))), Repo::Outside);
    let dubious = "fatal: detected dubious ownership in repository at '/work/app'\n";
    assert_eq!(
        repo(Some(&ran(128, "", dubious))),
        Repo::Unknown,
        "another refusal opens the float"
    );
    let no_git = "env: 'git': No such file or directory\n";
    assert_eq!(repo(Some(&ran(127, "", no_git))), Repo::Unknown);
    assert_eq!(repo(None), Repo::Unknown);
    assert_eq!(
        repo_probe("/work/app")[..4],
        ["env", "LC_ALL=C", "git", "-C"].map(String::from)
    );
}

fn float(id: &str, command: &str, persist: FloatPersistence) -> ConfigFloat {
    ConfigFloat {
        id: id.into(),
        order: 0,
        title: id[..1].to_uppercase() + &id[1..],
        icon: "square.on.square".into(),
        command: command.into(),
        dir: None,
        width_fraction: 0.85,
        height_fraction: 0.85,
        requires_git_repo: false,
        persist,
        key: "ctrl+shift+g".into(),
        shows_in_toolbar: true,
    }
}

fn here(cwd: &str) -> Place {
    Place {
        machine: None,
        machine_name: "desk".into(),
        cwd: Some(cwd.into()),
    }
}

fn air(cwd: &str) -> Place {
    Place {
        machine: Some("core-air".into()),
        machine_name: "air".into(),
        cwd: Some(cwd.into()),
    }
}

fn counter() -> impl FnMut() -> i64 {
    let mut next = 100;
    move || {
        next += 1;
        next
    }
}

fn opened(step: Step) -> Opened {
    match step {
        Step::Opened(opened) => *opened,
        other => panic!("expected the float to show, got {other:?}"),
    }
}

fn probed(step: Step) -> Probe {
    match step {
        Step::Probe(probe) => probe,
        other => panic!("expected checks, got {other:?}"),
    }
}

fn settled(settled: Settled) -> Opened {
    match settled {
        Settled::Opened(opened) => *opened,
        other => panic!("expected the float to show, got {other:?}"),
    }
}

#[test]
fn a_float_that_persists_for_nothing_ends_when_its_shortcut_hides_it() {
    let (mut floats, mut mint) = (ToolFloats::default(), counter());
    let btop = float("btop", "btop", FloatPersistence::Ephemeral);
    let first = opened(floats.toggle(&btop, here("/work"), 1, &mut mint));
    let launch = first.launch.expect("a new terminal");
    assert_eq!(launch.cwd.as_deref(), Some("/work"));
    assert!(floats.shows("btop"));
    let Step::Hid(hid) = floats.toggle(&btop, here("/work"), 1, &mut mint) else {
        panic!("the shortcut hides it")
    };
    assert_eq!(hid.pane, first.pane);
    assert_eq!(hid.ended.map(|live| live.pane), Some(first.pane));
    assert!(floats.all().is_empty());
    let again = opened(floats.toggle(&btop, here("/work"), 1, &mut mint));
    assert_ne!(again.pane, first.pane);
    assert!(again.launch.is_some());
}

#[test]
fn a_float_that_persists_for_the_window_comes_back_running_on_any_tab() {
    let (mut floats, mut mint) = (ToolFloats::default(), counter());
    let yazi = float("yazi", "yazi", FloatPersistence::Window);
    let first = opened(floats.toggle(&yazi, here("/work"), 1, &mut mint));
    let Step::Hid(hid) = floats.toggle(&yazi, here("/work"), 1, &mut mint) else {
        panic!("the shortcut hides it")
    };
    assert_eq!(hid.ended, None);
    assert!(floats.runs_hidden("yazi"));
    let back = opened(floats.toggle(&yazi, here("/elsewhere"), 2, &mut mint));
    assert_eq!(back.pane, first.pane);
    assert_eq!(back.launch, None);
    assert_eq!(
        floats.shown(),
        Some(Shown {
            pane: first.pane,
            tab: 2
        })
    );
    assert!(!floats.runs_hidden("yazi"));
}

#[test]
fn a_float_that_persists_for_its_folder_is_kept_there_and_starts_anew_elsewhere() {
    let (mut floats, mut mint) = (ToolFloats::default(), counter());
    let lazygit = float("lazygit", "lazygit", FloatPersistence::Directory);
    let probe = probed(floats.toggle(&lazygit, here("/work/app/src"), 1, &mut mint));
    assert!(probe.git);
    assert_eq!(probe.cwd.as_deref(), Some("/work/app/src"));
    let root = Repo::Root("/work/app".into());
    assert_eq!(
        floats.lookup(probe.generation, &root),
        None,
        "this machine's float is left to its shell"
    );
    let first = settled(floats.settle(probe.generation, root.clone(), None, 1, &mut mint));
    assert!(first.launch.is_some());
    floats.hide();
    let probe = probed(floats.toggle(&lazygit, here("/work/app"), 1, &mut mint));
    let back = settled(floats.settle(probe.generation, root, None, 1, &mut mint));
    assert_eq!((back.pane, back.launch), (first.pane, None));
    floats.hide();
    let probe = probed(floats.toggle(&lazygit, here("/work/web"), 1, &mut mint));
    let other = Repo::Root("/work/web".into());
    let fresh = settled(floats.settle(probe.generation, other, None, 1, &mut mint));
    assert_ne!(fresh.pane, first.pane);
    assert_eq!(fresh.launch.unwrap().cwd.as_deref(), Some("/work/web"));
    assert_eq!(fresh.replaced.map(|live| live.pane), Some(first.pane));
    assert_eq!(floats.all().len(), 1);
}

#[test]
fn a_folder_outside_a_repository_anchors_a_folder_float_on_the_folder_itself() {
    let (mut floats, mut mint) = (ToolFloats::default(), counter());
    let notes = float("notes", "vim", FloatPersistence::Directory);
    let probe = probed(floats.toggle(&notes, here("/tmp/notes/./a/.."), 1, &mut mint));
    let shown = settled(floats.settle(probe.generation, Repo::Outside, None, 1, &mut mint));
    assert_eq!(
        floats.live(shown.pane).unwrap().anchor.as_deref(),
        Some("/tmp/notes")
    );
}

#[test]
fn the_command_runs_in_its_dir_here_and_in_the_panes_folder_on_another_machine() {
    let (mut floats, mut mint) = (ToolFloats::default(), counter());
    let mut btop = float("btop", "btop", FloatPersistence::Ephemeral);
    btop.dir = Some("/srv/logs".into());
    let launch = opened(floats.toggle(&btop, here("/work"), 1, &mut mint))
        .launch
        .unwrap();
    assert_eq!(
        (launch.cwd.as_deref(), launch.machine),
        (Some("/srv/logs"), None)
    );
    floats.hide();
    let probe = probed(floats.toggle(&btop, air("/Users/d/web"), 1, &mut mint));
    assert_eq!(probe.machine.as_deref(), Some("core-air"));
    assert_eq!(
        floats.lookup(probe.generation, &Repo::Unknown),
        lookup("btop")
    );
    let launch = settled(floats.settle(probe.generation, Repo::Unknown, Some(true), 1, &mut mint))
        .launch
        .unwrap();
    assert_eq!(launch.cwd.as_deref(), Some("/Users/d/web"));
    assert_eq!(launch.machine.as_deref(), Some("core-air"));
}

#[test]
fn a_git_float_outside_a_repository_refuses_in_the_macs_words() {
    let (mut floats, mut mint) = (ToolFloats::default(), counter());
    let mut lazygit = float("lazygit", "lazygit", FloatPersistence::Ephemeral);
    lazygit.requires_git_repo = true;
    let probe = probed(floats.toggle(&lazygit, here("/tmp"), 1, &mut mint));
    let refused = floats.settle(probe.generation, Repo::Outside, Some(true), 1, &mut mint);
    assert_eq!(
        refused,
        Settled::Refused(Notice {
            variant: NoticeVariant::Info,
            title: "Lazygit".into(),
            message:
                "This needs a Git repository. Run `git init` here, or open a folder that has one."
                    .into(),
        })
    );
    assert!(floats.all().is_empty());
    lazygit.dir = Some("/srv/plain".into());
    let probe = probed(floats.toggle(&lazygit, here("/tmp"), 1, &mut mint));
    let Settled::Refused(pinned) =
        floats.settle(probe.generation, Repo::Outside, Some(true), 1, &mut mint)
    else {
        panic!("a pinned folder outside a repository refuses")
    };
    assert_eq!(
        pinned.message,
        "This tool float is pinned to /srv/plain, which isn't a Git repository."
    );
    let probe = probed(floats.toggle(&lazygit, here("/tmp"), 1, &mut mint));
    let unknown = floats.settle(probe.generation, Repo::Unknown, Some(true), 1, &mut mint);
    assert!(
        matches!(unknown, Settled::Opened(_)),
        "a probe that could not run opens the float"
    );
}

#[test]
fn a_missing_program_is_named_by_its_file_before_any_repository_refusal() {
    let (mut floats, mut mint) = (ToolFloats::default(), counter());
    let mut lazygit = float(
        "lazygit",
        "/opt/bin/lazygit --debug",
        FloatPersistence::Ephemeral,
    );
    lazygit.requires_git_repo = true;
    let probe = probed(floats.toggle(&lazygit, air("/Users/d"), 1, &mut mint));
    let refused = floats.settle(probe.generation, Repo::Outside, Some(false), 1, &mut mint);
    assert_eq!(
        refused,
        Settled::MissingProgram(Notice {
            variant: NoticeVariant::Warning,
            title: "lazygit Isn't on air".into(),
            message: "Install it on air to use it in this workspace.".into(),
        })
    );
}

#[test]
fn only_another_machines_float_checks_its_program_and_a_kept_one_needs_no_check() {
    let (mut floats, mut mint) = (ToolFloats::default(), counter());
    let lazygit = float("lazygit", "lazygit", FloatPersistence::Directory);
    let probe = probed(floats.toggle(&lazygit, air("/Users/d/web"), 1, &mut mint));
    let root = Repo::Root("/Users/d/web".into());
    assert_eq!(floats.lookup(probe.generation, &root), lookup("lazygit"));
    settled(floats.settle(probe.generation, root.clone(), Some(true), 1, &mut mint));
    floats.hide();
    let probe = probed(floats.toggle(&lazygit, air("/Users/d/web/src"), 1, &mut mint));
    assert_eq!(floats.lookup(probe.generation, &root), None);
    let yazi = float("yazi", "yazi", FloatPersistence::Window);
    assert!(matches!(
        floats.toggle(&yazi, here("/work"), 1, &mut mint),
        Step::Opened(_)
    ));
}

#[test]
fn the_same_shortcut_takes_back_a_toggle_whose_checks_still_run() {
    let (mut floats, mut mint) = (ToolFloats::default(), counter());
    let lazygit = float("lazygit", "lazygit", FloatPersistence::Directory);
    let probe = probed(floats.toggle(&lazygit, here("/work"), 1, &mut mint));
    assert_eq!(
        floats.toggle(&lazygit, here("/work"), 1, &mut mint),
        Step::Cancelled
    );
    assert_eq!(floats.lookup(probe.generation, &Repo::Unknown), None);
    let late = floats.settle(
        probe.generation,
        Repo::Root("/work".into()),
        Some(true),
        1,
        &mut mint,
    );
    assert_eq!(late, Settled::Stale);
    assert!(floats.all().is_empty());
}

#[test]
fn one_float_shows_at_a_time_and_the_one_it_replaces_keeps_its_persist_value() {
    let (mut floats, mut mint) = (ToolFloats::default(), counter());
    let yazi = float("yazi", "yazi", FloatPersistence::Window);
    let btop = float("btop", "btop", FloatPersistence::Ephemeral);
    let kept = opened(floats.toggle(&yazi, here("/work"), 1, &mut mint)).pane;
    let swap = opened(floats.toggle(&btop, here("/work"), 1, &mut mint));
    assert_eq!(
        swap.hid,
        Some(Hid {
            pane: kept,
            ended: None
        })
    );
    let back = opened(floats.toggle(&yazi, here("/work"), 1, &mut mint));
    assert_eq!(back.pane, kept);
    let ended = back.hid.unwrap().ended.expect("btop persists for nothing");
    assert_eq!(ended.pane, swap.pane);
}

#[test]
fn a_kept_float_comes_back_at_the_size_and_title_the_config_now_gives() {
    let (mut floats, mut mint) = (ToolFloats::default(), counter());
    let btop = float("btop", "btop", FloatPersistence::Window);
    let first = opened(floats.toggle(&btop, here("/work"), 1, &mut mint));
    floats.hide();
    let resized = ConfigFloat {
        title: "Top".into(),
        height_fraction: 0.5,
        ..btop
    };
    let back = opened(floats.toggle(&resized, here("/work"), 1, &mut mint));
    assert_eq!((back.pane, back.launch), (first.pane, None));
    let live = &floats.live(first.pane).unwrap().float;
    assert_eq!((live.title.as_str(), live.height_fraction), ("Top", 0.5));
}

#[test]
fn a_config_that_drops_a_float_ends_it_and_a_changed_command_starts_anew() {
    let (mut floats, mut mint) = (ToolFloats::default(), counter());
    let yazi = float("yazi", "yazi", FloatPersistence::Window);
    let btop = float("btop", "btop", FloatPersistence::Window);
    let first = opened(floats.toggle(&yazi, here("/work"), 1, &mut mint)).pane;
    opened(floats.toggle(&btop, here("/work"), 1, &mut mint));
    let gone = floats.prune(&["yazi"]);
    assert_eq!(gone.len(), 1);
    assert_eq!(gone[0].float.id, "btop");
    assert_eq!(floats.shown(), None, "the shown float left the config");
    let changed = float("yazi", "yazi --debug", FloatPersistence::Window);
    let fresh = opened(floats.toggle(&changed, here("/work"), 1, &mut mint));
    assert_eq!(fresh.replaced.map(|live| live.pane), Some(first));
    assert!(fresh.launch.is_some());
}

#[test]
fn a_command_runs_in_the_accounts_login_shell_as_the_macs_unreported_shell_does() {
    let csh_login = CSH_LOGIN;
    let exec = |csh: &str, other: &str| {
        format!(
            r#"case "${{SHELL##*/}}" in csh|tcsh) exec "$SHELL" -f -c '{csh_login}{csh}';; fish) exec "$SHELL" -l -i -c '{other}';; nu|elvish|xonsh|pwsh|ion|rc) __zen_sh=/bin/sh;; *) __zen_sh=${{SHELL:-/bin/sh}};; esac; exec "$__zen_sh" -l -i -c '{other}'"#
        )
    };
    assert_eq!(
        lookup("lazygit").unwrap(),
        [
            "/bin/sh",
            "-c",
            &exec("which lazygit", "command -v lazygit")
        ]
    );
    assert_eq!(
        login_argv(&|_| "echo 'hi'".into())[2],
        exec(r"echo '\''hi'\''", r"echo '\''hi'\''")
    );
}

#[test]
fn a_float_here_that_exits_not_found_looks_its_program_up_and_names_it_only_when_missing() {
    let (mut floats, mut mint) = (ToolFloats::default(), counter());
    let npm = float("npm", "npm run dev", FloatPersistence::Ephemeral);
    let pane = opened(floats.toggle(&npm, here("/work"), 1, &mut mint)).pane;
    let live = floats.live(pane).unwrap().clone();
    assert_eq!(exit_lookup(&live, Some(127)), lookup("npm run dev"));
    assert_eq!(
        exit_lookup(&live, Some(1)),
        None,
        "another exit never looks it up"
    );
    assert_eq!(exit_lookup(&live, None), None);
    let ran = |code, stdout: &str| Ran {
        code,
        stdout: stdout.into(),
        ..Ran::default()
    };
    assert!(says_missing(Some(&ran(1, ""))));
    assert!(
        !says_missing(Some(&ran(0, "/usr/bin/npm\n"))),
        "a program that is there was not what failed"
    );
    assert!(
        !says_missing(None),
        "a lookup that could not run says nothing"
    );
    assert_eq!(
        missing_refusal("npm run dev", "desk"),
        Some(Notice {
            variant: NoticeVariant::Warning,
            title: "npm Isn't on desk".into(),
            message: "Install it on desk to use it in this workspace.".into(),
        })
    );
    let remote = Live {
        machine: Some("core-air".into()),
        ..live
    };
    assert_eq!(
        exit_lookup(&remote, Some(127)),
        None,
        "another machine's float was checked before it opened"
    );
}

fn front(argv: &[&str], cwd: &str) -> Foreground {
    Foreground {
        name: argv[0].rsplit('/').next().unwrap().into(),
        argv: argv.iter().map(|arg| arg.to_string()).collect(),
        cwd: cwd.into(),
        shell: false,
        ..Foreground::default()
    }
}

#[test]
fn a_tool_floats_chip_reads_the_program_in_front_then_its_command_never_its_title() {
    let lazygit = front(&["lazygit"], "/home/d/claude");
    assert_eq!(
        chip_programs(Some(&lazygit), "lazygit"),
        [Some("lazygit".into()), Some("lazygit".into())]
    );
    let launching = front(&["/bin/sh", "-c", "case ..."], "/home/d");
    assert_eq!(
        chip_programs(Some(&launching), "btop --tree")[1].as_deref(),
        Some("btop")
    );
    let prompt = front(&["bash"], "/home/d");
    assert_eq!(
        chip_programs(Some(&prompt), "lazygit"),
        [None, None],
        "a prompt in front means the command is done"
    );
    assert_eq!(
        chip_programs(None, "lazygit"),
        [None, Some("lazygit".into())]
    );
}

#[test]
fn only_a_plain_first_word_is_a_program_the_lookup_can_find() {
    assert_eq!(program("lazygit --debug"), Some("lazygit"));
    assert_eq!(program("./bin/tool --flag"), Some("./bin/tool"));
    assert_eq!(program("PATH=/opt/tools tool"), None);
    assert_eq!(program(r#"EDITOR="nvim -f " lazygit"#), None);
    assert_eq!(program("-f lazygit"), None);
    assert_eq!(program("~/bin/tool"), None);
    assert_eq!(program("$HOME/bin/tool"), None);
    assert_eq!(program(""), None);
}

mod in_the_shell {
    use super::*;
    use crate::chrome::state::{Effect, Slot};
    use zenterm_core::{
        commands::CommandId as C,
        config::{ConfigProblem, parse_config},
        keymap::{KeyAction, Platform, SCRATCH_FLOAT_ID},
        layout::LayoutDocument,
        panes::PaneRect,
        theme::ThemeFile,
    };

    fn rect() -> PaneRect {
        PaneRect::new(0., 0., 1200., 900.)
    }

    fn shell(text: &str) -> Shell {
        let mut s = Shell::load(
            LayoutDocument {
                workspaces: vec![],
                core: None,
            },
            "/work".into(),
        );
        let config = parse_config(text, None, Platform::Linux, "/home/d").config;
        s.configure(config, ThemeFile::zen_ink());
        s
    }

    fn top() -> Shell {
        shell("float = title:Top command:btop key:ctrl+alt+t persist:window")
    }

    fn show(s: &mut Shell) -> i64 {
        opened(s.toggle_tool("top").unwrap()).pane
    }

    fn scratch(s: &mut Shell) {
        let action = KeyAction::ToggleFloat(SCRATCH_FLOAT_ID.into());
        assert_eq!(s.dispatch(action, rect()), Effect::Render)
    }

    #[test]
    fn a_tool_float_opens_in_the_folder_the_focused_pane_moved_to() {
        let mut s = top();
        let pane = s.page().focus;
        s.page_mut().terminals.get_mut(&pane).unwrap().terminal = Some("t1".into());
        let mut reports = crate::chrome::terminals::TerminalReports::default();
        reports.apply(vec![crate::chrome::terminals::Fact::Foreground(
            "t1".into(),
            Some(Foreground {
                cwd: "/work/api".into(),
                shell: true,
                ..Foreground::default()
            }),
        )]);
        crate::chrome::terminals::follow_folders(&mut s, &reports);
        let launch = opened(s.toggle_tool("top").unwrap()).launch.unwrap();
        assert_eq!(launch.cwd.as_deref(), Some("/work/api"));
    }

    #[test]
    fn a_tool_float_and_scratch_never_show_together() {
        let mut s = top();
        scratch(&mut s);
        assert!(s.page().toggled(Slot::Scratch));
        let pane = show(&mut s);
        assert!(
            !s.page().toggled(Slot::Scratch),
            "the tool float hides Scratch"
        );
        scratch(&mut s);
        assert!(s.page().toggled(Slot::Scratch));
        assert_eq!(s.tools.shown(), None, "Scratch hides the tool float");
        assert!(s.tools.runs_hidden("top"));
        assert_eq!(s.tools.live(pane).map(|l| l.pane), Some(pane));
    }

    #[test]
    fn a_tab_change_hides_the_tool_float_and_one_that_persists_for_nothing_ends() {
        let mut s = shell("float = title:Top command:btop key:ctrl+alt+t");
        s.dispatch(KeyAction::Command(C::NewTab), rect());
        show(&mut s);
        s.dispatch(KeyAction::Command(C::PrevTab), rect());
        assert_eq!(s.tools.shown(), None);
        assert!(s.tools.all().is_empty());
    }

    #[test]
    fn a_float_whose_checks_answer_after_a_tab_change_opens_over_the_tab_in_front() {
        let mut s = shell("float = title:Git command:lazygit key:ctrl+alt+g git:true");
        s.dispatch(KeyAction::Command(C::NewTab), rect());
        let probe = probed(s.toggle_tool("git").unwrap());
        s.dispatch(KeyAction::Command(C::PrevTab), rect());
        let shown = settled(s.settle_tool(probe.generation, Repo::Root("/work".into()), None));
        assert_eq!(s.settle_tool_float(), None, "it stays shown");
        assert_eq!(s.tools.shown().map(|shown| shown.pane), Some(shown.pane));
    }

    #[test]
    fn close_pane_hides_the_tool_float_and_leaves_the_panes() {
        let mut s = top();
        s.dispatch(KeyAction::Command(C::SplitVertical), rect());
        let panes = s.page().terminals.len();
        show(&mut s);
        s.dispatch(KeyAction::Command(C::ClosePane), rect());
        assert_eq!(s.tools.shown(), None);
        assert!(s.tools.runs_hidden("top"));
        assert_eq!(s.page().terminals.len(), panes);
    }

    #[test]
    fn pane_commands_wait_while_a_tool_float_shows() {
        let mut s = top();
        let panes = s.page().terminals.len();
        show(&mut s);
        for cmd in [C::SplitVertical, C::MovePaneUp, C::ToggleFocusMode] {
            s.dispatch(KeyAction::Command(cmd), rect());
        }
        assert_eq!(s.page().terminals.len(), panes);
        assert!(!s.page().zoom);
        assert!(s.tools.shown().is_some());
    }

    #[test]
    fn a_float_line_cannot_take_scratchs_name() {
        let s = shell("float = title:Scratch command:btop key:ctrl+alt+t");
        assert!(
            s.config
                .floats
                .iter()
                .all(|k| k.float.id != SCRATCH_FLOAT_ID)
        );
        let text = "float = title:Scratch command:btop key:ctrl+alt+t";
        let parsed = parse_config(text, None, Platform::Linux, "/home/d");
        let reserved = parsed
            .diagnostics
            .iter()
            .any(|d| matches!(d.problem, ConfigProblem::FloatReserved { .. }));
        assert!(reserved);
    }
}
