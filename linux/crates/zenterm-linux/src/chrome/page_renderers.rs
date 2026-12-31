// The Markdown, text and table renderers a page's documents run, carried for each load as the Mac's `PageUserScripts`
// carries them, and the Markdown renderer's requests for Mermaid and its failures.

use super::page_served::BASE_STYLESHEET;
use std::cell::{Cell, OnceCell, RefCell};
use webkit6::{javascriptcore as jsc, prelude::*};
use zenterm_core::pages::{
    PageRenderer, PageRendererFiles, PageRenderers, PageScripts, is_loopback_page,
    page_renderer_script, page_scripts,
};

/// The content world the Markdown renderer runs in, as the Mac's `PageMarkdown.world`.
pub const MARKDOWN_WORLD: &str = "markdown";
const MARKDOWN_HANDLER: &str = "zenMarkdown";
const MARKDOWN_IT: &str =
    include_str!("../../../../../Sources/AgentSetup/Pages/markdown/markdown-it.min.js");
const PRISM: &str = include_str!("../../../../../Sources/AgentSetup/Pages/markdown/prism.min.js");
const MARKDOWN: &str = include_str!("../../../../../Sources/AgentSetup/Pages/markdown/markdown.js");
const MARKDOWN_STYLESHEET: &str =
    include_str!("../../../../../Sources/AgentSetup/Pages/markdown/markdown.css");
const MERMAID: &str =
    include_str!("../../../../../Sources/AgentSetup/Pages/markdown/mermaid.min.js");
const CODE: &str = include_str!("../../../../../Sources/ZenTerm/Resources/page/code.js");
const CODE_STYLESHEET: &str =
    include_str!("../../../../../Sources/ZenTerm/Resources/page/code.css");
const CSV: &str = include_str!("../../../../../Sources/ZenTerm/Resources/page/csv.js");
const TABLE: &str = include_str!("../../../../../Sources/ZenTerm/Resources/page/table.js");
const TABLE_STYLESHEET: &str =
    include_str!("../../../../../Sources/ZenTerm/Resources/page/table.css");
const REDRAWS: &str = "globalThis.zenMarkdown?.redraw(); null";
const AWAITS_DIAGRAMS: &str = "await globalThis.zenMarkdown?.drawn(); return true;";

thread_local! {
    static SCRIPTS: [OnceCell<webkit6::UserScript>; 3] = Default::default();
}

// Each renderer is over 100 KB of source, so it is built once and only a load that shows its kind of file carries it.
fn script(renderer: PageRenderer) -> webkit6::UserScript {
    let (slot, world) = match renderer {
        PageRenderer::Markdown => (0, MARKDOWN_WORLD),
        PageRenderer::Code => (1, "code"),
        PageRenderer::Table => (2, "table"),
    };
    SCRIPTS.with(|scripts| {
        scripts[slot]
            .get_or_init(|| {
                webkit6::UserScript::for_world(
                    &page_renderer_script(renderer, files(renderer)),
                    webkit6::UserContentInjectedFrames::TopFrame,
                    webkit6::UserScriptInjectionTime::End,
                    world,
                    &[],
                    &[],
                )
            })
            .clone()
    })
}

fn files(renderer: PageRenderer) -> PageRendererFiles {
    match renderer {
        PageRenderer::Markdown => PageRendererFiles {
            parser: Some(MARKDOWN_IT.into()),
            highlighter: Some(PRISM.into()),
            renderer: MARKDOWN.into(),
            stylesheet: format!("{BASE_STYLESHEET}\n{MARKDOWN_STYLESHEET}"),
        },
        PageRenderer::Code => PageRendererFiles {
            parser: None,
            highlighter: Some(PRISM.into()),
            renderer: CODE.into(),
            stylesheet: format!("{MARKDOWN_STYLESHEET}\n{CODE_STYLESHEET}"),
        },
        PageRenderer::Table => PageRendererFiles {
            parser: None,
            highlighter: None,
            renderer: format!("{CSV}\n{TABLE}"),
            stylesheet: TABLE_STYLESHEET.into(),
        },
    }
}

