use super::fake::{
    Events, Fake, PATIENCE, attached, child_pid, connected, finish, grid, view, watch,
};
use crate::frame::{Frame, Kind, MAX_PAYLOAD};
use crate::{
    AttachmentEvent, Document, Ending, FolderStamp, RunRequest, ServerClient, ServerError,
    ServerEvent, SizeOwner, Stop, TerminalAttachment, ViewerDisplay,
};
use serde_json::{Value, json};
use std::collections::BTreeMap;
use std::path::PathBuf;
use std::sync::{Arc, OnceLock, mpsc};
use std::thread;
use std::time::Duration;

fn data(channel: u32, payload: &[u8]) -> Frame {
    Frame::new(channel, Kind::Data, payload.to_vec())
}

fn serving<T: Send>(call: impl FnOnce() -> T + Send, serve: impl FnOnce()) -> T {
    thread::scope(|scope| {
        let call = scope.spawn(call);
        serve();
        call.join().unwrap()
    })
}

#[test]
fn connect_refuses_a_server_of_another_generation_and_reaps_its_child() {
    let mut fake = Fake::new();
    let launch = fake.launch();
    let client = serving(
        || ServerClient::start(launch, vec![Duration::ZERO]),
        || {
            fake.hello_request();
            fake.raw(
                b"{\"jsonrpc\":\"2.0\",\"id\":0,\"result\":{\"framed\":true,\"generation\":2}}\n",
            );
            fake.expect_close();
        },
    );
    assert_eq!(
        client.err(),
        Some(ServerError::UnsupportedGeneration {
            client: 1,
            server: Some(2)
        })
    );
}

#[test]
fn a_terminal_started_before_the_server_names_its_core_carries_no_starter() {
    let mut fake = Fake::new();
    let launch = fake.launch();
    let client = serving(
        || ServerClient::start(launch, vec![Duration::ZERO]),
        || {
            fake.hello_request();
            fake.raw(
                b"{\"jsonrpc\":\"2.0\",\"id\":0,\"result\":{\"framed\":true,\"generation\":1}}\n",
            );
        },
    )
    .unwrap();
    let run = RunRequest {
        labels: BTreeMap::from([("zen.started-by".to_string(), "stale".to_string())]),
        ..RunRequest::default()
    };
    let record = json!({"address": "t1", "state": "live"});
    serving(
        || client.run(&run),
        || {
            let (id, params) = fake.request("terminal.run");
            assert_eq!(params["labels"], json!({}));
            fake.reply(id, record.clone());
        },
    )
    .unwrap();
}

#[test]
fn a_terminal_started_on_another_machine_names_this_core_as_its_starter() {
    let (client, mut fake) = connected();
    let run = RunRequest {
        labels: BTreeMap::from([("zen.started-by".to_string(), "core-air".to_string())]),
        on: Some("core-air".to_string()),
        keep: true,
        restart_shell: Some(vec!["/bin/zsh".to_string()]),
        ..RunRequest::default()
    };
    let record = json!({"address": "air/t3", "state": "live"});
    serving(
        || client.run(&run),
        || {
            let (id, params) = fake.request("terminal.run");
            assert_eq!(params["on"], "core-air");
            assert_eq!(params["restart_shell"], json!(["/bin/zsh"]));
            assert_eq!(params["labels"], json!({"zen.started-by": "core"}));
            fake.reply(id, record.clone());
        },
    )
    .unwrap();
}

#[test]
fn connect_fails_when_the_child_ends_before_hello() {
    let mut fake = Fake::new();
    let launch = fake.launch();
    let client = serving(
        || ServerClient::start(launch, vec![Duration::ZERO]),
        || {
            fake.hello_request();
            fake.drop_link();
        },
    );
    assert!(matches!(client.err(), Some(ServerError::LaunchFailed(_))));
}

