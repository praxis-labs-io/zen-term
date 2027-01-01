pub mod document;
pub mod merge;
mod tab_merge;
#[cfg(test)]
mod tests;
mod unnamed;

pub use document::{
    AgentNavigation, Axis, CURRENT_SCHEMA, DOCUMENT_NAME, Drawers, Float, LayoutDocument,
    LayoutUnreadableError, PAGELESS_SCHEMA, Page, Pane, Recipe, Record, ServerIds, Tab, Terminal,
    WRITE_RETRIES, Workspace, Worktree,
};
pub use merge::merged as merge_layouts;

use std::collections::{HashMap, HashSet};
use uuid::Uuid;

fn parse_uuid(raw: &str) -> Result<Uuid, LayoutUnreadableError> {
    Uuid::parse_str(raw).map_err(|e| LayoutUnreadableError::Damaged {
        message: format!("invalid UUID {raw:?}: {e}"),
    })
}

fn parse_doc_unvalidated(json: &[u8]) -> Result<LayoutDocument, LayoutUnreadableError> {
    document::deserialize_unbounded(json)
}

/// Decodes and validates a stored layout JSON document, migrating schema 1 when needed.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn layout_decode(json: Vec<u8>) -> Result<Vec<u8>, LayoutUnreadableError> {
    LayoutDocument::decode(&json)?.encode()
}

/// Encodes a layout document JSON payload with its computed schema and sorted keys.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn layout_encode(json: Vec<u8>) -> Result<Vec<u8>, LayoutUnreadableError> {
    parse_doc_unvalidated(&json)?.encode()
}

/// Translates a terminal address from `owner`'s document into this machine's local naming.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn layout_seen_address(
    address: String,
    owner: Option<String>,
    core: Option<String>,
    by_name: HashMap<String, String>,
) -> String {
    let ids = ServerIds { core, by_name };
    LayoutDocument::seen_address(&address, owner.as_deref(), &ids)
}

/// Translates a terminal address from this machine's naming into `owner`'s stored document format.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn layout_stored_address(
    address: String,
    owner: Option<String>,
    core: Option<String>,
    by_name: HashMap<String, String>,
) -> Option<String> {
    let ids = ServerIds { core, by_name };
    LayoutDocument::stored_address(&address, owner.as_deref(), &ids)
}

/// Translates all terminal addresses in a layout document from `owner`'s format into local naming.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn layout_seen(
    json: Vec<u8>,
    owner: Option<String>,
    core: Option<String>,
    by_name: HashMap<String, String>,
) -> Result<Vec<u8>, LayoutUnreadableError> {
    let ids = ServerIds { core, by_name };
    parse_doc_unvalidated(&json)?
        .seen(owner.as_deref(), &ids)
        .encode()
}

/// Translates all terminal addresses in a layout document into `owner`'s stored format.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn layout_stored(
    json: Vec<u8>,
    owner: Option<String>,
    document_core: Option<String>,
    ids_core: Option<String>,
    by_name: HashMap<String, String>,
) -> Result<Vec<u8>, LayoutUnreadableError> {
    let ids = ServerIds {
        core: ids_core,
        by_name,
    };
    parse_doc_unvalidated(&json)?
        .stored(owner.as_deref(), document_core, &ids)
        .encode()
}

/// Clears terminal addresses when the document came from another server store.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn layout_forgetting_terminals(
    json: Vec<u8>,
    core: Option<String>,
) -> Result<Vec<u8>, LayoutUnreadableError> {
    parse_doc_unvalidated(&json)?
        .forgetting_terminals(core.as_deref())
        .encode()
}

/// Removes panes, drawers, scratch, and floats matching `addresses`, collapsing empty tabs and workspaces.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn layout_removing_terminals(
    json: Vec<u8>,
    addresses: Vec<String>,
) -> Result<Vec<u8>, LayoutUnreadableError> {
    let set: HashSet<String> = addresses.into_iter().collect();
    parse_doc_unvalidated(&json)?
        .removing_terminals(&set)
        .encode()
}

/// Removes tab `tab_key` and its workspace when no tabs remain.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn layout_removing_tab(
    json: Vec<u8>,
    tab_key: String,
) -> Result<Vec<u8>, LayoutUnreadableError> {
    let key = parse_uuid(&tab_key)?;
    parse_doc_unvalidated(&json)?.removing_tab(key).encode()
}

/// Removes workspace `workspace_key`.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn layout_removing_workspace(
    json: Vec<u8>,
    workspace_key: String,
) -> Result<Vec<u8>, LayoutUnreadableError> {
    let key = parse_uuid(&workspace_key)?;
    parse_doc_unvalidated(&json)?
        .removing_workspace(key)
        .encode()
}

/// Normalizes a tab or workspace title, returning `None` when empty after trimming.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn layout_given_name(title: String) -> Option<String> {
    LayoutDocument::given_name(&title)
}

/// Renames tab `tab_key` to trimmed `title`, returning `None` when absent.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn layout_renaming_tab(
    json: Vec<u8>,
    tab_key: String,
    title: String,
) -> Result<Option<Vec<u8>>, LayoutUnreadableError> {
    let key = parse_uuid(&tab_key)?;
    match parse_doc_unvalidated(&json)?.renaming_tab(key, &title) {
        Some(doc) => doc.encode().map(Some),
        None => Ok(None),
    }
}

/// Renames workspace `workspace_key` to trimmed `title`, returning `None` when absent.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn layout_renaming_workspace(
    json: Vec<u8>,
    workspace_key: String,
    title: String,
) -> Result<Option<Vec<u8>>, LayoutUnreadableError> {
    let key = parse_uuid(&workspace_key)?;
    match parse_doc_unvalidated(&json)?.renaming_workspace(key, &title) {
        Some(doc) => doc.encode().map(Some),
        None => Ok(None),
    }
}

/// Three-way merges `mine` onto `stored` relative to `base`, preserving pane moves and concurrent edits.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn layout_merge(
    base_json: Vec<u8>,
    mine_json: Vec<u8>,
    stored_json: Vec<u8>,
) -> Result<Vec<u8>, LayoutUnreadableError> {
    let base = parse_doc_unvalidated(&base_json)?;
    let mine = parse_doc_unvalidated(&mine_json)?;
    let stored = parse_doc_unvalidated(&stored_json)?;
    merge_layouts(&base, &mine, &stored).encode()
}

/// Leaves out the unnamed panes of `json`, another writer's document, that `shown_json` does not show.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn layout_withholding_unnamed(
    json: Vec<u8>,
    shown_json: Vec<u8>,
) -> Result<Vec<u8>, LayoutUnreadableError> {
    let shown = parse_doc_unvalidated(&shown_json)?;
    parse_doc_unvalidated(&json)?
        .withholding_unnamed(&shown.workspaces)
        .encode()
}
