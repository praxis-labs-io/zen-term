use super::page_delivery::send;
use super::page_folders::PageServer;
use serde_json::json;
use std::{sync::Mutex, time::Duration};
use zenterm_server_client::{FolderStamp, ServerError, Terminal};

struct Agent {
    front: serde_json::Value,
    refusal: Option<&'static str>,
    sent: Mutex<Vec<(String, String, Option<String>)>>,
}

impl Agent {
    fn running(front: serde_json::Value, refusal: Option<&'static str>) -> Self {
        Self {
            front,
            refusal,
            sent: Mutex::default(),
        }
    }
}

impl PageServer for Agent {
    fn serve(&self, _: &str) -> Result<String, ServerError> {
        Err(ServerError::Disconnected)
    }
    fn watch(&self, _: &str, _: Option<&str>, _: Duration) -> Result<FolderStamp, ServerError> {
        Err(ServerError::Disconnected)
    }
    fn stop(&self, _: &str) -> Result<(), ServerError> {
        Ok(())
    }
    fn terminal(&self, address: &str) -> Result<Terminal, ServerError> {
        let record = json!({"address": address, "state": "live", "foreground": self.front});
        Ok(serde_json::from_value(record).unwrap())
    }
    fn send_message(
        &self,
        address: &str,
        text: &str,
        set_aside: Option<&str>,
    ) -> Result<(), ServerError> {
        self.sent.lock().unwrap().push((
            address.into(),
            text.into(),
            set_aside.map(str::to_string),
        ));
        match self.refusal {
            Some(kind) => Err(ServerError::Refused {
                kind: kind.into(),
                message: "no".into(),
                removed: false,
            }),
            None => Ok(()),
        }
    }
}

#[test]
fn a_message_is_typed_only_while_a_program_other_than_the_shell_is_in_front() {
    let claude = Agent::running(json!({"pid": 9, "name": "claude", "shell": false}), None);
    assert_eq!(
        send(
            &claude,
            "t7",
            "<zen from=\"4\">1</zen>",
            Some("ctrl+s"),
            Some(9)
        ),
        Ok(())
    );
    assert_eq!(
        *claude.sent.lock().unwrap(),
        [(
            "t7".into(),
            "<zen from=\"4\">1</zen>".into(),
            Some("ctrl+s".into())
        )]
    );
    let shell = Agent::running(json!({"pid": 9, "name": "bash", "shell": true}), None);
    assert_eq!(
        send(&shell, "t7", "x", None, None),
        Err("The parent pane is at a shell, not running an agent.".into())
    );
    assert!(shell.sent.lock().unwrap().is_empty());
    let asking = Agent::running(
        json!({"pid": 9, "name": "claude", "shell": false}),
        Some("blocked"),
    );
    assert_eq!(
        send(&asking, "t7", "x", None, Some(9)),
        Err("The parent agent is waiting on the user.".into())
    );
}

#[test]
fn a_message_is_refused_when_another_program_took_the_agents_place() {
    let other = Agent::running(json!({"pid": 12, "name": "vim", "shell": false}), None);
    assert_eq!(
        send(&other, "t7", "x", None, Some(9)),
        Err("The parent pane is at a shell, not running an agent.".into())
    );
    assert!(other.sent.lock().unwrap().is_empty());
}
