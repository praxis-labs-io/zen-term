use super::*;
use crate::chrome::brand::UNKNOWN_AGENT;

fn front(name: &str, argv: &[&str], cwd: &str, shell: bool) -> Foreground {
    Foreground {
        name: name.into(),
        argv: argv.iter().map(|a| a.to_string()).collect(),
        cwd: cwd.into(),
        shell,
    }
}

#[test]
fn a_shell_in_a_folder_named_for_an_agent_shows_the_shell() {
    let prompt = front("zsh", &["-zsh"], "/tmp/claude-1000", true);
    let shown = running(None, Some(&prompt));
    assert_eq!(shown.brand, SHELL);
    assert_eq!(shown.name, "zsh");
    let header = header(None, &shown, Some(&prompt.cwd), Some("/home/d"));
    assert_eq!(header.name, "zsh");
    assert_eq!(header.path.as_deref(), Some("/tmp/claude-1000"));
}

#[test]
fn a_program_shows_by_its_arguments_and_an_agent_by_the_name_it_reports() {
    let editor = front("nvim", &["nvim", "notes.md"], "/home/d/notes", false);
    let shown = running(None, Some(&editor));
    assert_eq!((shown.brand.name, shown.name.as_str()), ("Neovim", "nvim"));
    let gemini = front(
        "node",
        &["node", "/usr/lib/gemini/index.js"],
        "/home/d",
        false,
    );
    assert_eq!(running(None, Some(&gemini)).name, "index.js");
    let agent = running(Some("claude"), Some(&gemini));
    assert_eq!(
        (agent.brand.name, agent.name.as_str()),
        ("Claude Code", "claude")
    );
    assert_eq!(running(Some("helper"), None).brand, UNKNOWN_AGENT);
    let unnamed = running(Some(""), Some(&editor));
    assert_eq!(
        (unnamed.brand.name, unnamed.name.as_str()),
        ("Neovim", "nvim")
    );
}

#[test]
fn a_pane_with_no_program_reported_reads_as_the_shell() {
    let shown = running(None, None);
    assert_eq!((shown.brand, shown.name.as_str()), (SHELL, "shell"));
    let unnamed = running(None, Some(&front("", &[], "", false)));
    assert_eq!(unnamed.name, "program");
}

#[test]
fn a_header_leads_with_the_given_name_and_shortens_its_machines_home() {
    let shown = running(None, None);
    let named = header(Some("build"), &shown, Some("/home/d/web"), Some("/home/d"));
    assert_eq!(named.name, "build");
    assert_eq!(named.path.as_deref(), Some("~/web"));
    let blank = header(Some(""), &shown, Some("/Users/d"), Some("/Users/d"));
    assert_eq!(
        (blank.name.as_str(), blank.path.as_deref()),
        ("shell", Some("~"))
    );
    let elsewhere = header(None, &shown, Some("/Users/d/web"), Some("/home/d"));
    assert_eq!(elsewhere.path.as_deref(), Some("/Users/d/web"));
    assert_eq!(header(None, &shown, None, Some("/home/d")).path, None);
    let unknown = header(None, &shown, Some("/"), None);
    assert_eq!(unknown.path.as_deref(), Some("/"));
}