#[test]
fn calls_carry_their_params_and_decode_their_results() {
    let (client, mut fake) = connected();
    assert_eq!(client.hello()["core"]["name"], "fake");
    let record = json!({
        "address": "t7", "state": "live", "pid": 42, "argv": ["/bin/sh"], "cwd": "/tmp",
        "labels": {"role": "test"}, "cols": 80, "rows": 24, "title": "", "name": null, "unknown": [1],
    });
    let labels = BTreeMap::from([("role".to_string(), "test".to_string())]);
    let run = RunRequest {
        argv: vec!["/bin/sh".to_string()],
        cwd: Some("/tmp".to_string()),
        labels: labels.clone(),
        size: Some(grid(80, 24)),
        ..RunRequest::default()
    };
    let terminal = serving(
        || client.run(&run),
        || {
            let (id, params) = fake.request("terminal.run");
            assert_eq!(
                params,
                json!({
                    "argv": ["/bin/sh"], "env": {}, "labels": {"role": "test", "zen.started-by": "core"},
                    "keep": false, "cwd": "/tmp",
                    "size": {"cols": 80, "rows": 24},
                })
            );
            fake.reply(id, record.clone());
        },
    )
    .unwrap();
    assert!(terminal.is_live());
    assert!(!terminal.is_busy());
    let mut busy = record.clone();
    busy["foreground"] = json!({"pid": 50, "name": "claude", "shell": false});
    assert!(
        serde_json::from_value::<crate::Terminal>(busy.clone())
            .unwrap()
            .is_busy()
    );
    busy["foreground"]["shell"] = json!(true);
    assert!(
        !serde_json::from_value::<crate::Terminal>(busy)
            .unwrap()
            .is_busy()
    );
    assert_eq!(
        (terminal.pid, terminal.columns, terminal.rows),
        (Some(42), 80, 24)
    );

    let listed = serving(
        || client.terminals(&labels, true),
        || {
            let (id, params) = fake.request("terminal.list");
            assert_eq!(params, json!({"labels": {"role": "test"}, "all": true}));
            fake.reply(id, json!({"terminals": [record.clone()]}));
        },
    );
    assert_eq!(listed.unwrap(), [terminal]);

    let killed = serving(
        || client.kill("t7", true),
        || {
            let (id, params) = fake.request("terminal.kill");
            assert_eq!(params, json!({"terminal": "t7", "by_user": true}));
            let mut ended = record.clone();
            ended["state"] = json!("finished");
            ended["reason"] = json!("killed");
            ended["signal"] = json!(1);
            fake.reply(id, ended);
        },
    )
    .unwrap();
    assert!(!killed.is_live());
    assert_eq!(
        (killed.reason.as_deref(), killed.signal),
        (Some("killed"), Some(1))
    );

    let document = serving(
        || client.document("layout", Some("desk")),
        || {
            let (id, params) = fake.request("doc.get");
            assert_eq!(params, json!({"name": "layout", "on": "desk"}));
            fake.reply(id, json!({"value": null, "version": 3}));
        },
    );
    assert_eq!(
        document,
        Ok(Document {
            value: None,
            version: 3
        })
    );

    let value = json!({"tabs": 2});
    let version = serving(
        || client.set_document("layout", Some(&value), 3, None),
        || {
            let (id, params) = fake.request("doc.set");
            assert_eq!(
                params,
                json!({"name": "layout", "value": {"tabs": 2}, "version": 3})
            );
            fake.reply(id, json!({"version": 4}));
        },
    );
    assert_eq!(version, Ok(4));

    let conflict = serving(
        || client.set_document("layout", None, 3, None),
        || {
            let (id, params) = fake.request("doc.set");
            assert_eq!(
                params,
                json!({"name": "layout", "value": null, "version": 3})
            );
            fake.refuse(id, "conflict", "stale version", false);
        },
    );
    assert_eq!(
        conflict,
        Err(ServerError::Refused {
            kind: "conflict".to_string(),
            message: "stale version".to_string(),
            removed: false
        })
    );

    let served = serving(
        || client.serve_folder("/srv/site"),
        || {
            let (id, params) = fake.request("folder.serve");
            assert_eq!(params, json!({"folder": "/srv/site"}));
            fake.reply(id, json!({"url": "http://127.0.0.1:4000/tok/"}));
        },
    );
    assert_eq!(served.as_deref(), Ok("http://127.0.0.1:4000/tok/"));

    let watched = serving(
        || client.watch_folder("/srv/site", Some("s1"), Duration::from_secs(30)),
        || {
            let (id, params) = fake.request("folder.watch");
            assert_eq!(
                params,
                json!({"folder": "/srv/site", "since": "s1", "timeout": 30.0})
            );
            fake.reply(id, json!({"stamp": "s2", "changed": true}));
        },
    );
    assert_eq!(
        watched,
        Ok(FolderStamp {
            stamp: "s2".into(),
            changed: true
        })
    );

    let stopped = serving(
        || client.stop_serving("/srv/site"),
        || {
            let (id, params) = fake.request("folder.stop");
            assert_eq!(params, json!({"folder": "/srv/site"}));
            fake.reply(id, json!({}));
        },
    );
    assert_eq!(stopped, Ok(()));

    let sent = serving(
        || client.send_message("t7", "<zen from=\"4\">1</zen>", Some("ctrl+s")),
        || {
            let (id, params) = fake.request("terminal.send");
            assert_eq!(
                params,
                json!({"terminal": "t7", "text": "<zen from=\"4\">1</zen>", "enter": true, "force": false,
                       "queue": true, "set_aside": "ctrl+s"})
            );
            fake.refuse(id, "blocked", "waiting on its person", false);
        },
    );
    assert!(matches!(sent, Err(ServerError::Refused { kind, .. }) if kind == "blocked"));

    let registered = serving(
        || client.register_app("/run/zen.sock"),
        || {
            let (id, params) = fake.request("app.register");
            assert_eq!(params, json!({"socket": "/run/zen.sock"}));
            fake.reply(id, json!({}));
        },
    );
    assert_eq!(registered, Ok(()));

    let machines = serving(
        || client.machine_list(),
        || {
            let (id, _) = fake.request("machine.list");
            fake.reply(
                id,
                json!({"machines": [
                    {"id": "core-air", "name": "air", "state": "connected", "target": "air.local"},
                    {"id": "core-pro", "name": "pro", "state": "unreachable"},
                    {"name": "no id", "state": "connected"},
                ]}),
            );
        },
    );
    let machines = machines.unwrap();
    assert_eq!(machines.len(), 2);
    assert_eq!(
        (machines[0].id.as_str(), machines[0].name.as_str()),
        ("core-air", "air")
    );
    assert!(machines[0].is_connected() && !machines[1].is_connected());
    assert_eq!(client.core_id().as_deref(), Some("core"));

    let oversized = client.call("doc.set", json!({"value": "x".repeat(MAX_PAYLOAD)}));
    assert!(matches!(oversized, Err(ServerError::Oversized { .. })));
    finish(client, fake);
}

