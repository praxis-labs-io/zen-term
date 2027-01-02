use super::fake::grid;
use crate::executable::resolve;
use crate::frame::{Frame, HEADER, Kind, hello_line};
use crate::link::hello_result;
use crate::state::{QUEUED_BYTES, QUEUED_FRAMES, Sender, State, Viewer};
use crate::{
    AttachmentGrids, FeedRefusal, GridGate, MAX_HELLO_LINE, MAX_PAYLOAD, MachineInfo, Notice,
    ServerError, ServerEvent, SizeOwner, SurfaceGrid, ViewerDisplay,
};
use serde_json::json;
use std::ffi::OsString;
use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::thread;
use std::time::Duration;

#[test]
fn frame_round_trips_and_waits_for_a_whole_frame() {
    let frame = Frame::new(7, Kind::AutomaticInput, b"\x1b[0n".to_vec());
    let bytes = frame.encode().unwrap();
    assert_eq!(&bytes[..HEADER], [7, 0, 0, 0, 6, 4, 0, 0, 0]);
    assert_eq!(Frame::decode(&bytes).unwrap(), Some((frame, bytes.len())));
    assert_eq!(Frame::decode(&bytes[..bytes.len() - 1]).unwrap(), None);
    assert_eq!(Frame::decode(&bytes[..HEADER - 1]).unwrap(), None);
}

#[test]
fn frame_refuses_a_payload_over_16_mib() {
    let mut header = Frame::new(1, Kind::Data, Vec::new()).encode().unwrap();
    header[5..9].copy_from_slice(&(MAX_PAYLOAD as u32 + 1).to_le_bytes());
    assert!(matches!(
        Frame::decode(&header),
        Err(ServerError::MalformedReply(_))
    ));
    header[5..9].copy_from_slice(&(MAX_PAYLOAD as u32).to_le_bytes());
    assert_eq!(Frame::decode(&header).unwrap(), None);
    let oversized = Frame::new(1, Kind::Data, vec![0; MAX_PAYLOAD + 1]);
    assert_eq!(
        oversized.encode(),
        Err(ServerError::Oversized {
            bytes: MAX_PAYLOAD + 1
        })
    );
}

#[test]
fn resize_and_credit_payloads_are_little_endian() {
    let resize = Frame::resize(3, grid(300, 2));
    assert_eq!(resize.payload, [44, 1, 2, 0]);
    assert_eq!(resize.grid(), Some(grid(300, 2)));
    assert_eq!(Frame::credit(3, 258).payload, [2, 1, 0, 0]);
    assert_eq!(Frame::credit(3, usize::MAX).payload, [255; 4]);
    assert_eq!(Frame::new(3, Kind::Resize, vec![1, 0, 1]).grid(), None);
}

#[test]
fn hello_line_is_bounded_at_64_kib() {
    assert_eq!(hello_line(b"{}\nrest").unwrap(), Some(2));
    assert_eq!(hello_line(b"{").unwrap(), None);
    assert_eq!(hello_line(&vec![b'x'; MAX_HELLO_LINE - 1]).unwrap(), None);
    assert!(hello_line(&vec![b'x'; MAX_HELLO_LINE]).is_err());
    let mut late = vec![b'x'; MAX_HELLO_LINE];
    late.push(b'\n');
    assert!(hello_line(&late).is_err());
}

#[test]
fn hello_accepts_only_this_generation_in_framed_mode() {
    let reply = |result: serde_json::Value| {
        json!({"jsonrpc": "2.0", "id": 0, "result": result}).to_string()
    };
    let accepted = hello_result(
        reply(json!({"generation": 1, "framed": true})).as_bytes(),
        1,
    );
    assert_eq!(accepted.unwrap()["generation"], 1);
    assert_eq!(
        hello_result(
            reply(json!({"generation": 2, "framed": true})).as_bytes(),
            1
        ),
        Err(ServerError::UnsupportedGeneration {
            client: 1,
            server: Some(2)
        })
    );
    assert!(matches!(
        hello_result(
            reply(json!({"generation": 1, "framed": false})).as_bytes(),
            1
        ),
        Err(ServerError::MalformedReply(_))
    ));
    let refused = json!({"jsonrpc": "2.0", "id": 0, "error": {
        "message": "no", "data": {"kind": "unsupported_generation", "hint": "this server speaks generation 3"},
    }});
    assert_eq!(
        hello_result(refused.to_string().as_bytes(), 1),
        Err(ServerError::UnsupportedGeneration {
            client: 1,
            server: Some(3)
        })
    );
    assert!(matches!(
        hello_result(b"not json", 1),
        Err(ServerError::MalformedReply(_))
    ));
    let other_id = json!({"jsonrpc": "2.0", "id": 4, "result": {"generation": 1, "framed": true}});
    assert!(hello_result(other_id.to_string().as_bytes(), 1).is_err());
}

