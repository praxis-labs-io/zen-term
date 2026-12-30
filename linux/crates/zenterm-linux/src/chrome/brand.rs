// The chip a pane's program or agent shows, and a group's in the palette, with its brand colors: ported from `ProcessIcon.swift`.

use zenterm_core::theme::{AccentSlot, Rgb};

/// A program's name, the bundled icon that stands for it, and how its chip paints.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Brand {
    pub name: &'static str,
    mark: Mark,
    pub look: Look,
    // The mark's share of the glyph box in thousandths: an f64 would stop `Brand` deriving `Eq`.
    scale: u16,
    /// A program kind's hue in the solid style, as `ProcessIcon.hue` names it.
    pub hue: Option<AccentSlot>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Mark {
    Brand(&'static str),
    Artwork(&'static str),
    Glyph(&'static str),
    /// A bundled icon by its theme name: a symbol a tool float's `icon:` picks.
    Symbol(&'static str),
}

/// How a chip paints, as `ProcessIcon.Look` names it.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Look {
    Brand {
        fill: Rgb,
        glyph: Rgb,
    },
    Artwork {
        fill: Rgb,
    },
    Neutral,
    Muted,
    Faint,
    Purpose(Purpose),
    /// A terminal mode while it runs, in the accent like the Workspaces tint.
    Accent,
    /// A pane whose terminal is out of reach.
    Warning,
}

/// The group a purpose tint names.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Purpose {
    Workspace,
    Tab,
    Pane,
    Window,
}

impl Purpose {
    const ALL: [Purpose; 4] = [Self::Workspace, Self::Tab, Self::Pane, Self::Window];

    /// The group's hue, stepping aside when `accent` shares its family; none for Workspaces on a gray accent.
    pub fn hue(self, accent: AccentSlot) -> Option<AccentSlot> {
        let family = accent.family();
        let (hue, fallback, taken) = match self {
            Self::Workspace => {
                let gray = [AccentSlot::Black, AccentSlot::White].contains(&family);
                return (!gray).then_some(accent);
            }
            Self::Tab => (AccentSlot::Cyan, AccentSlot::Magenta, AccentSlot::Cyan),
            Self::Pane => (AccentSlot::Yellow, AccentSlot::Green, AccentSlot::Yellow),
            Self::Window => (AccentSlot::Blue, AccentSlot::Magenta, AccentSlot::Blue),
        };
        Some(if family == taken { fallback } else { hue })
    }

    fn name(self) -> &'static str {
        match self {
            Self::Workspace => "workspace",
            Self::Tab => "tab",
            Self::Pane => "pane",
            Self::Window => "window",
        }
    }
}

impl Look {
    /// The hue a purpose or accent chip takes beside `accent`.
    pub fn hue(self, accent: AccentSlot) -> Option<AccentSlot> {
        match self {
            Self::Purpose(purpose) => purpose.hue(accent),
            Self::Accent => Purpose::Workspace.hue(accent),
            _ => None,
        }
    }
}

// Lucide draws inside a margin the brand marks lack, so its glyphs take a slightly larger box.
const LUCIDE_SCALE: u16 = 1050;
// A brand mark fills its box edge to edge, so it sits a touch inside it to keep air around it in the chip.
const BRAND_SCALE: u16 = 900;

const fn glyph(name: &'static str, mark: &'static str, look: Look) -> Brand {
    Brand {
        name,
        mark: Mark::Glyph(mark),
        look,
        scale: LUCIDE_SCALE,
        hue: None,
    }
}

const fn kind(name: &'static str, mark: &'static str, hue: AccentSlot) -> Brand {
    Brand {
        hue: Some(hue),
        ..glyph(name, mark, Look::Neutral)
    }
}

pub const SHELL: Brand = glyph("Shell", "terminal", Look::Neutral);
pub const UNKNOWN_AGENT: Brand = kind("Agent", "bot", AccentSlot::Magenta);
pub const WORKSPACE: Brand = glyph("Workspace", "folder", Look::Purpose(Purpose::Workspace));
pub const TAB: Brand = glyph("Tab", "panel-top", Look::Purpose(Purpose::Tab));
pub const PANE: Brand = glyph("Pane", "columns-2", Look::Purpose(Purpose::Pane));
pub const WINDOW: Brand = glyph("Window", "app-window", Look::Purpose(Purpose::Window));
pub const TOOL: Brand = glyph("Tool", "hammer", Look::Neutral);
pub const APP: Brand = glyph("App", "settings", Look::Neutral);
// The one place the chrome names a color: a brand's fill and glyph belong to the brand, never the theme.
const fn brand(name: &'static str, mark: &'static str, fill: u32, glyph: u32) -> Brand {
    scaled(name, mark, fill, glyph, 1000)
}

const fn scaled(
    name: &'static str,
    mark: &'static str,
    fill: u32,
    glyph: u32,
    scale: u16,
) -> Brand {
    Brand {
        name,
        mark: Mark::Brand(mark),
        look: Look::Brand {
            fill: rgb(fill),
            glyph: rgb(glyph),
        },
        scale: (scale as u32 * BRAND_SCALE as u32 / 1000) as u16,
        hue: None,
    }
}

const fn artwork(name: &'static str, mark: &'static str, fill: u32) -> Brand {
    Brand {
        name,
        mark: Mark::Artwork(mark),
        look: Look::Artwork { fill: rgb(fill) },
        scale: BRAND_SCALE,
        hue: None,
    }
}

const fn rgb(hex: u32) -> Rgb {
    Rgb::new((hex >> 16) as u8, (hex >> 8) as u8, hex as u8)
}

const AGENTS: &[(&[&str], Brand)] = &[
    (
        &["claude"],
        brand("Claude Code", "claude", 0xD97757, 0xFFFFFF),
    ),
    (&["codex"], brand("Codex", "openai", 0xFFFFFF, 0x0D0D0D)),
    (
        &["agy", "antigravity"],
        brand("Antigravity", "antigravity", 0x0F1117, 0xFFFFFF),
    ),
    (&["gemini"], artwork("Gemini", "gemini-color", 0xFFFFFF)),
    (
        &["cursor-agent", "cursor"],
        brand("Cursor", "cursor", 0x000000, 0xFFFFFF),
    ),
    (&["grok"], brand("Grok", "grok", 0x000000, 0xFFFFFF)),
    (
        &["copilot"],
        brand("Copilot", "copilot", 0x0D1117, 0xFFFFFF),
    ),
    (
        &["opencode"],
        scaled("OpenCode", "opencode", 0x0A0A0A, 0xF1ECEC, 900),
    ),
    (&["pi"], artwork("Pi", "pi-agent", 0x141414)),
    (&["ollama"], brand("Ollama", "ollama", 0xFFFFFF, 0x000000)),
];

const PROGRAMS: &[(&[&str], Brand)] = &[
    (&["nvim"], brand("Neovim", "neovim", 0x57A143, 0xFFFFFF)),
    (
        &["vim", "vi", "view"],
        brand("Vim", "vim", 0x019733, 0xFFFFFF),
    ),
    (
        &["emacs", "emacsclient"],
        brand("Emacs", "emacs", 0x7F5AB6, 0xFFFFFF),
    ),
    (
        &["hx", "helix"],
        brand("Helix", "helix", 0x281733, 0xFFFFFF),
    ),
    (
        &["git", "lazygit", "tig", "gitui"],
        brand("Git", "git", 0xF05032, 0xFFFFFF),
    ),
    (&["gh"], brand("GitHub", "github", 0x181717, 0xFFFFFF)),
    (
        &["docker", "docker-compose", "lazydocker"],
        brand("Docker", "docker", 0x2496ED, 0xFFFFFF),
    ),
    (&["podman"], brand("Podman", "podman", 0x892CA0, 0xFFFFFF)),
    (
        &["kubectl", "k9s", "kubectx", "minikube"],
        brand("Kubernetes", "kubernetes", 0x326CE5, 0xFFFFFF),
    ),
    (
        &["terraform"],
        brand("Terraform", "terraform", 0x844FBA, 0xFFFFFF),
    ),
    (
        &["psql", "pgcli", "postgres"],
        brand("PostgreSQL", "postgres", 0x4169E1, 0xFFFFFF),
    ),
    (
        &["mysql", "mycli"],
        brand("MySQL", "mysql", 0x00546B, 0xFFFFFF),
    ),
    (
        &["sqlite3", "litecli"],
        brand("SQLite", "sqlite", 0x003B57, 0xFFFFFF),
    ),
    (
        &["redis-cli", "redis-server"],
        brand("Redis", "redis", 0xFF4438, 0xFFFFFF),
    ),
    (
        &["python", "ipython", "bpython"],
        brand("Python", "python", 0x3776AB, 0xFFD43B),
    ),
    (&["node"], brand("Node.js", "nodedotjs", 0x5FA04E, 0xFFFFFF)),
    (&["npm", "npx"], brand("npm", "npm", 0xCB3837, 0xFFFFFF)),
    (
        &["pnpm", "pnpx"],
        scaled("pnpm", "pnpm", 0x222222, 0xF69220, 900),
    ),
    (&["yarn"], brand("Yarn", "yarn", 0x2C8EBF, 0xFFFFFF)),
    (&["bun", "bunx"], brand("Bun", "bun", 0xFBF0DF, 0x14151A)),
    (&["deno"], brand("Deno", "deno", 0x000000, 0xFFFFFF)),
    (
        &["cargo", "rustc", "rustup"],
        brand("Rust", "rust", 0xB7410E, 0xFFFFFF),
    ),
    (&["go"], scaled("Go", "go", 0x00ADD8, 0xFFFFFF, 1250)),
    (
        &["ruby", "irb", "bundle", "rails", "rake"],
        brand("Ruby", "ruby", 0xCC342D, 0xFFFFFF),
    ),
    (
        &["swift", "swiftc"],
        brand("Swift", "swift", 0xF05138, 0xFFFFFF),
    ),
    (&["brew"], brand("Homebrew", "homebrew", 0xFBB040, 0x2E2A24)),
    (&["tmux"], brand("tmux", "tmux", 0x1BB91F, 0xFFFFFF)),
    (&["htop"], brand("htop", "htop", 0x111111, 0x6EE07A)),
    (&["linear"], brand("Linear", "linear", 0x222326, 0xF7F8F8)),
    (
        &["spotify_player", "spt"],
        brand("Spotify", "spotify", 0x121212, 0x1ED760),
    ),
    (&["slack"], brand("Slack", "slack", 0x4A154B, 0xFFFFFF)),
    (
        &[
            "aider", "amp", "goose", "crush", "llm", "aichat", "mods", "qwen",
        ],
        UNKNOWN_AGENT,
    ),
    (
        &["ssh", "mosh", "et", "autossh"],
        kind("Remote", "server", AccentSlot::Blue),
    ),
    (
        &["sleep", "wait", "watch"],
        kind("Timer", "hourglass", AccentSlot::Yellow),
    ),
    (
        &[
            "make",
            "cmake",
            "ninja",
            "xcodebuild",
            "gradle",
            "mvn",
            "bazel",
        ],
        kind("Build", "hammer", AccentSlot::Yellow),
    ),
    (
        &[
            "pip", "pip3", "pipx", "uv", "poetry", "apt", "apt-get", "gem", "conda",
        ],
        kind("Package", "package", AccentSlot::Yellow),
    ),
    (
        &["pytest", "jest", "vitest", "mocha"],
        kind("Tests", "flask-conical", AccentSlot::Green),
    ),
    (
        &["yazi", "lf", "ranger", "nnn", "broot", "mc"],
        kind("Files", "folder", AccentSlot::Blue),
    ),
    (
        &["fzf", "rg", "fd", "grep", "ag"],
        kind("Search", "search", AccentSlot::Cyan),
    ),
    (
        &["less", "more", "man", "bat", "glow"],
        kind("Reader", "file-text", AccentSlot::Cyan),
    ),
    (
        &["tail", "journalctl", "lnav"],
        kind("Logs", "scroll-text", AccentSlot::Yellow),
    ),
    (
        &["top", "btop", "btm", "glances", "iotop"],
        kind("Monitor", "gauge", AccentSlot::Green),
    ),
    (
        &["curl", "wget", "http", "https", "xh"],
        kind("HTTP", "send", AccentSlot::Blue),
    ),
    (
        &["zellij", "screen"],
        kind("Multiplexer", "columns-2", AccentSlot::Magenta),
    ),
    (
        &["gpg", "pass", "age", "op"],
        kind("Secrets", "key-round", AccentSlot::Magenta),
    ),
    (
        &["usql", "duckdb"],
        kind("Database", "database", AccentSlot::Cyan),
    ),
    (
        &["nano", "micro", "kak", "pico"],
        kind("Editor", "text-cursor-input", AccentSlot::Green),
    ),
];

// An agent name this short is also an ordinary word, so only the program position of a title may match it.
const DISTINCT_NAME: usize = 5;

impl Brand {
    /// The icon theme name of the mark.
    pub fn icon(&self) -> String {
        match self.mark {
            Mark::Brand(mark) => ["zen-brand", mark, "symbolic"].join("-"),
            Mark::Artwork(mark) => ["zen-brand", mark].join("-"),
            Mark::Glyph(mark) => ["zen-chip", mark, "symbolic"].join("-"),
            Mark::Symbol(icon) => icon.into(),
        }
    }

    /// The mark's side as a share of the chip's glyph box.
    pub fn scale(&self) -> f64 {
        f64::from(self.scale) / 1000.
    }

    /// The stylesheet class that scales the mark inside the chip's glyph box.
    pub fn scale_class(&self) -> String {
        format!("scale-{}", self.scale)
    }

    /// The hue a solid chip takes beside `accent`: a kind steps aside when the accent shares its family.
    pub fn solid_hue(&self, accent: AccentSlot) -> Option<AccentSlot> {
        match (self.look, self.hue) {
            (Look::Neutral, Some(hue)) => (hue.family() != accent.family()).then_some(hue),
            _ => self.look.hue(accent),
        }
    }

    /// The stylesheet class that names how the chip paints, one per look the stylesheet draws.
    pub fn paint(&self) -> String {
        match (self.look, self.hue) {
            (Look::Brand { .. } | Look::Artwork { .. }, _) => format!("brand-{}", self.mark_name()),
            (Look::Neutral, Some(hue)) => format!("kind-{}", hue.name()),
            (Look::Neutral, None) => "neutral".into(),
            (Look::Muted, _) => "muted".into(),
            (Look::Faint, _) => "faint".into(),
            (Look::Purpose(purpose), _) => format!("purpose-{}", purpose.name()),
            (Look::Accent, _) => "accent".into(),
            (Look::Warning, _) => "warning".into(),
        }
    }

    fn mark_name(&self) -> &'static str {
        match self.mark {
            Mark::Brand(mark) | Mark::Artwork(mark) | Mark::Glyph(mark) | Mark::Symbol(mark) => {
                mark
            }
        }
    }

    /// The mark's file in the Mac app's resources.
    #[cfg(test)]
    fn resource(&self) -> String {
        format!("{}.svg", self.mark_name())
    }

    /// One chip for every paint the stylesheet draws: each brand, each kind's hue and each other look.
    pub fn paints() -> Vec<Brand> {
        let listed = AGENTS.iter().chain(PROGRAMS).map(|(_, brand)| *brand);
        let looks = [
            Look::Neutral,
            Look::Muted,
            Look::Faint,
            Look::Accent,
            Look::Warning,
        ]
        .into_iter()
        .chain(Purpose::ALL.map(Look::Purpose))
        .map(|look| glyph("", "terminal", look));
        let mut paints: Vec<Brand> = Vec::new();
        for brand in looks.chain([SHELL]).chain(listed) {
            if !paints.iter().any(|known| known.paint() == brand.paint()) {
                paints.push(brand)
            }
        }
        paints
    }

    /// Every brand a chip can show: each listed program and agent, and each fixed chip.
    pub fn all() -> impl Iterator<Item = Brand> {
        let listed = AGENTS.iter().chain(PROGRAMS).map(|(_, brand)| *brand);
        [
            SHELL,
            UNKNOWN_AGENT,
            WORKSPACE,
            TAB,
            PANE,
            WINDOW,
            TOOL,
            APP,
        ]
        .into_iter()
        .chain(listed)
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

    /// The chip a tool float's `icon:` draws, as `ProcessIcon.toolFloat`: a picked brand mark in its brand's colors,
    /// else a symbol Linux bundles on the neutral chip. `None` for any other name.
    pub fn of_tool_icon(icon: &str) -> Option<Brand> {
        if super::symbols::BRANDS.contains(&icon) {
            let mark = if icon == "gemini" {
                "gemini-color"
            } else {
                icon
            };
            let mut table = AGENTS.iter().chain(PROGRAMS).map(|(_, brand)| *brand);
            return table
                .find(|brand| brand.mark_name() == mark && !matches!(brand.mark, Mark::Glyph(_)));
        }
        let icon = super::symbols::symbol(icon)?;
        Some(Brand {
            mark: Mark::Symbol(icon),
            ..glyph("Tool", "hammer", Look::Neutral)
        })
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
    /// its title names, else the shell's. A title that starts with a path names a folder, not a program, and one
    /// that starts with a capital is prose, not a command.
    pub fn of_pane(agent: Option<&str>, title: &str) -> Brand {
        let lower = title.to_lowercase();
        let typed = |token: &&str| !token.contains('/') && token.to_lowercase() == *token;
        let command = title.split_whitespace().next().filter(typed);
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
        assert_eq!(Brand::of_agent("codex").resource(), "openai.svg");
        assert_eq!(Brand::of_agent("agy").name, "Antigravity");
        assert_eq!(Brand::of_agent("pi").resource(), "pi-agent.svg");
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
        assert_eq!(Brand::of_pane(None, "make test").name, "Build");
        assert_eq!(Brand::of_pane(None, "Make the tests pass"), SHELL);
        assert_eq!(
            Brand::of_pane(Some("agent"), "Watch the logs"),
            UNKNOWN_AGENT
        );
        assert_eq!(Brand::of_pane(None, "drucial@desk:~"), SHELL);
        assert_eq!(Brand::of_pane(None, ""), SHELL);
    }

    #[test]
    fn every_mark_and_every_picker_brand_is_bundled_from_the_mac_resources() {
        let root = Path::new(env!("CARGO_MANIFEST_DIR"));
        let manifest = fs::read_to_string(root.join("icons.gresource.xml")).unwrap();
        let marks = root.join("../../../Sources/ZenTerm/Resources");
        let mut entries = std::collections::BTreeSet::new();
        for brand in Brand::all() {
            let file = brand.resource();
            let folder = if matches!(brand.mark, Mark::Glyph(_)) {
                "chips"
            } else {
                "brands"
            };
            let entry = format!(
                "<file alias=\"{}.svg\" preprocess=\"xml-stripblanks\">{folder}/{file}</file>",
                brand.icon()
            );
            assert!(manifest.contains(&entry), "{entry}");
            let svg = fs::read_to_string(marks.join(&file)).unwrap();
            let stroked = svg.contains("stroke=");
            assert_eq!(stroked, folder == "chips", "{file}");
            entries.insert(entry);
        }
        for picked in super::super::symbols::BRANDS {
            let entry = format!(
                "<file alias=\"zen-brand-{picked}-symbolic.svg\" preprocess=\"xml-stripblanks\">brands/{picked}.svg</file>"
            );
            assert!(manifest.contains(&entry), "{entry}");
            assert!(marks.join(format!("{picked}.svg")).exists(), "{picked}");
            entries.insert(entry);
        }
        let listed = manifest.matches(">brands/").count() + manifest.matches(">chips/").count();
        assert_eq!(listed, entries.len());
    }

    #[test]
    fn a_kind_steps_aside_for_an_accent_of_its_family_and_a_brand_keeps_none() {
        let build = Brand::of_program("make").unwrap();
        assert_eq!(build.name, "Build");
        assert_eq!(build.solid_hue(AccentSlot::Blue), Some(AccentSlot::Yellow));
        assert_eq!(build.solid_hue(AccentSlot::BrightYellow), None);
        assert_eq!(SHELL.solid_hue(AccentSlot::Blue), None);
        assert_eq!(
            Brand::of_program("nvim")
                .unwrap()
                .solid_hue(AccentSlot::Blue),
            None
        );
    }

    #[test]
    fn each_group_takes_its_hue_and_its_fallback_beside_an_accent_of_that_family() {
        use AccentSlot::*;
        let hues = |accent| Purpose::ALL.map(|purpose| purpose.hue(accent));
        assert_eq!(
            hues(Blue),
            [Some(Blue), Some(Cyan), Some(Yellow), Some(Magenta)]
        );
        assert_eq!(
            hues(BrightCyan),
            [Some(BrightCyan), Some(Magenta), Some(Yellow), Some(Blue)]
        );
        assert_eq!(
            hues(Yellow),
            [Some(Yellow), Some(Cyan), Some(Green), Some(Blue)]
        );
        assert_eq!(hues(White), [None, Some(Cyan), Some(Yellow), Some(Blue)]);
        assert_eq!(hues(BrightBlack)[0], None);
        assert_eq!(Look::Accent.hue(Red), Some(Red));
    }

    #[test]
    fn every_program_and_agent_the_mac_names_takes_its_chip() {
        let root = Path::new(env!("CARGO_MANIFEST_DIR"));
        let swift =
            fs::read_to_string(root.join("../../../Sources/ZenTerm/UI/ProcessIcon.swift")).unwrap();
        let table = |name: &str| {
            let start = swift.find(&format!("static let {name}:")).unwrap();
            let body = &swift[start..];
            body[..body.find("\n    ]").unwrap()].to_owned()
        };
        let rows = |text: String| -> Vec<(Vec<String>, String)> {
            text.lines()
                .filter_map(|line| {
                    let names = line.split_once("([")?.1.split_once("],")?;
                    let label = names.1.split_once("(\"")?.1.split_once('"')?.0;
                    let names = names
                        .0
                        .split(',')
                        .map(|n| n.trim().trim_matches('"').to_owned());
                    Some((names.collect(), label.to_owned()))
                })
                .collect()
        };
        let (agents, programs) = (rows(table("agents")), rows(table("programs")));
        assert!(
            agents.len() >= 10 && programs.len() >= 30,
            "the Mac tables did not parse"
        );
        for (names, label) in programs {
            for name in names {
                assert_eq!(
                    Brand::of_program(&name).map(|b| b.name),
                    Some(label.as_str()),
                    "{name}"
                );
            }
        }
        for (names, label) in agents {
            for name in names {
                assert_eq!(Brand::of_agent(&name).name, label, "{name}");
            }
        }
    }

    #[test]
    fn a_program_takes_the_macs_brand_colors_and_scale() {
        let colors = |program| match Brand::of_program(program).unwrap().look {
            Look::Brand { fill, glyph } => (fill.hex(), glyph.hex()),
            look => panic!("{look:?}"),
        };
        assert_eq!(colors("claude"), ("#d97757".into(), "#ffffff".into()));
        assert_eq!(colors("python3"), ("#3776ab".into(), "#ffd43b".into()));
        assert_eq!(colors("codex"), ("#ffffff".into(), "#0d0d0d".into()));
        let scale = |program| Brand::of_program(program).unwrap().scale();
        assert_eq!(scale("nvim"), 0.9);
        assert_eq!(scale("go"), 1.125);
        assert_eq!(scale("pnpm"), 0.81);
        assert_eq!(scale("make"), 1.05);
        let gemini = Brand::of_agent("gemini");
        assert_eq!(gemini.look, Look::Artwork { fill: Rgb::WHITE });
        assert_eq!(gemini.icon(), "zen-brand-gemini-color");
        assert_eq!(Brand::of_program("make").unwrap().paint(), "kind-yellow");
        assert_eq!(colors("redis-cli").0, "#ff4438");
    }

    #[test]
    fn a_tool_floats_icon_draws_a_bundled_brand_in_its_colors_else_a_mapped_symbol_on_the_neutral_chip()
     {
        for name in crate::chrome::symbols::BRANDS {
            let brand = Brand::of_tool_icon(name).unwrap_or_else(|| panic!("{name} has no chip"));
            assert!(
                !matches!(brand.mark, Mark::Glyph(_) | Mark::Symbol(_)),
                "{name}"
            );
        }
        let cpu = Brand::of_tool_icon("cpu").unwrap();
        assert_eq!(cpu.mark, Mark::Symbol("zen-symbol-cpu-symbolic"));
        assert_eq!(cpu.look, TOOL.look);
        assert_eq!(Brand::of_tool_icon("filemenu.and.selection"), None);
    }

    #[test]
    fn every_paint_class_is_listed_once() {
        let paints = Brand::paints();
        for brand in Brand::all() {
            assert!(
                paints.iter().any(|p| p.paint() == brand.paint()),
                "{brand:?}"
            );
        }
        let mut classes: Vec<String> = paints.iter().map(Brand::paint).collect();
        classes.sort();
        classes.dedup();
        assert_eq!(classes.len(), paints.len());
    }
}
