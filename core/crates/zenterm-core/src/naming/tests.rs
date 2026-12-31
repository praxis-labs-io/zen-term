use super::*;

const HOME: &str = "/home/drew";
const PROJECT: &str = "/home/drew/dev/zen-term";

fn text(words: &str) -> Option<String> {
    Some(words.to_string())
}

fn argv(words: &[&str]) -> Vec<String> {
    words.iter().map(|word| word.to_string()).collect()
}

fn front(name: &str, words: &[&str], at_shell: bool) -> ForegroundFacts {
    ForegroundFacts {
        name: name.into(),
        argv: argv(words),
        at_shell,
    }
}

fn tab_in(title: &str, directory: &str, home: &str) -> String {
    let facts = TerminalFacts {
        title: text(title),
        directory: text(directory),
        ..TerminalFacts::default()
    };
    live_tab_name(&FocusedPane::Terminal { facts }, home)
}

fn tab(title: &str) -> String {
    tab_in(title, PROJECT, HOME)
}

fn agent_pane(
    title: &str,
    names: &[&str],
    command: &[&str],
    resting: Option<&str>,
) -> TerminalFacts {
    TerminalFacts {
        title: text(title),
        directory: text(PROJECT),
        foreground: (!command.is_empty()).then(|| front("", command, false)),
        agent: Some(AgentFacts {
            names: argv(names),
            resting_title: resting.map(str::to_string),
        }),
    }
}

fn task(title: &str, names: &[&str]) -> Option<String> {
    reported_task(&agent_pane(title, names, &[], None), HOME)
}

fn task_after(title: &str, names: &[&str], resting: &str) -> Option<String> {
    reported_task(&agent_pane(title, names, &[], Some(resting)), HOME)
}

fn task_running(title: &str, names: &[&str], command: &[&str]) -> Option<String> {
    reported_task(&agent_pane(title, names, command, None), HOME)
}

#[test]
fn a_tab_reads_the_title_its_pane_reports() {
    assert_eq!(tab("cargo build"), "cargo build");
}

#[test]
fn a_user_at_host_prompt_reads_its_folder() {
    assert_eq!(tab("drew@devbox:~"), "drew");
    assert_eq!(tab("drew@devbox:/tmp"), "tmp");
    assert_eq!(tab("drew@devbox: ~/Dev"), "Dev");
    assert_eq!(tab("drew@devbox:~/dev/zen-term/"), "zen-term");
    assert_eq!(tab("drew@devbox:/"), "/");
}

#[test]
fn a_user_at_host_prompt_on_another_machine_reads_that_machines_home() {
    assert_eq!(tab("drucial@omakase-xps:~/.config/zen-term"), "zen-term");
    assert_eq!(tab("root@server:~"), "root");
    assert_eq!(tab_in("ada@xps:~", "/home/ada", "/Users/drew"), "ada");
}

#[test]
fn a_user_at_host_prompt_at_this_machines_home_reads_its_folder() {
    let home = "/home/drew.white";
    assert_eq!(tab_in("drew@desk:~", home, home), "drew.white");
}

#[test]
fn a_prompt_behind_a_program_is_another_machines_whatever_folder_the_pane_left() {
    let home = "/home/drew.white";
    let behind = |front: Option<ForegroundFacts>| {
        let facts = TerminalFacts {
            title: text("deploy@box: ~"),
            directory: text(home),
            foreground: front,
            agent: None,
        };
        live_tab_name(&FocusedPane::Terminal { facts }, home)
    };
    let ssh = front("ssh", &["ssh", "deploy@box"], false);
    assert_eq!(behind(Some(ssh)), "deploy");
    assert_eq!(behind(Some(front("zsh", &["-zsh"], true))), "drew.white");
    let nested = front("bash", &["bash"], false);
    assert_eq!(behind(Some(nested)), "drew.white");
    assert_eq!(behind(None), "drew.white");
}

