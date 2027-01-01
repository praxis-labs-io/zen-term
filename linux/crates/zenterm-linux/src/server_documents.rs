// The layout document's reads and writes over zenterm-server's client.

use crate::sync::{Documents, Stored, WriteError};
use serde_json::Value;
use zenterm_core::layout::DOCUMENT_NAME;
use zenterm_server_client::{ServerClient, ServerError};

#[derive(Clone)]
pub struct ServerDocuments(pub ServerClient);

impl Documents for ServerDocuments {
    fn read(&self, machine: Option<&str>) -> Result<Stored, String> {
        let document = self.0.document(DOCUMENT_NAME, machine);
        let document = document.map_err(|e| e.to_string())?;
        let json = document.value.map(|value| serde_json::to_vec(&value));
        Ok(Stored {
            json: json.transpose().map_err(|e| e.to_string())?,
            version: document.version,
        })
    }

    fn write(&self, machine: Option<&str>, json: &[u8], version: u64) -> Result<u64, WriteError> {
        let value: Value =
            serde_json::from_slice(json).map_err(|e| WriteError::Failed(e.to_string()))?;
        let written = self
            .0
            .set_document(DOCUMENT_NAME, Some(&value), version, machine);
        written.map_err(|error| match error {
            ServerError::Refused { kind, .. } if kind == "conflict" => WriteError::Conflict,
            other => WriteError::Failed(other.to_string()),
        })
    }
}
