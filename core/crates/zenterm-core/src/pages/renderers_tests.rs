use super::renderers::*;
use super::scripts::DOCUMENTS_SCRIPT;

fn files() -> PageRendererFiles {
    PageRendererFiles {
        parser: Some("PARSER".into()),
        highlighter: Some("HIGHLIGHTER".into()),
        renderer: "RENDERER".into(),
        stylesheet: "a { color: red; }".into(),
    }
}

fn order(script: &str, parts: &[&str]) -> Vec<usize> {
    parts
        .iter()
        .map(|part| script.find(part).unwrap_or_else(|| panic!("{part}")))
        .collect()
}

#[test]
fn a_renderer_runs_after_the_document_checks_only_on_a_document_it_replaces() {
    let markdown = page_renderer_script(PageRenderer::Markdown, files());
    let held = order(
        &markdown,
        &[
            DOCUMENTS_SCRIPT,
            "if (zenDocument.rendersMarkdown()) {",
            "globalThis.zenMarkdownSetup = ",
            "PARSER",
            "globalThis.Prism = { manual: true",
            "HIGHLIGHTER",
            "RENDERER",
        ],
    );
    assert!(held.windows(2).all(|pair| pair[0] < pair[1]), "{held:?}");
    assert!(markdown.ends_with("RENDERER\n}"));
    assert!(markdown.contains(r#""stylesheet":"a { color: red; }""#));
}

#[test]
fn text_and_tables_carry_their_limits_and_only_text_is_colored() {
    let code = page_renderer_script(
        PageRenderer::Code,
        PageRendererFiles {
            parser: None,
            ..files()
        },
    );
    assert!(code.contains("if (zenDocument.showsCode()) {"));
    assert!(code.contains(r#""maxColored":500000"#) && code.contains(r#""maxNumbered":2000000"#));
    assert!(code.find("globalThis.Prism").unwrap() < code.find("HIGHLIGHTER").unwrap());
    let table = page_renderer_script(
        PageRenderer::Table,
        PageRendererFiles {
            parser: None,
            highlighter: None,
            ..files()
        },
    );
    assert!(
        table.contains("if (zenDocument.showsTable()) {") && table.contains(r#""maxCells":100000"#)
    );
    assert!(!table.contains("Prism"));
}
