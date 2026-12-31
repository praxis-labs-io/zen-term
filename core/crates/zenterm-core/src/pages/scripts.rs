// Which scripts each document of a page runs, from its address and whether a folder serves it.

/// The renderers an app ships, which a page carries only when it has them.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct PageRenderers {
    pub markdown: bool,
    pub code: bool,
    pub table: bool,
}

/// The scripts a page's documents run.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct PageScripts {
    pub markdown: bool,
    pub served: bool,
    pub bridge: bool,
    pub code: bool,
    pub table: bool,
}

/// Which documents of a page take the theme.
#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PageThemeWhen {
    /// A dev server's or a site's page, which never sees a `--zen-*` variable.
    Never,
    /// Every document a served folder answers.
    Always,
    /// Only a document the Markdown renderer replaces.
    RendersMarkdown,
}

impl PageScripts {
    pub const fn theme(self) -> PageThemeWhen {
        if self.served {
            PageThemeWhen::Always
        } else if self.markdown {
            PageThemeWhen::RendersMarkdown
        } else {
            PageThemeWhen::Never
        }
    }
}

/// Which documents of a page carrying `scripts` take the theme.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn page_theme_when(scripts: PageScripts) -> PageThemeWhen {
    scripts.theme()
}

fn extension(path: &str) -> String {
    let name = path.rsplit('/').next().unwrap_or_default();
    match name.rfind('.') {
        Some(at) if at > 0 => name[at + 1..].to_ascii_lowercase(),
        _ => String::new(),
    }
}

/// Whether the address path `path` names a Markdown file.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn page_names_markdown(path: String) -> bool {
    matches!(extension(&path).as_str(), "md" | "markdown")
}

/// Whether the address path `path` names a CSV or TSV file, which shows as a table.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn page_names_table(path: String) -> bool {
    matches!(extension(&path).as_str(), "csv" | "tsv")
}

/// Whether the address path `path` may show as text with numbered, colored lines: no folder, page, Markdown or table.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn page_may_show_code(path: String) -> bool {
    !path.ends_with('/')
        && !matches!(extension(&path).as_str(), "html" | "htm")
        && !page_names_markdown(path.clone())
        && !page_names_table(path)
}

/// The scripts a document at the address path `path` runs. `served` says a served folder answers it and `loopback`
/// that it is http on this machine.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn page_scripts(
    path: Option<String>,
    served: bool,
    loopback: bool,
    renderers: PageRenderers,
) -> PageScripts {
    let names = |rule: fn(String) -> bool| path.clone().is_some_and(rule);
    PageScripts {
        markdown: renderers.markdown && names(page_names_markdown),
        served,
        bridge: served || loopback,
        code: renderers.code && served && names(page_may_show_code),
        table: renderers.table && served && names(page_names_table),
    }
}

/// The script both apps run before any other that asks what a document shows.
pub const DOCUMENTS_SCRIPT: &str = include_str!("scripts/documents.js");
/// The script that gives a document the theme, run after [`DOCUMENTS_SCRIPT`] in a world of its own.
pub const THEME_SCRIPT: &str = include_str!("scripts/theme.js");
/// The checks `window.zen.send` makes: a function of the byte limit that answers a function from a value to its JSON.
pub const BRIDGE_SCRIPT: &str = include_str!("scripts/bridge.js");
/// A function of how a message reaches the app, which forwards what a page logs.
pub const CONSOLE_SCRIPT: &str = include_str!("scripts/console.js");
/// The body of a function that answers the links a page shows.
pub const LINKS_SCRIPT: &str = include_str!("scripts/links.js");
/// The body of a function that answers the page's scrolling width and its viewport's.
pub const WIDTHS_SCRIPT: &str = include_str!("scripts/widths.js");
/// The end of the function `page.eval` runs once its script set `value`.
pub const RETURNS_JSON_SCRIPT: &str = include_str!("scripts/returns_json.js");

/// A script both apps run in a page, kept as one file.
#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PageScriptFile {
    Documents,
    Theme,
    Bridge,
    Console,
    Links,
    Widths,
    ReturnsJson,
}

/// The source of `file`.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn page_script_source(file: PageScriptFile) -> String {
    match file {
        PageScriptFile::Documents => DOCUMENTS_SCRIPT,
        PageScriptFile::Theme => THEME_SCRIPT,
        PageScriptFile::Bridge => BRIDGE_SCRIPT,
        PageScriptFile::Console => CONSOLE_SCRIPT,
        PageScriptFile::Links => LINKS_SCRIPT,
        PageScriptFile::Widths => WIDTHS_SCRIPT,
        PageScriptFile::ReturnsJson => RETURNS_JSON_SCRIPT,
    }
    .to_string()
}
