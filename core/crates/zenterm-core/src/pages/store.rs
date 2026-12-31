// Which website data store a page keeps its cookies and site data in.

/// The key of the store a page on `machine`, none for this one, opened by agent `agent_id` keeps its site data in. None
/// for a person's page on this machine, which takes the app's default store. The Mac turns the key into its store's id,
/// so a change to it signs everyone out.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn page_store_key(machine: Option<String>, agent_id: Option<String>) -> Option<String> {
    match (agent_id, machine) {
        (Some(agent), machine) => {
            let host = machine.map_or("local".into(), |name| format!("remote:{name}"));
            Some(format!(
                "zen.agent-page-store:{}:{agent}:{host}",
                agent.len()
            ))
        }
        (None, Some(machine)) => Some(format!("zen.page-store:{machine}")),
        (None, None) => None,
    }
}
