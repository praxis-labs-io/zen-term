// The icon a saved SF Symbol name or brand mark name draws on Linux: a machine's icon, and a tool float's `icon:`.

/// The SF Symbol names Linux draws, each with the bundled icon that stands for it: the Mac's machine symbols, every
/// symbol in its tool float icon picker (`IconCatalog.symbols`), Scratch's, and the other common names it titles.
const SYMBOLS: &[(&str, &str)] = &[
    ("laptopcomputer", "zen-machine-laptop-symbolic"),
    ("desktopcomputer", "zen-machine-desktop-symbolic"),
    ("server.rack", "zen-machine-server-symbolic"),
    ("macmini", "zen-machine-mini-symbolic"),
    ("display", "zen-machine-display-symbolic"),
    ("network", "zen-machine-network-symbolic"),
    ("briefcase", "zen-machine-briefcase-symbolic"),
    ("house", "zen-machine-house-symbolic"),
    ("square.grid.2x2", "zen-machines-all-symbolic"),
    ("square.on.square", "zen-symbol-copy-symbolic"),
    ("square.fill.on.square", "zen-float-symbolic"),
    ("terminal", "zen-terminal-symbolic"),
    ("curlybraces.square", "zen-symbol-braces-symbolic"),
    ("applescript", "zen-symbol-scroll-text-symbolic"),
    ("play.rectangle", "zen-symbol-square-play-symbolic"),
    ("ladybug", "zen-symbol-bug-symbolic"),
    ("hammer", TOOL_ICON),
    ("flask", "zen-symbol-flask-conical-symbolic"),
    ("flowchart", "zen-symbol-workflow-symbolic"),
    ("bolt", "zen-symbol-zap-symbolic"),
    ("flame", "zen-symbol-flame-symbolic"),
    ("gearshape", "zen-settings-symbolic"),
    ("switch.2", "zen-symbol-toggle-right-symbolic"),
    ("gauge.with.needle", "zen-symbol-gauge-symbolic"),
    ("stopwatch", "zen-symbol-timer-symbolic"),
    ("chart.bar", "zen-symbol-chart-column-symbolic"),
    (
        "waveform.path.ecg.rectangle",
        "zen-symbol-activity-symbolic",
    ),
    ("cpu", "zen-symbol-cpu-symbolic"),
    ("memorychip", "zen-symbol-memory-stick-symbolic"),
    ("cube", "zen-symbol-box-symbolic"),
    ("shippingbox", "zen-symbol-package-symbolic"),
    (
        "antenna.radiowaves.left.and.right",
        "zen-symbol-radio-tower-symbolic",
    ),
    ("cloud", "zen-symbol-cloud-symbolic"),
    ("externaldrive", "zen-machine-mini-symbolic"),
    ("cylinder.split.1x2", "zen-symbol-database-symbolic"),
    ("tablecells", "zen-symbol-table-symbolic"),
    ("archivebox", "zen-symbol-archive-symbolic"),
    ("doc.text", "zen-symbol-file-text-symbolic"),
    ("square.text.square", "zen-symbol-notepad-text-symbolic"),
    ("list.bullet.rectangle", "zen-symbol-logs-symbolic"),
    (
        "list.bullet.clipboard",
        "zen-symbol-clipboard-list-symbolic",
    ),
    ("flag", "zen-symbol-flag-symbolic"),
    ("magnifyingglass", "zen-search-symbolic"),
    ("folder", "zen-folder-symbolic"),
    ("folder.badge.gearshape", "zen-symbol-folder-cog-symbolic"),
    ("envelope", "zen-symbol-mail-symbolic"),
    (
        "bubble.left.and.bubble.right",
        "zen-symbol-messages-square-symbolic",
    ),
    ("paperplane", "zen-symbol-send-symbolic"),
    ("lock", "zen-symbol-lock-symbolic"),
    ("key", "zen-symbol-key-round-symbolic"),
    ("shield", "zen-symbol-shield-symbolic"),
    ("brain", "zen-symbol-brain-symbolic"),
    ("sparkles", "zen-symbol-sparkles-symbolic"),
    ("atom", "zen-symbol-atom-symbolic"),
    ("puzzlepiece", "zen-symbol-puzzle-symbolic"),
    ("waveform", "zen-symbol-audio-waveform-symbolic"),
    ("rectangle.3.group", "zen-symbol-columns-3-symbolic"),
    (
        "chevron.left.forwardslash.chevron.right",
        "zen-symbol-code-symbolic",
    ),
    ("wrench.and.screwdriver", "zen-symbol-wrench-symbolic"),
    (
        "slider.horizontal.3",
        "zen-symbol-sliders-horizontal-symbolic",
    ),
    (
        "chart.line.uptrend.xyaxis",
        "zen-symbol-chart-line-symbolic",
    ),
    ("arrow.triangle.branch", "zen-symbol-git-branch-symbolic"),
    (
        "arrow.triangle.pull",
        "zen-symbol-git-pull-request-symbolic",
    ),
    ("plus.forwardslash.minus", "zen-symbol-diff-symbolic"),
    ("note.text", "zen-symbol-notebook-text-symbolic"),
];