#[test]
fn a_user_at_host_prompt_in_a_folder_with_a_space_reads_its_folder() {
    let spaced = "/home/drew/My Projects/app";
    assert_eq!(tab_in("drew@devbox:~/My Projects/app", spaced, HOME), "app");
    assert_eq!(
        tab("drew@devbox:~/bin/deploy staging"),
        "drew@devbox:~/bin/deploy staging"
    );
}

#[test]
fn a_title_with_an_at_or_a_colon_that_names_no_path_stays_whole() {
    for title in [
        "ssh drew@devbox",
        "Fix: login",
        "git@github.com:org/repo",
        "https://example.com/docs",
        "https://drew@example.com:8080/x",
        "devbox:8080",
        "scp notes.txt drew@devbox:/tmp",
        "drew@devbox",
        "@devbox:~",
        "drew@:~",
        "[drew@devbox:~]",
        "(drew@devbox:~/src)",
    ] {
        assert_eq!(tab(title), title, "{title}");
    }
}

#[test]
fn a_tab_drops_the_status_an_agent_leads_its_title_with() {
    assert_eq!(tab("✳ Pane headers"), "Pane headers");
    assert_eq!(tab("⠂ Pane headers"), "Pane headers");
    assert_eq!(tab("[ ! ] Needs approval"), "Needs approval");
    assert_eq!(tab("⠸ - Thinking - grok"), "Thinking - grok");
    assert_eq!(tab("(draft) notes"), "(draft) notes");
}

#[test]
fn a_tab_never_shows_a_full_path() {
    assert_eq!(tab("~/dev/zen-term"), "zen-term");
    assert_eq!(tab("…/Frameworks/AppKit.framework/Resources"), "Resources");
    assert_eq!(tab("~"), "drew");
}

#[test]
fn a_command_line_that_starts_with_a_path_stays_whole() {
    assert_eq!(
        tab("./build.sh --out dist/app"),
        "./build.sh --out dist/app"
    );
    assert_eq!(
        tab("~/bin/deploy staging/us-east"),
        "~/bin/deploy staging/us-east"
    );
    assert_eq!(
        tab("/usr/bin/env python3 server.py"),
        "/usr/bin/env python3 server.py"
    );
}

#[test]
fn a_folder_with_a_space_still_reads_as_its_folder() {
    let spaced = "/home/drew/My Projects/app";
    assert_eq!(tab_in("~/My Projects/app", spaced, HOME), "app");
}

#[test]
fn a_blank_name_never_blanks_the_tab() {
    assert_eq!(tab_name(text("notes"), "zen-term".into()), "notes");
    assert_eq!(tab_name(text("  "), "zen-term".into()), "zen-term");
    assert_eq!(tab_name(None, "zen-term".into()), "zen-term");
}

#[test]
fn a_page_with_no_title_still_has_a_name() {
    assert_eq!(page_title(""), "Page");
    assert_eq!(page_title("ZenTerm"), "ZenTerm");
    let page = FocusedPane::Page { title: "".into() };
    assert_eq!(live_tab_name(&page, HOME), "Page");
}

#[test]
fn a_tab_with_no_title_reads_its_folder() {
    assert_eq!(tab(""), "zen-term");
    let nothing = FocusedPane::Terminal {
        facts: TerminalFacts::default(),
    };
    assert_eq!(live_tab_name(&nothing, HOME), "shell");
}

#[test]
fn a_path_title_names_its_folder_when_the_folder_holds_a_line_break() {
    assert_eq!(
        tab_in("/tmp/two parts", "/tmp/two\u{2028}parts", HOME),
        "two parts"
    );
}

#[test]
fn abbreviating_home_keeps_a_sibling_and_an_unrelated_path() {
    assert_eq!(abbreviating_home(HOME, HOME), "~");
    assert_eq!(
        abbreviating_home("/home/drew/Dev/zen-term", HOME),
        "~/Dev/zen-term"
    );
    assert_eq!(
        abbreviating_home("/home/drew2/proj", HOME),
        "/home/drew2/proj"
    );
    assert_eq!(abbreviating_home("/tmp/scratch", HOME), "/tmp/scratch");
    let remote = "/home/deploy";
    assert_eq!(abbreviating_home("/home/deploy/app", remote), "~/app");
    assert_eq!(abbreviating_home(PROJECT, remote), PROJECT);
}

