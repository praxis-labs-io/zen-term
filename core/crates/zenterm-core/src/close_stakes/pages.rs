// Which pages close once the terminal that opened them ends, and which answer from a server says it did.

/// An open page, as the end of its parent reads it.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct OpenedPage {
    pub id: i64,
    /// The terminal that opened it, as `<server id>/t7`. `None` keeps the page open: a person opened it, or an older
    /// app saved only its parent's token.
    pub parent: Option<String>,
    pub outlives_parent: bool,
}

impl OpenedPage {
    fn closing_parent(&self) -> Option<&String> {
        self.parent.as_ref().filter(|_| !self.outlives_parent)
    }
}

/// The terminals whose end closes one of `pages`, each once.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn parents_closing_pages(pages: Vec<OpenedPage>) -> Vec<String> {
    let parents = pages.iter().filter_map(OpenedPage::closing_parent);
    let unique: std::collections::BTreeSet<&String> = parents.collect();
    unique.into_iter().cloned().collect()
}

/// The `pages` that close once the terminals `ended` have, by id.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn pages_closing_with(ended: Vec<String>, pages: Vec<OpenedPage>) -> Vec<i64> {
    let closes = |page: &&OpenedPage| page.closing_parent().is_some_and(|p| ended.contains(p));
    pages.iter().filter(closes).map(|page| page.id).collect()
}

/// Whether a terminal's own server answered that it ended: with its record in `state`, or a refusal of the kind
/// `refusal`, where `removed` says it ran the terminal once. One it lost and is to restart is still `live`, and a
/// server that did not answer said nothing.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn server_says_ended(state: Option<String>, refusal: Option<String>, removed: bool) -> bool {
    state.as_deref() == Some("finished") || (removed && refusal.as_deref() == Some("not_found"))
}
