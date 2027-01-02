// The terminals `zen` asks the control socket about, over zenterm-server's client.

use crate::control::{floats::ParentFailure, handler::Server};
use serde_json::Value;
use zenterm_server_client::{RunRequest, ServerClient, ServerError};

pub struct ClientServer(pub ServerClient);
impl Server for ClientServer {
    fn terminals(&self) -> Result<Vec<Value>, String> {
        let reply = self
            .0
            .call(
                "terminal.list",
                serde_json::json!({"labels": {}, "all": false}),
            )
            .map_err(|e| e.to_string())?;
        Ok(reply["terminals"].as_array().cloned().unwrap_or_default())
    }
    fn terminal(&self, address: &str) -> Result<Value, String> {
        self.0
            .call("terminal.get", serde_json::json!({"terminal": address}))
            .map_err(|e| e.to_string())
    }
    fn run(&self, request: &RunRequest) -> Result<String, String> {
        self.0
            .run(request)
            .map(|t| t.address)
            .map_err(|e| e.to_string())
    }
    fn kill(&self, address: &str) -> Result<(), String> {
        self.0
            .kill(address, false)
            .map(drop)
            .map_err(|e| e.to_string())
    }
    fn end_with_parent(&self, address: &str, ends: bool) -> Result<(), ParentFailure> {
        let method = if ends {
            "terminal.end_with_parent"
        } else {
            "terminal.outlive_parent"
        };
        match self
            .0
            .call(method, serde_json::json!({"terminal": address}))
        {
            Ok(_) => (),
            Err(ServerError::Refused { kind, .. })
                if kind == "unknown_method" || kind == "needs_update" =>
            {
                let machine = address.split_once('/').map(|(m, _)| m.to_string());
                return Err(ParentFailure::Unsupported(machine));
            }
            Err(error) if may_have_run(&error, address) => {
                let record = self.terminal(address).ok();
                let ends_now = record.and_then(|r| r["die_with_parent"].as_bool());
                if ends_now != Some(ends) {
                    return Err(ParentFailure::Unconfirmed);
                }
            }
            Err(error) => return Err(ParentFailure::Failed(error.to_string())),
        }
        let label = if ends { "" } else { "true" };
        let labels = serde_json::json!({"zen.outlive-parent": label});
        let relabel = serde_json::json!({"terminal": address, "labels": labels});
        if let Err(e) = self.0.call("terminal.label", relabel) {
            eprintln!("labels of {address} not set: {e}")
        }
        Ok(())
    }
}

// The Mac's `ParentCall.mayHaveRun`: a lost line, a timeout or a cancel, and an added machine's `unavailable`.
fn may_have_run(error: &ServerError, address: &str) -> bool {
    match error {
        ServerError::TimedOut { .. }
        | ServerError::Disconnected
        | ServerError::Closed
        | ServerError::MalformedReply(_) => true,
        ServerError::Refused { kind, .. } if kind == "cancelled" => true,
        ServerError::Refused { kind, .. } if kind == "unavailable" => address.contains('/'),
        _ => false,
    }
}