#[test]
fn the_home_folder_reads_by_its_own_name_and_the_root_by_none() {
    assert_eq!(folder_name(HOME, HOME).as_deref(), Some("drew"));
    assert_eq!(folder_name("/home/drew/", HOME).as_deref(), Some("drew"));
    assert_eq!(
        folder_name("/home/drew/dev/..", HOME).as_deref(),
        Some("drew")
    );
    assert_eq!(tab_in("~", "/home/deploy/app", "/home/deploy"), "deploy");
    assert_eq!(folder_name("/", HOME), None);
}

#[test]
fn a_workspace_reads_its_focused_terminals_folder_until_it_is_named() {
    let named = |pinned: Option<&str>, given: Option<&str>, pane_folder: Option<&str>, folder| {
        let facts = WorkspaceFacts {
            pinned: pinned.map(str::to_string),
            given: given.map(str::to_string),
            pane_folder: pane_folder.map(str::to_string),
            folder: String::from(folder),
        };
        workspace_name(&facts, HOME)
    };
    assert_eq!(named(None, None, Some(PROJECT), HOME), "zen-term");
    assert_eq!(named(None, None, None, "/srv/api"), "api");
    assert_eq!(named(None, None, Some(HOME), "/srv/api"), "drew");
    assert_eq!(named(None, None, Some("/"), HOME), "/");
    assert_eq!(named(None, None, Some("//"), HOME), "/");
    let backend = Some("backend");
    assert_eq!(named(None, backend, Some(PROJECT), HOME), "backend");
    assert_eq!(named(Some("mine"), backend, None, HOME), "mine");
    assert_eq!(named(Some(" "), backend, None, HOME), "backend");
}

#[test]
fn a_program_is_named_for_its_argv_zero() {
    assert_eq!(
        command_name(&argv(&["/opt/homebrew/bin/nvim", "App.swift"])).as_deref(),
        Some("nvim")
    );
    assert_eq!(command_name(&argv(&["-zsh"])).as_deref(), Some("zsh"));
}

#[test]
fn a_script_is_named_for_itself_not_its_interpreter() {
    let brew = argv(&["/bin/bash", "-pu", "/opt/homebrew/bin/brew", "up"]);
    assert_eq!(command_name(&brew).as_deref(), Some("brew"));
    let manage = argv(&["python3.12", "manage.py", "runserver"]);
    assert_eq!(command_name(&manage).as_deref(), Some("manage.py"));
}

#[test]
fn inline_code_is_named_for_its_interpreter() {
    for (words, name) in [
        (&["bash", "-c", "sleep 30"][..], "bash"),
        (&["perl", "-e", "print 1"], "perl"),
        (&["bash", "-lc", "cd /tmp/foo && make"], "bash"),
        (&["node", "-p", "process.version"], "node"),
        (&["node", "--eval=console.log(1)"], "node"),
        (&["perl", "-wE", "say 1"], "perl"),
    ] {
        assert_eq!(
            command_name(&argv(words)).as_deref(),
            Some(name),
            "{words:?}"
        );
    }
}

#[test]
fn a_flags_value_is_never_the_script() {
    for (words, name) in [
        (&["python3", "-W", "ignore", "train.py"][..], "train.py"),
        (&["bash", "-o", "pipefail", "./deploy.sh"], "deploy.sh"),
        (&["python3", "-m", "pytest"], "pytest"),
        (&["python3", "-O", "manage.py", "runserver"], "manage.py"),
        (&["python3", "-I", "train.py", "input.json"], "train.py"),
        (&["python3", "-u", "serve"], "python3"),
    ] {
        assert_eq!(
            command_name(&argv(words)).as_deref(),
            Some(name),
            "{words:?}"
        );
    }
}