#[test]
fn display_reports_only_what_is_set() {
    assert_eq!(ViewerDisplay::default().json(), json!({}));
    let display = ViewerDisplay {
        background: Some([0x16, 0x1b, 0x26]),
        foreground: None,
        cursor: Some([255, 0, 10]),
        cell: Some((9, 18)),
        palette: vec![[0, 0, 0], [255, 255, 255]],
    };
    assert_eq!(
        display.json(),
        json!({"bg": "#161b26", "cursor": "#ff000a", "cell": [9, 18], "palette": ["#000000", "#ffffff"]})
    );
    let no_cell = ViewerDisplay {
        cell: Some((0, 18)),
        ..ViewerDisplay::default()
    };
    assert_eq!(no_cell.json(), json!({}));
}

#[test]
fn executable_resolves_in_order() {
    let all = |_: &Path| true;
    let env = |pairs: &'static [(&'static str, &'static str)]| {
        move |name: &str| {
            let found = pairs.iter().find(|(key, _)| *key == name);
            found.map(|(_, value)| OsString::from(*value))
        }
    };
    let beside = Some(PathBuf::from("/opt/zen/bin"));
    let only = |wanted: &'static str| move |path: &Path| path == Path::new(wanted);
    assert_eq!(
        resolve(env(&[("ZENTERM_SERVER", "/x/server")]), beside.clone(), all),
        Some("/x/server".into())
    );
    assert_eq!(
        resolve(
            env(&[("ZENTERM_SERVER", "/x/server")]),
            beside.clone(),
            only("/usr/bin/zenterm-server")
        ),
        None
    );
    assert_eq!(
        resolve(env(&[]), beside.clone(), all),
        Some("/opt/zen/bin/zenterm-server".into())
    );
    let adrift = env(&[("HOME", "")]);
    assert_eq!(
        resolve(adrift, None, only(".local/bin/zenterm-server")),
        None
    );
    let home = env(&[("HOME", "/home/me"), ("PATH", "/a:relative:/b")]);
    assert_eq!(
        resolve(home, beside.clone(), only("/usr/bin/zenterm-server")),
        Some("/usr/bin/zenterm-server".into())
    );
    assert_eq!(
        resolve(
            home,
            beside.clone(),
            only("/home/me/.local/bin/zenterm-server")
        ),
        Some("/home/me/.local/bin/zenterm-server".into())
    );
    assert_eq!(
        resolve(home, beside.clone(), only("/b/zenterm-server")),
        Some("/b/zenterm-server".into())
    );
    assert_eq!(resolve(home, beside, only("relative/zenterm-server")), None);
}

fn bound_sender() -> (State, u64) {
    let mut state = State::default();
    let stream = state.open_stream();
    let viewer = Viewer {
        grid: grid(80, 24),
        display: None,
        shown: true,
        focus: None,
    };
    state.senders.insert(stream.id, Sender::new(viewer.clone()));
    state.bind_attachment(stream.id, &json!({"channel": 2}), viewer);
    (state, stream.id)
}

#[test]
fn queue_holds_at_most_1024_frames() {
    let (mut state, id) = bound_sender();
    for _ in 0..QUEUED_FRAMES {
        assert!(state.enqueue_input(id, Kind::Data, b"x"));
    }
    assert!(!state.enqueue_input(id, Kind::Data, b"x"));
    assert!(!state.enqueue_input(id, Kind::AutomaticInput, b"x"));
    assert_eq!(state.outbox.len(), QUEUED_FRAMES);
    let written = state.outbox.pop_front().unwrap();
    state.written(id, written.bytes.len());
    assert!(state.enqueue_input(id, Kind::Data, b"x"));
}

#[test]
fn queue_holds_at_most_1_mib_of_framed_bytes() {
    let (mut state, id) = bound_sender();
    assert!(!state.enqueue_input(id, Kind::Data, &vec![0; QUEUED_BYTES - HEADER + 1]));
    assert!(state.enqueue_input(id, Kind::Data, &vec![0; QUEUED_BYTES - 2 * HEADER - 1]));
    assert!(!state.enqueue_input(id, Kind::Data, b"xx"));
    assert!(state.enqueue_input(id, Kind::Data, b"x"));
    assert!(!state.enqueue_input(id, Kind::Data, b"x"));
    state.senders.get_mut(&id).unwrap().wanted.focus = Some(true);
    state.sync_viewer(id);
    assert_eq!(state.outbox.len(), 2);
    let written = state.outbox.pop_front().unwrap();
    state.written(id, written.bytes.len());
    let frames: Vec<u8> = state.outbox.iter().map(|out| out.bytes[4]).collect();
    assert_eq!(frames, [Kind::Data as u8, Kind::Focus as u8]);
}