#[test]
fn attach_sends_the_viewer_and_binds_only_its_channel() {
    let (client, mut fake) = connected();
    let display = ViewerDisplay {
        background: Some([1, 2, 3]),
        cell: Some((9, 18)),
        ..ViewerDisplay::default()
    };
    let mut request = view("desk/t7");
    request.display = Some(display);
    request.shown = false;
    let (attachment, events) = watch(&client, request);
    assert_eq!(attachment.address(), "desk/t7");
    let (id, params) = fake.request("terminal.attach");
    assert_eq!(
        params,
        json!({
            "terminal": "desk/t7", "cols": 80, "rows": 24, "history": 0, "shown": false,
            "resize_notifications": true, "size_owner": true, "display": {"bg": "#010203", "cell": [9, 18]},
        })
    );
    fake.reply(id, json!({"channel": 5, "terminal": {"pid": 100}}));
    assert_eq!(events.next(), AttachmentEvent::Bound);

    fake.send(5, Kind::SizedBy, b"{}");
    fake.send(5, Kind::Resize, &[80, 0, 24, 0]);
    fake.send(9, Kind::Data, b"another channel");
    fake.send(5, Kind::Data, b"first");
    fake.send(5, Kind::Data, b"");
    fake.send(5, Kind::Resize, &[1, 2, 3]);
    fake.raw(&[5, 0, 0, 0, 200, 1, 0, 0, 0, b'x']);
    fake.send(5, Kind::Data, b"second");
    fake.send(5, Kind::SizedBy, br#"{"machine":"core-2"}"#);
    fake.send(5, Kind::SizedBy, br#"{"machine":null}"#);
    fake.send(5, Kind::SizedBy, br#"{"nobody":true}"#);
    let expected = [
        AttachmentEvent::SizeOwner(SizeOwner::ThisViewer),
        AttachmentEvent::Size(grid(80, 24)),
        AttachmentEvent::Output(b"first".to_vec()),
        AttachmentEvent::Output(b"second".to_vec()),
        AttachmentEvent::SizeOwner(SizeOwner::Machine("core-2".to_string())),
        AttachmentEvent::SizeOwner(SizeOwner::UnknownMachine),
        AttachmentEvent::SizeOwner(SizeOwner::Nobody),
    ];
    for event in expected {
        assert_eq!(events.next(), event);
    }
    assert_eq!(fake.frame(), Frame::credit(5, 5));
    assert_eq!(fake.frame(), Frame::credit(5, 6));
    finish(client, fake);
    assert_eq!(events.next(), AttachmentEvent::Stopped(Stop::Closed));
}

#[test]
fn first_attach_refusal_stops_the_attachment() {
    let (client, mut fake) = connected();
    let (attachment, events) = watch(&client, view("t9"));
    let (id, _) = fake.request("terminal.attach");
    fake.refuse(id, "not_found", "no terminal t9", true);
    assert_eq!(
        events.next(),
        AttachmentEvent::Stopped(Stop::Refused {
            kind: "not_found".to_string(),
            message: "no terminal t9".to_string(),
            removed: true
        })
    );
    assert!(!attachment.write(b"late"));
    finish(client, fake);
}

#[test]
fn credit_follows_the_output_handlers_return() {
    let (client, mut fake) = connected();
    let handle: Arc<OnceLock<TerminalAttachment>> = Arc::default();
    let inside = handle.clone();
    let (events, received) = mpsc::channel();
    let attachment = client.attach(view("t7"), move |event| {
        if let AttachmentEvent::Output(bytes) = &event {
            assert!(inside.wait().write(&[b'<', bytes[0], b'>']));
        }
        let _ = events.send(event);
    });
    handle.set(attachment).ok().unwrap();
    let events = Events(received);
    let (id, _) = fake.request("terminal.attach");
    fake.reply(id, json!({"channel": 2}));
    assert_eq!(events.next(), AttachmentEvent::Bound);

    fake.send(2, Kind::Data, b"abc");
    fake.send(2, Kind::Data, b"wxyz");
    assert_eq!(fake.frame(), data(2, b"<a>"));
    assert_eq!(fake.frame(), Frame::credit(2, 3));
    assert_eq!(fake.frame(), data(2, b"<w>"));
    assert_eq!(fake.frame(), Frame::credit(2, 4));
    finish(client, fake);
}

#[test]
fn typed_input_and_automatic_replies_use_their_own_frame_kinds() {
    let (client, mut fake) = connected();
    let (attachment, _events) = attached(&client, &mut fake, 4);
    assert!(attachment.write(b"ls\r"));
    assert!(attachment.answer(b"\x1b[0n"));
    assert!(attachment.write(b""));
    attachment.resize(grid(80, 24));
    attachment.resize(grid(132, 43));
    attachment.focus(true);
    attachment.focus(true);
    attachment.show(false);
    attachment.report(ViewerDisplay {
        foreground: Some([255, 255, 255]),
        ..ViewerDisplay::default()
    });
    assert_eq!(fake.frame(), data(4, b"ls\r"));
    assert_eq!(
        fake.frame(),
        Frame::new(4, Kind::AutomaticInput, b"\x1b[0n".to_vec())
    );
    assert_eq!(fake.frame(), Frame::resize(4, grid(132, 43)));
    assert_eq!(fake.frame(), Frame::new(4, Kind::Focus, vec![1]));
    assert_eq!(fake.frame(), Frame::new(4, Kind::Shown, vec![0]));
    let facts = fake.frame();
    assert_eq!((facts.channel, facts.kind), (4, Kind::Facts as u8));
    let facts: Value = serde_json::from_slice(&facts.payload).unwrap();
    assert_eq!(facts, json!({"fg": "#ffffff"}));
    finish(client, fake);
}

#[test]
fn viewer_state_set_before_the_bind_follows_it() {
    let (client, mut fake) = connected();
    let (attachment, events) = watch(&client, view("t7"));
    let (id, params) = fake.request("terminal.attach");
    assert_eq!(
        (params["cols"].as_u64(), params["rows"].as_u64()),
        (Some(80), Some(24))
    );
    attachment.resize(grid(100, 30));
    attachment.focus(true);
    assert!(attachment.write(b"typed early"));
    assert!(!attachment.answer(b"reply early"));
    fake.reply(id, json!({"channel": 3}));
    assert_eq!(events.next(), AttachmentEvent::Bound);
    assert_eq!(fake.frame(), data(3, b"typed early"));
    assert_eq!(fake.frame(), Frame::resize(3, grid(100, 30)));
    assert_eq!(fake.frame(), Frame::new(3, Kind::Focus, vec![1]));
    finish(client, fake);
}

#[test]
fn dropped_link_fails_calls_then_reattaches_and_sends_held_input() {
    let (client, mut fake) = connected();
    let (attachment, events) = attached(&client, &mut fake, 2);
    attachment.focus(true);
    assert_eq!(fake.frame(), Frame::new(2, Kind::Focus, vec![1]));
    let first_child = child_pid(&client);

    let call = serving(
        || client.call("terminal.list", json!({})),
        || {
            fake.request("terminal.list");
            fake.drop_link();
        },
    );
    assert_eq!(call, Err(ServerError::Disconnected));
    assert_eq!(events.next(), AttachmentEvent::Disconnected);
    assert!(attachment.write(b"held"));
    assert!(!attachment.answer(b"dropped"));
    attachment.resize(grid(90, 20));

    fake.greet();
    let (id, params) = fake.request("terminal.attach");
    assert_eq!(
        (params["cols"].as_u64(), params["rows"].as_u64()),
        (Some(90), Some(20))
    );
    fake.reply(id, json!({"channel": 2, "terminal": {"pid": 100}}));
    assert_eq!(events.next(), AttachmentEvent::Reconnected);
    assert_eq!(fake.frame(), data(2, b"held"));
    assert_eq!(fake.frame(), Frame::new(2, Kind::Focus, vec![1]));
    assert!(!PathBuf::from(format!("/proc/{first_child}")).exists());

    fake.send(2, Kind::Resize, &[90, 0, 20, 0]);
    fake.send(2, Kind::Data, b"replayed screen");
    assert_eq!(events.next(), AttachmentEvent::Size(grid(90, 20)));
    assert_eq!(
        events.next(),
        AttachmentEvent::Output(b"replayed screen".to_vec())
    );
    assert_eq!(fake.frame(), Frame::credit(2, 15));
    finish(client, fake);
}

#[test]
fn reattach_to_a_replaced_program_drops_held_input() {
    let (client, mut fake) = connected();
    let (attachment, events) = attached(&client, &mut fake, 2);
    fake.drop_link();
    assert_eq!(events.next(), AttachmentEvent::Disconnected);
    assert!(attachment.write(b"for the old program"));
    fake.greet();
    let (id, _) = fake.request("terminal.attach");
    fake.reply(id, json!({"channel": 6, "terminal": {"pid": 101}}));
    assert_eq!(events.next(), AttachmentEvent::Reconnected);
    assert!(attachment.write(b"for the new program"));
    assert_eq!(fake.frame(), data(6, b"for the new program"));
    finish(client, fake);
}

#[test]
fn detach_flushes_queued_input_then_closes_its_channel() {
    let (client, mut fake) = connected();
    let (attachment, events) = attached(&client, &mut fake, 8);
    fake.send(8, Kind::Data, b"seen");
    assert_eq!(events.next(), AttachmentEvent::Output(b"seen".to_vec()));
    assert_eq!(fake.frame(), Frame::credit(8, 4));
    assert!(attachment.write(b"one"));
    assert!(attachment.write(b"two"));
    attachment.detach();
    assert!(!attachment.write(b"three"));
    assert!(!attachment.answer(b"three"));
    assert_eq!(fake.frame(), data(8, b"one"));
    assert_eq!(fake.frame(), data(8, b"two"));
    assert_eq!(fake.frame(), Frame::new(8, Kind::Close, Vec::new()));
    assert_eq!(events.next(), AttachmentEvent::Stopped(Stop::Detached));
    fake.send(8, Kind::Data, b"after the detach");
    assert_eq!(
        events.0.recv_timeout(PATIENCE),
        Err(mpsc::RecvTimeoutError::Disconnected)
    );
    finish(client, fake);
}

#[test]
fn detach_during_the_attach_closes_the_channel_it_is_given() {
    let (client, mut fake) = connected();
    let (attachment, events) = watch(&client, view("t7"));
    let (id, _) = fake.request("terminal.attach");
    attachment.detach();
    fake.reply(id, json!({"channel": 11}));
    assert_eq!(fake.frame(), Frame::new(11, Kind::Close, Vec::new()));
    assert_eq!(events.next(), AttachmentEvent::Stopped(Stop::Detached));
    finish(client, fake);
}

#[test]
fn server_close_ends_a_finished_terminal() {
    let (client, mut fake) = connected();
    let (attachment, events) = attached(&client, &mut fake, 2);
    fake.send(2, Kind::Data, b"bye");
    assert_eq!(events.next(), AttachmentEvent::Output(b"bye".to_vec()));
    assert_eq!(fake.frame(), Frame::credit(2, 3));
    fake.send(
        2,
        Kind::Close,
        br#"{"reason":"exited","exit_code":3,"signal":null}"#,
    );
    let (id, params) = fake.request("terminal.get");
    assert_eq!(params, json!({"terminal": "t7"}));
    fake.reply(
        id,
        json!({"address": "t7", "state": "finished", "reason": "exited", "exit_code": 3}),
    );
    assert_eq!(
        events.next(),
        AttachmentEvent::Stopped(Stop::Ended(Ending {
            reason: "exited".to_string(),
            exit_code: Some(3),
            signal: None
        }))
    );
    assert!(!attachment.write(b"late"));
    finish(client, fake);
}

#[test]
fn server_close_of_a_live_terminal_reattaches() {
    let (client, mut fake) = connected();
    let (_attachment, events) = attached(&client, &mut fake, 2);
    fake.send(2, Kind::Close, b"");
    let (id, _) = fake.request("terminal.get");
    fake.reply(id, json!({"address": "t7", "state": "live"}));
    assert_eq!(events.next(), AttachmentEvent::Disconnected);
    let (id, _) = fake.request("terminal.attach");
    fake.refuse(id, "unavailable", "the machine is offline", false);
    let (id, _) = fake.request("terminal.attach");
    fake.refuse(id, "internal", "try again", false);
    let (id, _) = fake.request("terminal.get");
    fake.reply(id, json!({"address": "t7", "state": "live"}));
    let (id, _) = fake.request("terminal.attach");
    fake.reply(id, json!({"channel": 3}));
    assert_eq!(events.next(), AttachmentEvent::Reconnected);

    fake.send(3, Kind::Close, b"");
    let (id, _) = fake.request("terminal.get");
    fake.reply(id, json!({"address": "t7", "state": "live"}));
    assert_eq!(events.next(), AttachmentEvent::Disconnected);
    let (id, _) = fake.request("terminal.attach");
    fake.refuse(id, "not_found", "gone", true);
    let (id, _) = fake.request("terminal.get");
    fake.reply(
        id,
        json!({"address": "t7", "state": "finished", "reason": "killed", "signal": 9}),
    );
    assert_eq!(
        events.next(),
        AttachmentEvent::Stopped(Stop::Ended(Ending {
            reason: "killed".to_string(),
            exit_code: None,
            signal: Some(9)
        }))
    );
    finish(client, fake);
}

#[test]
fn events_follow_their_snapshot_even_when_they_arrive_before_it() {
    let (client, mut fake) = connected();
    let (events, received) = mpsc::channel();
    let subscription = client.subscribe_events(move |event| {
        let _ = events.send(event);
    });
    let next = || received.recv_timeout(PATIENCE).unwrap();
    let (id, params) = fake.request("events.subscribe");
    assert_eq!(params, json!({}));
    let early = json!({"jsonrpc": "2.0", "method": "event", "params": {"seq": 5}});
    fake.send(4, Kind::Data, early.to_string().as_bytes());
    fake.reply(id, json!({"channel": 4, "seq": 4, "terminals": []}));
    assert_eq!(
        next(),
        ServerEvent::Snapshot(json!({"channel": 4, "seq": 4, "terminals": []}))
    );
    assert_eq!(next(), ServerEvent::Event(early.clone()));
    assert_eq!(fake.frame(), Frame::credit(4, early.to_string().len()));
    let (status, turn) = (
        json!({"jsonrpc": "2.0", "method": "event", "params": {"seq": 6, "type": "status"}}),
        json!({"jsonrpc": "2.0", "method": "event", "params": {"seq": 7, "type": "turn"}}),
    );
    let batch = format!("{status}\n{turn}\n");
    fake.send(4, Kind::Data, batch.as_bytes());
    assert_eq!(next(), ServerEvent::Event(status));
    assert_eq!(next(), ServerEvent::Event(turn));
    assert_eq!(fake.frame(), Frame::credit(4, batch.len()));

    fake.drop_link();
    assert_eq!(next(), ServerEvent::Disconnected);
    fake.greet();
    let (id, _) = fake.request("events.subscribe");
    fake.reply(id, json!({"channel": 2, "seq": 9}));
    assert_eq!(
        next(),
        ServerEvent::Snapshot(json!({"channel": 2, "seq": 9}))
    );

    subscription.cancel();
    assert_eq!(fake.frame(), Frame::new(2, Kind::Close, Vec::new()));
    assert_eq!(next(), ServerEvent::Stopped);
    finish(client, fake);
}

#[test]
fn reconnect_to_another_generation_fails_attachments_and_calls() {
    let (client, mut fake) = connected();
    let (_attachment, events) = attached(&client, &mut fake, 2);
    fake.drop_link();
    assert_eq!(events.next(), AttachmentEvent::Disconnected);
    fake.hello_request();
    fake.raw(b"{\"jsonrpc\":\"2.0\",\"id\":0,\"result\":{\"framed\":true,\"generation\":7}}\n");
    let failure = ServerError::UnsupportedGeneration {
        client: 1,
        server: Some(7),
    };
    assert_eq!(
        events.next(),
        AttachmentEvent::Stopped(Stop::Failed(failure.clone()))
    );
    assert_eq!(client.call("terminal.list", json!({})), Err(failure));
    assert!(client.wait_closed(PATIENCE));
}

#[test]
fn stop_server_ends_the_connection_without_reconnecting() {
    let (client, mut fake) = connected();
    let pid = child_pid(&client);
    let stopped = serving(
        || client.stop_server(),
        || {
            let (id, _) = fake.request("server.stop");
            fake.reply(id, json!({"stopped": true}));
            fake.drop_link();
        },
    );
    assert_eq!(stopped, Ok(()));
    assert!(client.wait_closed(PATIENCE));
    assert!(!PathBuf::from(format!("/proc/{pid}")).exists());
    assert_eq!(
        client.call("terminal.list", json!({})),
        Err(ServerError::Closed)
    );
}