#[test]
fn a_shell_started_at_a_prompt_is_interactive_but_a_script_or_inline_code_is_not() {
    assert!(is_interactive_shell(&argv(&["zsh"])));
    assert!(is_interactive_shell(&argv(&["-zsh"])));
    assert!(is_interactive_shell(&argv(&[
        "bash",
        "--rcfile",
        "/tmp/nix-shell.rc"
    ])));
    assert!(!is_interactive_shell(&argv(&["bash", "./deploy.sh"])));
    assert!(!is_interactive_shell(&argv(&["bash", "-c", "make"])));
    assert!(!is_interactive_shell(&argv(&["python3"])));
}

#[test]
fn a_running_program_is_named_and_a_prompt_is_not() {
    let running = |name, words: &[&str], at_shell| running_program(&front(name, words, at_shell));
    let nvim = &["nvim", "main.rs"];
    assert_eq!(running("nvim", nvim, false).as_deref(), Some("nvim"));
    assert_eq!(running("nvim", nvim, true), None);
    assert_eq!(running("zsh", &["zsh"], false), None);
    assert_eq!(running("zsh", &[], false), None);
    assert_eq!(running("sudo", &[], false).as_deref(), Some("sudo"));
    assert_eq!(running("", &[], false), None);
}

#[test]
fn only_ssh_in_front_is_ssh() {
    let ssh = |name, words: &[&str], at_shell| is_ssh(&front(name, words, at_shell));
    assert!(ssh("ssh", &["/usr/bin/ssh", "devbox"], false));
    assert!(ssh("ssh", &[], false));
    assert!(!ssh("ssh", &["ssh", "devbox"], true));
    assert!(!ssh("zsh", &["-zsh"], true));
    assert!(!ssh("", &[], false));
    for other in ["nvim", "mosh", "autossh", "ssh-add", "sshd"] {
        assert!(!ssh(other, &[other, "devbox"], false), "{other}");
    }
}

#[test]
fn a_pane_reads_its_agent_then_its_program_then_the_shell() {
    let program =
        |agent: Option<&str>, foreground| pane_program(agent.map(str::to_string), foreground);
    let gemini = || Some(front("node", &["node", "/usr/lib/gemini/index.js"], false));
    assert_eq!(program(None, gemini()), "index.js");
    assert_eq!(program(Some("gemini"), gemini()), "gemini");
    assert_eq!(program(Some(""), gemini()), "index.js");
    assert_eq!(
        program(None, Some(front("sleep", &["sleep", "60"], false))),
        "sleep"
    );
    assert_eq!(program(None, Some(front("zsh", &["-zsh"], true))), "zsh");
    assert_eq!(program(None, Some(front("zsh", &[], true))), "shell");
    assert_eq!(program(None, Some(front("", &[], false))), "program");
    assert_eq!(program(None, None), "shell");
}

#[test]
fn a_header_leads_with_the_given_name_and_shortens_its_machines_home() {
    let header = |given: Option<&str>, folder: Option<&str>, home: Option<&str>| {
        let [given, directory, home] = [given, folder, home].map(|fact| fact.map(str::to_string));
        let facts = TerminalFacts {
            directory,
            ..TerminalFacts::default()
        };
        let shown = pane_header(given, "nvim".into(), &facts, home);
        (shown.name, shown.path)
    };
    assert_eq!(
        header(None, Some(PROJECT), Some(HOME)),
        ("nvim".into(), text("~/dev/zen-term"))
    );
    assert_eq!(
        header(Some("tests"), Some(HOME), Some(HOME)),
        ("tests".into(), text("~"))
    );
    assert_eq!(header(Some(""), None, Some(HOME)), ("nvim".into(), None));
    assert_eq!(
        header(None, Some("/Users/d/web"), Some(HOME)).1,
        text("/Users/d/web")
    );
    assert_eq!(header(None, Some("/"), None).1, text("/"));
}

fn header_path(title: &str, front: Option<ForegroundFacts>) -> Option<String> {
    let facts = TerminalFacts {
        title: text(title),
        directory: text(PROJECT),
        foreground: front,
        agent: None,
    };
    pane_header(None, "program".into(), &facts, text(HOME)).path
}

fn ssh() -> Option<ForegroundFacts> {
    Some(front("ssh", &["/usr/bin/ssh", "devbox"], false))
}

