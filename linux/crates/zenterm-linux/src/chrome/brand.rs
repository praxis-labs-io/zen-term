// The mark a pane's program or agent shows in its header, its tab chip and the Agents list, ported from `ProcessIcon.swift`.

/// A program's name and the bundled icon that stands for it.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Brand {
    pub name: &'static str,
    mark: Mark,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Mark {
    /// A filled mark from the Mac app's resources, bundled under `/dev/zenterm/Linux/brands`.
    Brand(&'static str),
    /// One of the chrome's own Lucide icons.
    Chrome(&'static str),
}

pub const SHELL: Brand = Brand {
    name: "Shell",
    mark: Mark::Chrome("zen-terminal-symbolic"),
};
pub const UNKNOWN_AGENT: Brand = Brand {
    name: "Agent",
    mark: Mark::Chrome("zen-bot-symbolic"),
};

const fn brand(name: &'static str, mark: &'static str) -> Brand {
    Brand {
        name,
        mark: Mark::Brand(mark),
    }
}

const AGENTS: &[(&[&str], Brand)] = &[
    (&["claude"], brand("Claude Code", "claude")),
    (&["codex"], brand("Codex", "openai")),
    (&["agy", "antigravity"], brand("Antigravity", "antigravity")),
    (&["gemini"], brand("Gemini", "gemini")),
    (&["cursor-agent", "cursor"], brand("Cursor", "cursor")),
    (&["grok"], brand("Grok", "grok")),
    (&["copilot"], brand("Copilot", "copilot")),
    (&["opencode"], brand("OpenCode", "opencode")),
    (&["pi"], brand("Pi", "pi-agent")),
    (&["ollama"], brand("Ollama", "ollama")),
];

const PROGRAMS: &[(&[&str], Brand)] = &[
    (&["nvim"], brand("Neovim", "neovim")),
    (&["vim", "vi", "view"], brand("Vim", "vim")),
    (&["emacs", "emacsclient"], brand("Emacs", "emacs")),
    (&["hx", "helix"], brand("Helix", "helix")),
    (&["git", "lazygit", "tig", "gitui"], brand("Git", "git")),
    (&["gh"], brand("GitHub", "github")),
    (
        &["docker", "docker-compose", "lazydocker"],
        brand("Docker", "docker"),
    ),
    (&["podman"], brand("Podman", "podman")),
    (
        &["kubectl", "k9s", "kubectx", "minikube"],
        brand("Kubernetes", "kubernetes"),
    ),
    (&["terraform"], brand("Terraform", "terraform")),
    (
        &["psql", "pgcli", "postgres"],
        brand("PostgreSQL", "postgres"),
    ),
    (&["mysql", "mycli"], brand("MySQL", "mysql")),
    (&["sqlite3", "litecli"], brand("SQLite", "sqlite")),
    (&["redis-cli", "redis-server"], brand("Redis", "redis")),
    (&["python", "ipython", "bpython"], brand("Python", "python")),
    (&["node"], brand("Node.js", "nodedotjs")),
    (&["npm", "npx"], brand("npm", "npm")),
    (&["pnpm", "pnpx"], brand("pnpm", "pnpm")),
    (&["yarn"], brand("Yarn", "yarn")),
    (&["bun", "bunx"], brand("Bun", "bun")),
    (&["deno"], brand("Deno", "deno")),
    (&["cargo", "rustc", "rustup"], brand("Rust", "rust")),
    (&["go"], brand("Go", "go")),
    (
        &["ruby", "irb", "bundle", "rails", "rake"],
        brand("Ruby", "ruby"),
    ),
    (&["swift", "swiftc"], brand("Swift", "swift")),
    (&["brew"], brand("Homebrew", "homebrew")),
    (&["tmux"], brand("tmux", "tmux")),
    (&["htop"], brand("htop", "htop")),
    (&["linear"], brand("Linear", "linear")),
    (&["spotify_player", "spt"], brand("Spotify", "spotify")),
    (&["slack"], brand("Slack", "slack")),
    (
        &[
            "aider", "amp", "goose", "crush", "llm", "aichat", "mods", "qwen",
        ],
        UNKNOWN_AGENT,
    ),
];

// An agent name this short is also an ordinary word, so only the program position of a title may match it.
const DISTINCT_NAME: usize = 5;

impl Brand {
    /// The icon theme name of the mark.
    pub fn icon(&self) -> String {
        match self.mark {
            Mark::Brand(mark) => ["zen-brand", mark, "symbolic"].join("-"),
            Mark::Chrome(icon) => icon.to_string(),
        }
    }

    /// The mark's file in the Mac app's resources, for one that comes from there.
    #[cfg(test)]
    fn resource(&self) -> Option<String> {
        match self.mark {
            Mark::Brand(mark) => Some(format!("{mark}.svg")),
            Mark::Chrome(_) => None,
        }
    }

    #[cfg(test)]
    fn all() -> impl Iterator<Item = Brand> {
        let listed = AGENTS.iter().chain(PROGRAMS).map(|(_, brand)| *brand);
        [SHELL, UNKNOWN_AGENT].into_iter().chain(listed)
    }

    /// The brand of the program named `program`: a path's last part, lowercased, with or without its version.
    pub fn of_program(program: &str) -> Option<Brand> {
        let name = program.rsplit('/').next()?.to_lowercase();
        let unversioned = name.trim_end_matches(|c: char| c.is_ascii_digit() || c == '.');
        let named = |wanted: &str| {
            let mut table = AGENTS.iter().chain(PROGRAMS);
            table.find_map(|(names, brand)| names.contains(&wanted).then_some(*brand))
        };
        named(&name).or_else(|| named(unversioned))
    }

    /// The brand of an agent that reports itself as `app`, in words such as `Claude Code`.
    pub fn of_agent(app: &str) -> Brand {
        let lower = app.to_lowercase();
        let mut words = lower.split(|c: char| !c.is_alphabetic());
        let known = words.find_map(|word| {
            let mut agents = AGENTS.iter();
            agents.find_map(|(names, brand)| names.contains(&word).then_some(*brand))
        });
        known.unwrap_or(UNKNOWN_AGENT)
    }

    /// The brand a pane shows: its agent's when one reports, else the program its title starts with or the agent
    /// its title names, else the shell's. A title that starts with a path names a folder, not a program.
    pub fn of_pane(agent: Option<&str>, title: &str) -> Brand {
        let lower = title.to_lowercase();
        let mut tokens = lower.split_whitespace();
        let command = tokens.next().filter(|token| !token.contains('/'));
        let program = command.and_then(Self::of_program);
        let titled = || {
            let mut words = lower.split(|c: char| !c.is_alphabetic());
            words.find_map(|word| {
                let mut agents = AGENTS.iter();
                agents.find_map(|(names, brand)| {
                    let distinct = word.len() >= DISTINCT_NAME && names.contains(&word);
                    distinct.then_some(*brand)
                })
            })
        };
        match agent {
            Some(app) if Self::of_agent(app) != UNKNOWN_AGENT => Self::of_agent(app),
            Some(_) => program.or_else(titled).unwrap_or(UNKNOWN_AGENT),
            None => program.or_else(titled).unwrap_or(SHELL),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::{fs, path::Path};

    #[test]
    fn a_program_matches_by_name_path_and_version() {
        let named = |program| Brand::of_program(program).map(|brand| brand.name);
        assert_eq!(named("nvim"), Some("Neovim"));
        assert_eq!(named("/usr/bin/Python3.12"), Some("Python"));
        assert_eq!(named("lazygit"), Some("Git"));
        assert_eq!(named("cargo"), Some("Rust"));
        assert_eq!(named("claude"), Some("Claude Code"));
        assert_eq!(named("zsh"), None);
        assert_eq!(named(""), None);
    }

    #[test]
    fn an_agent_matches_any_word_of_the_name_it_reports() {
        assert_eq!(Brand::of_agent("Claude Code").name, "Claude Code");
        assert_eq!(Brand::of_agent("codex").name, "Codex");
        assert_eq!(Brand::of_agent("codex").resource().unwrap(), "openai.svg");
        assert_eq!(Brand::of_agent("agy").name, "Antigravity");
        assert_eq!(Brand::of_agent("pi").resource().unwrap(), "pi-agent.svg");
        assert_eq!(Brand::of_agent("my-tool"), UNKNOWN_AGENT);
        assert_eq!(Brand::of_agent(""), UNKNOWN_AGENT);
    }

    #[test]
    fn a_pane_takes_its_agents_brand_then_its_titles_and_else_the_shell() {
        assert_eq!(Brand::of_pane(Some("claude"), "zsh").name, "Claude Code");
        assert_eq!(Brand::of_pane(Some("agent"), "codex fix it").name, "Codex");
        assert_eq!(Brand::of_pane(Some("agent"), "~/work"), UNKNOWN_AGENT);
        assert_eq!(Brand::of_pane(None, "nvim src/main.rs").name, "Neovim");
        assert_eq!(Brand::of_pane(None, "✳ Claude Code").name, "Claude Code");
        assert_eq!(Brand::of_pane(None, "pi notes.md").name, "Pi");
        assert_eq!(Brand::of_pane(None, "notes on pi"), SHELL);
        assert_eq!(Brand::of_pane(None, "~/Dev/go"), SHELL);
        assert_eq!(Brand::of_pane(None, "drucial@desk:~"), SHELL);
        assert_eq!(Brand::of_pane(None, ""), SHELL);
    }

    #[test]
    fn every_brand_mark_is_bundled_from_the_mac_resources() {
        let root = Path::new(env!("CARGO_MANIFEST_DIR"));
        let manifest = fs::read_to_string(root.join("icons.gresource.xml")).unwrap();
        let marks = root.join("../../../Sources/ZenTerm/Resources");
        let mut bundled = 0;
        for brand in Brand::all() {
            let Some(file) = brand.resource() else {
                assert!(
                    manifest.contains(&format!(">{}.svg<", brand.icon())),
                    "{brand:?}"
                );
                continue;
            };
            let entry = format!(
                "<file alias=\"{}.svg\" preprocess=\"xml-stripblanks\">brands/{file}</file>",
                brand.icon()
            );
            assert!(manifest.contains(&entry), "{entry}");
            let svg = fs::read_to_string(marks.join(&file)).unwrap();
            assert!(!svg.contains("stroke="), "{file} is a stroked icon");
            bundled += 1;
        }
        assert_eq!(manifest.matches(">brands/").count(), bundled);
    }
}