/// The hammer, the one icon a tool float shows for a name Linux does not bundle, as the Mac's `ProcessIcon.tool`.
pub const TOOL_ICON: &str = "zen-symbol-hammer-symbolic";

/// `IconCatalog.brands` on the Mac, each bundled as `zen-brand-<name>-symbolic`.
pub const BRANDS: &[&str] = &[
    "git",
    "github",
    "linear",
    "neovim",
    "vim",
    "emacs",
    "helix",
    "claude",
    "openai",
    "antigravity",
    "gemini",
    "copilot",
    "opencode",
    "ollama",
    "docker",
    "kubernetes",
    "postgres",
    "sqlite",
    "slack",
    "spotify",
    "cursor",
    "grok",
];

/// The bundled icon an SF Symbol name stands for, or `None` for one Linux does not bundle.
pub fn symbol(name: &str) -> Option<&'static str> {
    SYMBOLS
        .iter()
        .find(|(symbol, _)| *symbol == name)
        .map(|&(_, icon)| icon)
}

/// The mark a saved name draws: its brand mark, else its SF Symbol's icon, or `None` for any other name.
pub fn mark(name: &str) -> Option<String> {
    let brand = BRANDS
        .contains(&name)
        .then(|| ["zen-brand", name, "symbolic"].join("-"));
    brand.or_else(|| symbol(name).map(str::to_string))
}

/// The icon a tool float's toolbar button draws for its `icon:`, as `mark` reads it, else the standard tool icon.
pub fn tool_mark(name: &str) -> String {
    mark(name).unwrap_or_else(|| TOOL_ICON.to_string())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_brand_and_a_common_symbol_draw_a_bundled_icon_and_any_other_name_none() {
        let brand = ["zen-brand", "git", "symbolic"].join("-");
        assert_eq!(mark("git"), Some(brand));
        let gauge = mark("gauge.with.needle");
        assert_eq!(gauge.as_deref(), Some("zen-symbol-gauge-symbolic"));
        let laptop = mark("laptopcomputer");
        assert_eq!(laptop.as_deref(), Some("zen-machine-laptop-symbolic"));
        assert_eq!(mark("hammer").as_deref(), Some(TOOL_ICON));
        assert_eq!(mark("htop"), None);
        assert_eq!(mark(""), None);
        assert_eq!(tool_mark("htop"), TOOL_ICON);
        assert_eq!(tool_mark("cpu"), "zen-symbol-cpu-symbolic");
    }

    #[test]
    fn every_mark_the_map_names_is_bundled() {
        let manifest = include_str!("../../icons.gresource.xml");
        for (_, icon) in SYMBOLS {
            assert!(
                manifest.contains(&format!(">{icon}.svg<")),
                "{icon} is not bundled"
            );
        }
        for brand in BRANDS {
            let alias = format!("alias=\"zen-brand-{brand}-symbolic.svg\"");
            assert!(manifest.contains(&alias), "{brand} is not bundled");
        }
    }
}