#[test]
fn unbound_sender_holds_typed_input_and_drops_replies() {
    let mut state = State::default();
    let stream = state.open_stream();
    let viewer = Viewer {
        grid: grid(80, 24),
        display: None,
        shown: true,
        focus: None,
    };
    state.senders.insert(stream.id, Sender::new(viewer));
    assert!(state.enqueue_input(stream.id, Kind::Data, b"typed"));
    assert!(!state.enqueue_input(stream.id, Kind::AutomaticInput, b"reply"));
    assert!(state.outbox.is_empty());
    assert_eq!(state.senders[&stream.id].held, [b"typed".to_vec()]);
    state.detach(stream.id);
    assert!(!state.enqueue_input(stream.id, Kind::Data, b"late"));
}

#[test]
fn input_the_writer_has_not_taken_returns_to_its_sender_when_the_link_drops() {
    let mut state = State::default();
    let stream = state.open_stream();
    let viewer = Viewer {
        grid: grid(80, 24),
        display: None,
        shown: true,
        focus: None,
    };
    state.senders.insert(stream.id, Sender::new(viewer.clone()));
    state.bind_attachment(stream.id, &json!({"channel": 7}), viewer);
    assert!(state.enqueue_input(stream.id, Kind::Data, b"first"));
    assert!(state.enqueue_input(stream.id, Kind::AutomaticInput, b"reply"));
    assert!(state.enqueue_input(stream.id, Kind::Data, b"second"));
    assert_eq!(state.outbox.len(), 3);
    state.link_down();
    assert!(state.outbox.is_empty());
    let sender = &state.senders[&stream.id];
    assert_eq!(sender.held, [b"first".to_vec(), b"second".to_vec()]);
    assert_eq!(sender.queued_frames, 2);
    assert_eq!(sender.queued_bytes, 2 * HEADER + 11);
}

#[test]
fn another_owners_grid_is_never_the_viewers_fit() {
    let mut grids = AttachmentGrids::default();
    assert!(grids.set_viewer_fit(grid(80, 24)));
    grids.owner = SizeOwner::Machine("other".to_string());
    assert!(grids.set_terminal(grid(120, 40)));
    assert!(!grids.set_terminal(grid(120, 40)));
    assert_eq!(grids.fit, grid(80, 24));
    assert!(!grids.set_viewer_fit(grid(80, 24)));
    assert!(!grids.can_feed());
    grids.requested = surface(120, 40);
    assert!(grids.resize_pending());
    assert!(!grids.can_feed());
    grids.confirmed = surface(120, 40);
    assert!(grids.can_feed());
    grids.owner = SizeOwner::ThisViewer;
    assert!(grids.can_feed());
    assert!(grids.set_terminal(grid(80, 24)));
    assert!(!grids.can_feed());
}

fn surface(columns: u16, rows: u16) -> SurfaceGrid {
    SurfaceGrid {
        grid: grid(columns, rows),
        cell_width: 9,
        cell_height: 18,
    }
}

#[test]
fn feed_waits_for_the_surface_to_commit_the_announced_grid() {
    let gate = GridGate::default();
    assert_eq!(gate.begin_feed(Duration::ZERO), Err(FeedRefusal::NoGrid));
    assert!(gate.terminal_sized(grid(120, 40)));
    assert!(!gate.terminal_sized(grid(120, 40)));
    assert_eq!(gate.begin_feed(Duration::ZERO), Err(FeedRefusal::TimedOut));
    assert_eq!(gate.begin_layout(), Some(grid(120, 40)));
    assert_eq!(gate.begin_layout(), None);
    assert_eq!(
        gate.finish_layout(grid(80, 24), Some(surface(120, 40))),
        (true, false)
    );
    assert_eq!(gate.grids().fit, grid(80, 24));
    assert_eq!(gate.begin_feed(Duration::ZERO), Err(FeedRefusal::TimedOut));
    assert_eq!(gate.begin_layout(), None);
    assert!(!gate.surface_resized(surface(120, 40)));
    assert_eq!(gate.begin_feed(Duration::ZERO), Ok(()));
    assert!(!gate.viewport_changed());
    assert_eq!(gate.begin_layout(), None);
    assert!(gate.end_feed());
    assert_eq!(gate.begin_feed(Duration::ZERO), Err(FeedRefusal::TimedOut));
    assert_eq!(gate.begin_layout(), Some(grid(120, 40)));
    assert_eq!(
        gate.finish_layout(grid(80, 24), Some(surface(120, 40))),
        (false, false)
    );
    assert_eq!(gate.begin_feed(Duration::ZERO), Ok(()));
}