#[test]
fn a_header_behind_ssh_reads_the_folder_its_prompt_names_as_written() {
    for (title, folder) in [
        ("drew@devbox:~", "~"),
        ("drew@devbox:~/Dev/zen-term", "~/Dev/zen-term"),
        ("drew@devbox: /srv/web ", "/srv/web"),
        ("drew@devbox:/", "/"),
        ("drew@devbox:/home/drew/app", "/home/drew/app"),
        ("drew@devbox:…/Frameworks/AppKit", "…/Frameworks/AppKit"),
    ] {
        assert_eq!(header_path(title, ssh()), text(folder), "{title}");
    }
    let unread = Some(front("ssh", &[], false));
    assert_eq!(header_path("drew@devbox:/tmp", unread), text("/tmp"));
}

#[test]
fn a_header_behind_ssh_shows_no_folder_when_its_title_names_none() {
    for title in [
        "",
        "ssh devbox",
        "~/dev/zen-term",
        "/home/drew/dev/zen-term",
        "drew@devbox",
        "drew@devbox: make",
        "drew@devbox:~/bin/deploy staging",
        "nvim main.rs",
    ] {
        assert_eq!(header_path(title, ssh()), None, "{title}");
    }
}

#[test]
fn a_header_reads_its_own_folder_behind_any_other_program_and_back_at_a_prompt() {
    let local = text("~/dev/zen-term");
    for front in [
        Some(front("nvim", &["nvim", "main.rs"], false)),
        Some(front("ssh-add", &["ssh-add"], false)),
        Some(front("zsh", &["-zsh"], true)),
        Some(front("ssh", &["ssh", "devbox"], true)),
        None,
    ] {
        assert_eq!(header_path("drew@devbox:~/Dev", front.clone()), local);
        assert_eq!(header_path("main.rs", front), local);
    }
}

#[test]
fn a_mark_makes_a_symbol_another_character() {
    assert_eq!(program_name("a/\u{301}b").as_deref(), Some("a/\u{301}b"));
    assert_eq!(program_name("-\u{301}x").as_deref(), Some("-\u{301}x"));
    assert_eq!(
        command_name(&argv(&["python3", "a.\u{301}b"])).as_deref(),
        Some("python3")
    );
    assert_eq!(
        command_name(&argv(&["perl5\u{301}", "x.pl"])).as_deref(),
        Some("x.pl")
    );
    assert_eq!(
        command_name(&argv(&["bash", "-\u{301}c", "./x"])).as_deref(),
        Some("bash")
    );
    assert_eq!(without_version("perl5\u{301}"), "perl");
    assert_eq!(tab("/\u{301}dev"), "/\u{301}dev");
    let marked = task("foo:\t\u{200d}x", &["foo"]);
    assert_eq!(marked.as_deref(), Some("foo: \u{200d}x"));
    assert_eq!(tab("✳ \u{301}x"), "✳ \u{301}x");
}

#[test]
fn a_name_with_an_accent_in_two_scalars_is_one_word() {
    let found = task("Fix login - cafe\u{301}bar", &["cafe\u{301}bar"]);
    assert_eq!(found.as_deref(), Some("Fix login"));
    assert_eq!(
        task("cafe\u{301} bar: Fix login", &["cafe\u{301}-bar"]).as_deref(),
        Some("Fix login")
    );
}

#[test]
fn a_task_cut_inside_an_emoji_is_not_the_resting_one() {
    let found = task_after(
        "⠸ - Thinking - Add 👩… - foo",
        &["foo"],
        "Add 👩\u{200d}💻 icon - foo",
    );
    assert_eq!(found.as_deref(), Some("Add 👩…"));
}

#[test]
fn a_zero_width_space_at_either_end_is_no_part_of_a_name() {
    assert_eq!(tab("\u{200b}✳ Fix login \u{200b}"), "Fix login");
    assert_eq!(tab("~/dev/zen-term \u{200b}"), "zen-term");
    assert_eq!(tab("\u{200b}"), "zen-term");
    assert_eq!(
        task("Fix login \u{200b} - foo", &["foo"]).as_deref(),
        Some("Fix login")
    );
}