#[derive(Default)]
pub struct Renderers {
    carried: Cell<PageScripts>,
    added: RefCell<Vec<webkit6::UserScript>>,
}

impl Renderers {
    /// Carries the renderers the document at `address` runs, from the core's rule, before WebKit makes it, and answers
    /// whether it runs any.
    pub fn carry(
        &self,
        scripts: &webkit6::UserContentManager,
        address: &str,
        served: bool,
    ) -> bool {
        let uri = gtk4::glib::Uri::parse(address, gtk4::glib::UriFlags::NONE).ok();
        let path = uri.as_ref().map(|uri| uri.path().to_string());
        let loopback = uri.as_ref().is_some_and(|uri| {
            is_loopback_page(&uri.scheme(), uri.host().as_deref().unwrap_or_default())
        });
        let renderers = PageRenderers {
            markdown: true,
            code: true,
            table: true,
        };
        let next = page_scripts(path, served, loopback, renderers);
        let renders = next.markdown || next.code || next.table;
        if next == self.carried.replace(next) {
            return renders;
        }
        for old in self.added.take() {
            scripts.remove_script(&old)
        }
        let carried = [
            (next.markdown, PageRenderer::Markdown),
            (next.code, PageRenderer::Code),
            (next.table, PageRenderer::Table),
        ];
        let added: Vec<_> = carried
            .into_iter()
            .filter(|(carries, _)| *carries)
            .map(|(_, renderer)| script(renderer))
            .collect();
        for script in &added {
            scripts.add_script(script)
        }
        self.added.replace(added);
        renders
    }

    pub fn carries_markdown(&self) -> bool {
        self.carried.get().markdown
    }

    /// Answers the Markdown renderer: Mermaid for a document that draws a diagram, and `failed` with the console
    /// entry for a diagram it could not draw.
    pub fn connect(
        scripts: &webkit6::UserContentManager,
        view: gtk4::glib::WeakRef<webkit6::WebView>,
        failed: impl Fn(String) + 'static,
    ) {
        scripts.register_script_message_handler_with_reply(MARKDOWN_HANDLER, Some(MARKDOWN_WORLD));
        scripts.connect_script_message_with_reply_received(
            Some(MARKDOWN_HANDLER),
            move |_, body, reply| {
                let request: serde_json::Value = body
                    .to_json(0)
                    .and_then(|json| serde_json::from_str(&json).ok())
                    .unwrap_or_default();
                let null = || {
                    body.context()
                        .map(|context| jsc::Value::new_null(&context))
                        .unwrap_or_else(|| jsc::Value::new_null(&jsc::Context::new()))
                };
                if let Some(text) = request["error"].as_str() {
                    let source = request["source"].as_str();
                    failed(
                        serde_json::json!({"kind": "error", "text": text, "source": source})
                            .to_string(),
                    );
                    reply.return_value(&null());
                } else if request["load"] == "mermaid"
                    && let Some(view) = view.upgrade()
                {
                    let (reply, done) = (reply.clone(), null());
                    view.evaluate_javascript(
                        &format!("{MERMAID}\n;null"),
                        Some(MARKDOWN_WORLD),
                        None,
                        None::<&gtk4::gio::Cancellable>,
                        move |loaded| match loaded {
                            Ok(_) => reply.return_value(&done),
                            Err(error) => reply.return_error_message(error.message()),
                        },
                    );
                } else {
                    reply.return_error_message("Unknown request")
                }
                true
            },
        );
    }

    /// Draws the document's diagrams again in the theme it holds now.
    pub fn redraw(view: &webkit6::WebView) {
        view.evaluate_javascript(
            REDRAWS,
            Some(MARKDOWN_WORLD),
            None,
            None::<&gtk4::gio::Cancellable>,
            |_| {},
        );
    }

    /// Calls `drawn` once the document's diagrams have drawn, or at once on a document with none.
    pub fn when_drawn(view: &webkit6::WebView, drawn: impl FnOnce() + 'static) {
        view.call_async_javascript_function(
            AWAITS_DIAGRAMS,
            None,
            Some(MARKDOWN_WORLD),
            None,
            None::<&gtk4::gio::Cancellable>,
            move |_| drawn(),
        );
    }
}
