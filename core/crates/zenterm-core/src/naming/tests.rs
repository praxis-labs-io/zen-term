use super::*;

const HOME: &str = "/home/drew";
const PROJECT: &str = "/home/drew/dev/zen-term";

fn tab(title: &str) -> String {
    tab_title(Some(title), Some(PROJECT), HOME)
}

fn task(title: &str, names: &[&str]) -> Option<String> {
    agent_task(title, names, Some(PROJECT), &[], None, HOME)
}

fn task_after(title: &str, names: &[&str], resting: &str) -> Option<String> {
    agent_task(title, names, Some(PROJECT), &[], Some(resting), HOME)
}

fn task_running(title: &str, names: &[&str], command: &[&str]) -> Option<String> {
    let command: Vec<String> = command.iter().map(|word| word.to_string()).collect();
    agent_task(title, names, Some(PROJECT), &command, None, HOME)
}

fn argv(words: &[&str]) -> Vec<String> {
    words.iter().map(|word| word.to_string()).collect()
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
    assert_eq!(
        tab_title(Some("ada@xps:~"), Some("/home/ada"), "/Users/drew"),
        "ada"
    );
}

#[test]
fn a_user_at_host_prompt_at_this_machines_home_reads_its_folder() {
    let home = "/home/drew.white";
    assert_eq!(
        tab_title(Some("drew@desk:~"), Some(home), home),
        "drew.white"
    );
}

#[test]
fn a_user_at_host_prompt_in_a_folder_with_a_space_reads_its_folder() {
    let spaced = "/home/drew/My Projects/app";
    assert_eq!(
        tab_title(Some("drew@devbox:~/My Projects/app"), Some(spaced), HOME),
        "app"
    );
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
    assert_eq!(
        tab_title(Some("~/My Projects/app"), Some(spaced), HOME),
        "app"
    );
}

#[test]
fn a_blank_name_never_blanks_the_tab() {
    assert_eq!(tab_name(Some("notes"), "zen-term".into()), "notes");
    assert_eq!(tab_name(Some("  "), "zen-term".into()), "zen-term");
    assert_eq!(tab_name(None, "zen-term".into()), "zen-term");
}

#[test]
fn a_page_with_no_title_still_has_a_name() {
    assert_eq!(page_title(""), "Page");
    assert_eq!(page_title("ZenTerm"), "ZenTerm");
    let page = FocusedPane::Page { title: "" };
    assert_eq!(live_tab_name(&page, HOME), "Page");
}

#[test]
fn a_tab_with_no_title_reads_its_folder() {
    assert_eq!(tab(""), "zen-term");
    assert_eq!(tab_title(None, None, HOME), "shell");
}

#[test]
fn a_path_title_names_its_folder_when_the_folder_holds_a_line_break() {
    assert_eq!(
        tab_title(Some("/tmp/two parts"), Some("/tmp/two\u{2028}parts"), HOME),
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
}

#[test]
fn the_home_folder_reads_by_its_own_name_and_the_root_by_none() {
    assert_eq!(folder_name(HOME, HOME).as_deref(), Some("drew"));
    assert_eq!(folder_name("/home/drew/", HOME).as_deref(), Some("drew"));
    assert_eq!(folder_name_from_title("~", HOME), "drew");
    assert_eq!(folder_name_from_title("~", "/home/deploy"), "deploy");
    assert_eq!(folder_name("/", HOME), None);
}

#[test]
fn a_workspace_reads_its_focused_terminals_folder_until_it_is_named() {
    assert_eq!(
        workspace_name(None, None, Some(PROJECT), HOME, HOME),
        "zen-term"
    );
    assert_eq!(workspace_name(None, None, None, "/srv/api", HOME), "api");
    assert_eq!(
        workspace_name(None, None, Some(HOME), "/srv/api", HOME),
        "drew"
    );
    assert_eq!(workspace_name(None, None, Some("/"), HOME, HOME), "/");
    assert_eq!(
        workspace_name(None, Some("backend"), Some(PROJECT), HOME, HOME),
        "backend"
    );
    assert_eq!(
        workspace_name(Some("mine"), Some("backend"), None, HOME, HOME),
        "mine"
    );
    assert_eq!(
        workspace_name(Some(" "), Some("backend"), None, HOME, HOME),
        "backend"
    );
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
    let nvim = argv(&["nvim", "main.rs"]);
    let running = |argv: &[String], name, at_shell| {
        running_program(&Foreground {
            name,
            argv,
            at_shell,
        })
    };
    assert_eq!(running(&nvim, "nvim", false).as_deref(), Some("nvim"));
    assert_eq!(running(&nvim, "nvim", true), None);
    assert_eq!(running(&argv(&["zsh"]), "zsh", false), None);
    assert_eq!(running(&[], "sudo", false).as_deref(), Some("sudo"));
    assert_eq!(running(&[], "", false), None);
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
    assert!(is_working("⠸ - Thinking - Fix login - foo"));
    assert!(!is_working("Fix login - foo"));
}

fn terminal<'a>(title: &'a str, agent: Option<Agent<'a>>) -> FocusedPane<'a> {
    FocusedPane::Terminal(TerminalFacts {
        title: Some(title),
        directory: Some(PROJECT),
        foreground: None,
        agent,
    })
}

#[test]
fn a_tab_takes_its_agents_task_before_its_title() {
    let agent = Agent {
        name: "claude",
        app: "claude",
        resting: None,
    };
    let reported = terminal("✳ Fix login - claude", Some(agent));
    assert_eq!(live_tab_name(&reported, HOME), "Fix login");
    let unreported = terminal("✳ Fix login - claude", None);
    assert_eq!(live_tab_name(&unreported, HOME), "Fix login - claude");
    let idle = terminal("✳ claude", Some(agent));
    assert_eq!(live_tab_name(&idle, HOME), "claude");
    assert_eq!(live_tab_name(&terminal("", None), HOME), "zen-term");
}

#[test]
fn an_agents_task_wins_over_a_user_at_host_prompt() {
    let agent = Agent {
        name: "claude",
        app: "claude",
        resting: None,
    };
    let reported = terminal("✳ Fix login | drew@devbox:~/dev/zen-term", Some(agent));
    assert_eq!(live_tab_name(&reported, HOME), "Fix login");
    let idle = terminal("drew@devbox:~/dev/zen-term", Some(agent));
    assert_eq!(live_tab_name(&idle, HOME), "zen-term");
    assert_eq!(
        task("drew@devbox:~/dev/zen-term - claude", &["claude"]),
        None
    );
}
