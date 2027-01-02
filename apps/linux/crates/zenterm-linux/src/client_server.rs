// The terminals `zen` asks the control socket about, over zenterm-server's client.

use crate::control::{floats::ParentFailure, handler::Server};
use serde_json::Value;
use std::path::Path;
use zenterm_core::shells::{MachineFacts, shell_integration_launch};
use zenterm_server_client::{RunRequest, ServerClient, ServerError, Terminal};

/// Runs a request that names no program in its machine's shell with Ghostty's shell integration, both now and when the
/// server brings it back. Any other request, and a shell with no integration there, runs as the server runs it.
pub fn run(client: &ServerClient, request: &RunRequest) -> Result<Terminal, ServerError> {
    let request = integrated(request, &machine_facts(client, request.on.as_deref()));
    client.run(&request)
}

fn machine_facts(client: &ServerClient, machine: Option<&str>) -> MachineFacts {
    let ask = |method| {
        client
            .call(method, serde_json::json!({}))
            .unwrap_or_default()
    };
    let reported = match machine {
        None => ask("server.status"),
        Some(machine) => {
            let listed = ask("machine.list")["machines"].take();
            let mut machines = listed.as_array().into_iter().flatten();
            let found = machines.find(|entry| entry["id"] == machine);
            found.cloned().unwrap_or_default()
        }
    };
    serde_json::from_value(reported).unwrap_or_default()
}

fn integrated(request: &RunRequest, facts: &MachineFacts) -> RunRequest {
    let mut request = request.clone();
    let here = request.on.is_none();
    let shell = facts.default_shell();
    let shell = shell.filter(|shell| request.argv.is_empty() && !(here && is_missing(&shell[0])));
    let launch = shell.map(|shell| {
        let variables = std::env::vars_os()
            .filter_map(|(key, value)| key.into_string().ok().zip(value.into_string().ok()));
        shell_integration_launch(&shell, facts, here.then(|| variables.collect()), None)
    });
    if let Some(launch) = launch.filter(|launch| launch.shell.is_some()) {
        for (key, value) in launch.environment {
            request.env.entry(key).or_insert(value);
        }
        request.restart_shell = Some(launch.argv.clone());
        request.argv = launch.argv;
    }
    request
}

// The launch of a missing bash would start `sh` and end like an exit, where the server alone reports the failure.
fn is_missing(program: &str) -> bool {
    program.contains('/') && !Path::new(program).exists()
}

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
        run(&self.0, request)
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

#[cfg(test)]
mod tests {
    use super::integrated;
    use std::collections::BTreeMap;
    use zenterm_core::shells::MachineFacts;
    use zenterm_server_client::RunRequest;

    fn facts(integration: Option<&str>) -> MachineFacts {
        MachineFacts {
            shell: Some(vec!["/bin/bash".into()]),
            integration: integration.map(str::to_string),
            os: Some("linux".into()),
            ..MachineFacts::default()
        }
    }

    fn shell(on: Option<&str>) -> RunRequest {
        RunRequest {
            env: BTreeMap::from([
                ("TERM".to_string(), "the-apps".to_string()),
                ("ZEN_PANE".to_string(), "7".to_string()),
            ]),
            on: on.map(str::to_string),
            keep: true,
            ..RunRequest::default()
        }
    }

    #[test]
    fn a_shell_starts_and_comes_back_with_its_integration_here_and_on_another_machine() {
        for on in [None, Some("core-air")] {
            let run = integrated(&shell(on), &facts(Some("/data/zenterm-server")));
            assert!(
                run.argv[2].contains("exec '/bin/bash' '--posix'"),
                "{run:?}"
            );
            assert_eq!(run.restart_shell.as_ref(), Some(&run.argv));
            assert_eq!(run.env["GHOSTTY_RESOURCES_DIR"], "/data/zenterm-server");
            assert_eq!(
                (run.env["TERM"].as_str(), run.env["ZEN_PANE"].as_str()),
                ("the-apps", "7")
            );
            assert!(!run.env.contains_key("PATH"));
        }
    }

    #[test]
    fn a_program_and_a_shell_with_no_integration_run_as_asked() {
        let program = RunRequest {
            argv: vec!["/bin/bash".into(), "-c".into(), "htop".into()],
            ..shell(None)
        };
        let scripts = facts(Some("/data/zenterm-server"));
        assert_eq!(integrated(&program, &scripts), program);
        for unmarked in [facts(None), MachineFacts::default()] {
            assert_eq!(integrated(&shell(None), &unmarked), shell(None));
        }
        for program in ["/bin/ksh", "/nowhere/bash"] {
            let other = MachineFacts {
                shell: Some(vec![program.into()]),
                ..scripts.clone()
            };
            assert_eq!(integrated(&shell(None), &other), shell(None));
        }
    }
}