#[test]
fn grok_keeps_one_task_in_every_state() {
    for title in [
        "⠸ - Thinking - Ask table vs prose - grok",
        "⠧ - Reading docs/CONTRIBUTING.md - Ask table vs prose - grok",
        "⠙ - Waiting for answers: How should I compare the sidebar, the pa… - Ask table vs prose - grok",
        "⚠ Action required - ⠸ - List panes and read run guide… - Ask table vs prose - grok",
        "Ask table vs prose - grok",
    ] {
        assert_eq!(
            task(title, &["grok"]).as_deref(),
            Some("Ask table vs prose"),
            "{title}"
        );
    }
}

#[test]
fn grok_launched_as_cursor_agent_loses_the_name_it_reports() {
    let found = task("Ask table vs prose - grok", &["cursor-agent", "grok"]);
    assert_eq!(found.as_deref(), Some("Ask table vs prose"));
}

#[test]
fn an_unknown_agents_task_is_found_by_the_same_rule() {
    for title in [
        "Fix login - foo-agent",
        "Foo Agent | Fix login",
        "foo-agent: Fix login",
        "✳ Fix login",
        "⠂ Fix login · Foo Agent",
        "Action required - Fix login - foo-agent",
        "Fix login - zen-term",
    ] {
        assert_eq!(
            task(title, &["foo-agent"]).as_deref(),
            Some("Fix login"),
            "{title}"
        );
    }
}

#[test]
fn a_tasks_own_separators_and_name_stay() {
    assert_eq!(
        task("Fix A - B - foo", &["foo"]).as_deref(),
        Some("Fix A - B")
    );
    assert_eq!(
        task("⠸ - Thinking - Fix A - B - foo", &["foo"]).as_deref(),
        Some("Fix A - B")
    );
    assert_eq!(
        task("Foo migration plan", &["foo"]).as_deref(),
        Some("Foo migration plan")
    );
}

#[test]
fn a_title_that_names_no_task_is_none() {
    for title in [
        "",
        "foo",
        "Foo",
        "⠸ foo",
        "⠸ - Thinking - foo",
        "zen-term",
        "foo - zen-term",
        "~/dev/zen-term",
        "⚠ Action required - foo",
        "✳",
    ] {
        assert_eq!(task(title, &["foo"]), None, "{title}");
    }
}

#[test]
fn pi_keeps_its_name_until_its_session_has_one() {
    assert_eq!(task("π - zen-term", &["pi"]), None);
    assert_eq!(
        task("π - Fix login - zen-term", &["pi"]).as_deref(),
        Some("Fix login")
    );
}

#[test]
fn a_path_is_no_task_wherever_the_name_sits() {
    for title in [
        "~/dev/zen-term - foo",
        "foo - ~/dev/zen-term",
        "foo: ~/dev/zen-term",
        "⠸ - Thinking - ~/dev/zen-term - foo",
    ] {
        assert_eq!(task(title, &["foo"]), None, "{title}");
    }
}

#[test]
fn a_path_beside_a_task_is_dropped() {
    let found = task("foo - Fix login - ~/dev/zen-term", &["foo"]);
    assert_eq!(found.as_deref(), Some("Fix login"));
}

#[test]
fn a_task_keeps_a_single_character_segment() {
    let found = task("C - Fix compiler warnings - foo", &["foo"]);
    assert_eq!(found.as_deref(), Some("C - Fix compiler warnings"));
    assert_eq!(task("A - B - foo", &["foo"]).as_deref(), Some("A - B"));
}

#[test]
fn the_task_holds_still_while_the_agent_works() {
    for title in [
        "⠸ - Fix login - foo",
        "⠸ - Thinking - Fix login - foo",
        "⠸ - Run a - b - Fix login - foo",
    ] {
        let found = task_after(title, &["foo"], "Fix login - foo");
        assert_eq!(found.as_deref(), Some("Fix login"), "{title}");
    }
}

#[test]
fn a_lone_activity_is_no_task() {
    assert_eq!(
        task_after("⠸ - Thinking - foo", &["foo"], "Fix login - foo"),
        None
    );
    assert_eq!(task_after("⠸ - Thinking - foo", &["foo"], "foo"), None);
}

