// The source of the Markdown, text and table renderers a page runs, each built from the app's copy of its files.

use super::scripts::DOCUMENTS_SCRIPT;

/// In characters. Past the first a text file takes no colors, and past the second no numbers.
pub const MAX_COLORED: u32 = 500_000;
pub const MAX_NUMBERED: u32 = 2_000_000;
/// Past this many cells a table is cut: WebKit takes about half a second to lay them out.
pub const MAX_CELLS: u32 = 100_000;

/// A renderer that replaces what a document shows.
#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PageRenderer {
    Markdown,
    Code,
    Table,
}

/// A renderer's files. `parser` defines `markdownit`, `highlighter` defines `Prism`, and `renderer` reads its setup.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct PageRendererFiles {
    pub parser: Option<String>,
    pub highlighter: Option<String>,
    pub renderer: String,
    pub stylesheet: String,
}

/// The script that runs `renderer` from `files` in a document it replaces, in a content world of its own.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn page_renderer_script(renderer: PageRenderer, files: PageRendererFiles) -> String {
    let stylesheet = files.stylesheet;
    let (shows, marker, setup) = match renderer {
        PageRenderer::Markdown => (
            "rendersMarkdown",
            "zenMarkdownSetup",
            serde_json::json!({ "stylesheet": stylesheet }),
        ),
        PageRenderer::Code => (
            "showsCode",
            "zenCodeSetup",
            serde_json::json!({
                "stylesheet": stylesheet, "maxColored": MAX_COLORED, "maxNumbered": MAX_NUMBERED,
            }),
        ),
        PageRenderer::Table => (
            "showsTable",
            "zenTableSetup",
            serde_json::json!({ "stylesheet": stylesheet, "maxCells": MAX_CELLS }),
        ),
    };
    let mut parts = vec![
        DOCUMENTS_SCRIPT.to_string(),
        format!("if (zenDocument.{shows}()) {{"),
        format!("globalThis.{marker} = {setup};"),
    ];
    parts.extend(files.parser);
    if let Some(highlighter) = files.highlighter {
        parts
            .push("globalThis.Prism = { manual: true, disableWorkerMessageHandler: true };".into());
        parts.push(highlighter);
    }
    parts.push(files.renderer);
    parts.push("}".into());
    parts.join("\n")
}