#[test]
fn surface_grid_nobody_asked_for_wants_the_announced_grid_again() {
    let gate = GridGate::default();
    gate.terminal_sized(grid(120, 40));
    gate.begin_layout();
    gate.finish_layout(grid(80, 24), Some(surface(120, 40)));
    assert!(!gate.surface_resized(surface(120, 40)));
    assert_eq!(gate.begin_feed(Duration::ZERO), Ok(()));
    assert!(!gate.surface_resized(surface(96, 32)));
    assert!(gate.end_feed());
    assert_eq!(gate.begin_feed(Duration::ZERO), Err(FeedRefusal::TimedOut));
    assert_eq!(gate.begin_layout(), Some(grid(120, 40)));
    let rescaled = SurfaceGrid {
        cell_width: 18,
        ..surface(120, 40)
    };
    assert_eq!(
        gate.finish_layout(grid(64, 19), Some(rescaled)),
        (true, false)
    );
    assert_eq!(gate.begin_layout(), None);
    assert!(!gate.surface_resized(surface(96, 32)));
    assert_eq!(gate.begin_feed(Duration::ZERO), Err(FeedRefusal::TimedOut));
    assert!(!gate.surface_resized(rescaled));
    assert_eq!(gate.begin_feed(Duration::ZERO), Ok(()));
}

#[test]
fn waiting_feed_is_released_by_the_surface_or_by_close() {
    let gate = Arc::new(GridGate::default());
    gate.terminal_sized(grid(100, 30));
    gate.begin_layout();
    gate.finish_layout(grid(100, 30), Some(surface(100, 30)));
    let feeder = gate.clone();
    let fed = thread::spawn(move || feeder.begin_feed(Duration::from_secs(60)));
    gate.surface_resized(surface(100, 30));
    assert_eq!(fed.join().unwrap(), Ok(()));
    gate.end_feed();
    gate.terminal_sized(grid(90, 20));
    let feeder = gate.clone();
    let fed = thread::spawn(move || feeder.begin_feed(Duration::from_secs(60)));
    gate.close();
    assert_eq!(fed.join().unwrap(), Err(FeedRefusal::Closed));
    assert_eq!(gate.begin_layout(), None);
}

#[test]
fn events_name_document_and_machine_changes_past_their_snapshot() {
    let air = MachineInfo {
        id: "core-air".into(),
        name: "air".into(),
        state: "connected".into(),
        home: Some("/Users/d".into()),
    };
    let listed =
        json!([{"id": "core-air", "name": "air", "state": "connected", "home": "/Users/d"}]);
    let snapshot = ServerEvent::Snapshot(json!({"seq": 4, "terminals": [], "machines": listed}));
    assert_eq!(
        snapshot.notices(0),
        [Notice::Machines(vec![air.clone()]), Notice::Missed]
    );
    let bare = ServerEvent::Snapshot(json!({"seq": 4, "terminals": []}));
    assert_eq!(bare.notices(0), [Notice::Missed]);
    let event = |seq: u64, kind: &str, machine: Option<&str>, data: serde_json::Value| {
        ServerEvent::Event(json!({"jsonrpc": "2.0", "method": "event",
            "params": {"seq": seq, "type": kind, "machine": machine, "data": data}}))
    };
    let layout = json!({"name": "zenterm", "version": 9});
    assert_eq!(
        event(5, "doc", Some("air"), layout.clone()).notices(4),
        [Notice::Document {
            name: "zenterm".into(),
            machine: Some("air".into()),
            version: 9
        }]
    );
    assert_eq!(
        event(5, "doc", None, layout.clone()).notices(4),
        [Notice::Document {
            name: "zenterm".into(),
            machine: None,
            version: 9
        }]
    );
    assert!(event(4, "doc", None, layout).notices(4).is_empty());
    assert!(
        event(5, "doc", None, json!({"name": "zenterm"}))
            .notices(4)
            .is_empty()
    );
    let gone = json!({"id": "core-air", "name": "air", "state": "removed", "home": ""});
    assert_eq!(
        event(6, "machine", None, gone).notices(4),
        [Notice::Machine(MachineInfo {
            state: "removed".into(),
            home: None,
            ..air
        })]
    );
    assert!(event(7, "status", None, json!({})).notices(4).is_empty());
    let missed =
        ServerEvent::Event(json!({"method": "missed", "params": {"seq": 9, "machines": []}}));
    assert_eq!(
        missed.notices(4),
        [Notice::Machines(vec![]), Notice::Missed]
    );
    assert!(ServerEvent::Disconnected.notices(0).is_empty());
}