#[test]
fn another_mark_inside_the_activity_does_not_divide_the_title() {
    let found = task(
        "⠸ - Running git log | head - Ask table vs prose - grok",
        &["grok"],
    );
    assert_eq!(found.as_deref(), Some("Ask table vs prose"));
}

#[test]
fn a_title_that_moved_on_drops_the_resting_task() {
    let found = task_after(
        "⠸ - Thinking - Add tests - foo",
        &["foo"],
        "Fix login - foo",
    );
    assert_eq!(found.as_deref(), Some("Add tests"));
}

#[test]
fn a_task_cut_while_working_reads_whole() {
    let found = task_after(
        "⠹ - Thinking - Probe headers then delete t… - foo",
        &["foo"],
        "Probe headers then delete them - foo",
    );
    assert_eq!(found.as_deref(), Some("Probe headers then delete them"));
    let cut = task_after("⠹ - Thinking - Add t… - foo", &["foo"], "Fix login - foo");
    assert_eq!(cut.as_deref(), Some("Add t…"));
}

#[test]
fn the_command_line_the_shell_left_is_no_task() {
    for (title, command) in [
        ("foo --resume", &["/opt/bin/foo", "--resume"][..]),
        ("foo --resume", &["node", "/opt/bin/foo", "--resume"]),
        ("python3 foo.py -v", &["/usr/bin/python3", "foo.py", "-v"]),
        ("cd ~/dev && foo --resume", &["foo", "--resume"]),
        ("foo \"Fix login\"", &["foo", "Fix login"]),
        (
            "foo \"Fix login; add tests\"",
            &["foo", "Fix login; add tests"],
        ),
        (
            "foo 'Fix login; add tests'",
            &["foo", "Fix login; add tests"],
        ),
    ] {
        assert_eq!(task_running(title, &["foo"], command), None, "{title}");
    }
}

#[test]
fn a_task_given_on_the_command_line_is_still_a_task() {
    let command = &["foo", "Fix login"];
    let found = task_running("Fix login - foo", &["foo"], command);
    assert_eq!(found.as_deref(), Some("Fix login"));
    assert_eq!(
        task_running("Fix login", &["foo"], command).as_deref(),
        Some("Fix login")
    );
}

#[test]
fn a_name_of_several_words_is_dropped_before_a_colon() {
    assert_eq!(
        task("Foo Agent: Fix login", &["foo-agent"]).as_deref(),
        Some("Fix login")
    );
    let found = task("Fix login: the second try", &["foo-agent"]);
    assert_eq!(found.as_deref(), Some("Fix login: the second try"));
}

#[test]
fn a_working_title_is_told_apart_by_its_spinner() {
    assert!(is_working_title("⠸ - Thinking - Fix login - foo"));
    assert!(!is_working_title("Fix login - foo"));
}

fn terminal(title: &str, names: &[&str]) -> String {
    let mut facts = agent_pane(title, names, &[], None);
    facts.agent.take_if(|agent| agent.names.is_empty());
    live_tab_name(&FocusedPane::Terminal { facts }, HOME)
}

#[test]
fn a_tab_takes_its_agents_task_before_its_title() {
    let claude = &["claude", "claude"];
    assert_eq!(terminal("✳ Fix login - claude", claude), "Fix login");
    assert_eq!(terminal("✳ Fix login - claude", &[]), "Fix login - claude");
    assert_eq!(terminal("✳ claude", claude), "claude");
    assert_eq!(terminal("", &[]), "zen-term");
}

#[test]
fn an_agents_task_wins_over_a_user_at_host_prompt() {
    let claude = &["claude"];
    let prompt = "✳ Fix login | drew@devbox:~/dev/zen-term";
    assert_eq!(terminal(prompt, claude), "Fix login");
    assert_eq!(terminal("drew@devbox:~/dev/zen-term", claude), "zen-term");
    assert_eq!(task("drew@devbox:~/dev/zen-term - claude", claude), None);
}
