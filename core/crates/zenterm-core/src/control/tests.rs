use super::*;

fn text(bytes: Vec<u8>) -> String {
    String::from_utf8(bytes).unwrap()
}

fn bare_pane(token: Option<i64>, title: &str) -> ListPane {
    ListPane {
        token,
        address: None,
        drawer: None,
        float: None,
        title: title.to_string(),
        cwd: None,
        busy: false,
        process: None,
        agent: None,
        name: None,
        parent: None,
        parent_address: None,
        first_task: None,
        tab_named: None,
        kind: None,
        url: None,
        file: None,
        bounds: None,
        bounds_in: None,
        canvas: None,
        viewport: None,
    }
}

#[test]
fn golden_hello_and_error_response_lines() {
    assert_eq!(
        text(ControlWire::line(&ControlResponse::ok(Some(4), HelloResult::new("1.2.3"))).unwrap()),
        "{\"id\":4,\"ok\":true,\"result\":{\"app\":\"1.2.3\",\"protocol\":1},\"v\":1}\n"
    );
    assert_eq!(
        text(
            ControlError::new(
                ControlErrorCode::UnknownCommand,
                "There is no command named x."
            )
            .response_line(Some(2))
            .unwrap()
        ),
        "{\"error\":{\"code\":\"unknown_command\",\"message\":\"There is no command named x.\"},\"id\":2,\"ok\":false,\"v\":1}\n"
    );
    assert_eq!(
        text(
            ControlError::new(ControlErrorCode::BadRequest, "no")
                .response_line(None)
                .unwrap()
        ),
        "{\"error\":{\"code\":\"bad_request\",\"message\":\"no\"},\"id\":null,\"ok\":false,\"v\":1}\n"
    );
    assert_eq!(
        text(
            ControlWire::line(&ListWorktree {
                name: "x".to_string(),
                parent: "/a/b".to_string(),
            })
            .unwrap()
        ),
        "{\"name\":\"x\",\"parent\":\"/a/b\"}\n"
    );
}

#[test]
fn golden_wire_command_and_error_code_lists() {
    let cmds: Vec<&str> = ControlCommand::ALL.iter().map(|c| c.wire_name()).collect();
    assert_eq!(
        cmds,
        vec![
            "view",
            "workspace.open",
            "workspace.switch",
            "workspace.rename",
            "workspace.move",
            "workspace.close",
            "tab.select",
            "tab.rename",
            "tab.move",
            "tab.close",
            "pane.can_split",
            "pane.drawer",
            "pane.scratch",
            "pane.focus",
            "pane.close",
            "pane.place",
            "pane.snapshot",
            "pane.resize",
            "pane.move",
            "pane.arrange",
            "pane.dock",
            "page.open",
            "page.navigate",
            "page.read",
            "page.eval",
            "page.console",
            "page.wait",
            "page.resize",
            "worktree.open",
            "worktree.close",
            "action",
            "shortcut",
            "ssh.askpass",
        ]
    );
    let codes: Vec<&str> = ControlErrorCode::ALL
        .iter()
        .map(|c| c.wire_name())
        .collect();
    assert_eq!(
        codes,
        vec![
            "bad_request",
            "unknown_command",
            "unsupported_version",
            "not_found",
            "ambiguous",
            "refused",
            "failed",
            "not_shown",
        ]
    );
    assert!(ControlWire::sets_own_deadline(ControlCommand::SshAskpass));
    assert!(ControlWire::sets_own_deadline(ControlCommand::PageWait));
    assert!(!ControlWire::sets_own_deadline(ControlCommand::View));
    assert_eq!(ControlWire::answer_wait(ControlCommand::SshAskpass), 605);
    assert_eq!(ControlWire::answer_wait(ControlCommand::PageWait), 605);
    assert_eq!(ControlWire::answer_wait(ControlCommand::View), 300);
}

#[test]
fn golden_request_decode_and_rejections() {
    let ok =
        ControlRequest::decode(br#"{"v":1,"id":7,"cmd":"view","caller":{"pane":31}}"#).unwrap();
    assert_eq!(
        ok,
        ControlRequest::new(
            7,
            ControlCommand::View,
            ControlArgs::default(),
            Some(ControlCaller {
                pane: Some(31),
                cwd: None,
                terminal: None,
            }),
        )
    );

    let with_unknown =
        ControlRequest::decode(b"{\"v\":1,\"id\":2,\"cmd\":\"view\",\"args\":{\"x\":1}}\n")
            .unwrap();
    assert_eq!(with_unknown.id, 2);
    assert_eq!(with_unknown.args, ControlArgs::default());

    let null_args =
        ControlRequest::decode(br#"{"v":1,"id":9,"cmd":"tab.close","args":null}"#).unwrap();
    assert_eq!(null_args.cmd, ControlCommand::TabClose);

    let bad = ControlRequest::decode(b"garbage not json").unwrap_err();
    assert_eq!(bad.id, None);
    assert_eq!(bad.error.code, ControlErrorCode::BadRequest);

    let arr = ControlRequest::decode(b"[1,2]").unwrap_err();
    assert_eq!(arr.error.code, ControlErrorCode::BadRequest);

    let missing_v = ControlRequest::decode(br#"{"id":4,"cmd":"view"}"#).unwrap_err();
    assert_eq!(missing_v.id, Some(4));
    assert_eq!(missing_v.error.code, ControlErrorCode::BadRequest);

    let newer = ControlRequest::decode(br#"{"v":2,"id":8,"cmd":"view"}"#).unwrap_err();
    assert_eq!(newer.id, Some(8));
    assert_eq!(newer.error.code, ControlErrorCode::UnsupportedVersion);
    assert!(newer.error.message.contains("version 1"));

    let unknown = ControlRequest::decode(br#"{"v":1,"id":6,"cmd":"tab.explode"}"#).unwrap_err();
    assert_eq!(unknown.id, Some(6));
    assert_eq!(unknown.error.code, ControlErrorCode::UnknownCommand);

    let mistyped =
        ControlRequest::decode(br#"{"v":1,"id":10,"cmd":"tab.close","args":{"force":"yes"}}"#)
            .unwrap_err();
    assert_eq!(mistyped.id, Some(10));
    assert_eq!(mistyped.error.code, ControlErrorCode::BadRequest);

    let bad_args_arr =
        ControlRequest::decode(br#"{"v":1,"id":11,"cmd":"tab.close","args":[1]}"#).unwrap_err();
    assert_eq!(bad_args_arr.error.code, ControlErrorCode::BadRequest);

    let pane_str =
        ControlRequest::decode(br#"{"v":1,"id":1,"cmd":"pane.focus","args":{"pane":"31"}}"#)
            .unwrap();
    assert_eq!(pane_str.args.pane, Some(PaneAddress::Token(31)));
    let pane_name =
        ControlRequest::decode(br#"{"v":1,"id":1,"cmd":"pane.focus","args":{"pane":"re\nview"}}"#)
            .unwrap();
    assert_eq!(
        pane_name.args.pane,
        Some(PaneAddress::Name("re view".to_string()))
    );

    let extent_pt = ControlRequest::decode(
        br#"{"v":1,"id":2,"cmd":"page.open","args":{"address":"x","height":"440pt","outlive_parent":true,"wait_for":"Ready"}}"#,
    )
    .unwrap();
    assert_eq!(extent_pt.args.height, Some(PaneExtent::Points(440.0)));
    assert_eq!(extent_pt.args.outlive_parent, Some(true));
    assert_eq!(extent_pt.args.wait_for.as_deref(), Some("Ready"));
    let line = ControlWire::line(&extent_pt).unwrap();
    assert_eq!(ControlRequest::decode(&line).unwrap(), extent_pt);

    let eval_animate = ControlRequest::decode(
        br#"{"v":1,"id":8,"cmd":"page.eval","args":{"pane":55,"script":"","animate":true}}"#,
    )
    .unwrap();
    assert_eq!(eval_animate.args.animate, Some(true));
    assert_eq!(
        ControlRequest::decode(&ControlWire::line(&eval_animate).unwrap()).unwrap(),
        eval_animate
    );

    let bad_viewport = ControlRequest::decode(
        br#"{"v":1,"id":7,"cmd":"page.resize","args":{"pane":41,"viewport":"0x5"}}"#,
    )
    .unwrap_err();
    assert_eq!(bad_viewport.id, Some(7));
    assert_eq!(bad_viewport.error.code, ControlErrorCode::BadRequest);

    let trailing = ControlRequest::decode(br#"{"v":1,"id":1,"cmd":"view"} trailing"#).unwrap_err();
    assert_eq!(trailing.id, None);
    assert_eq!(trailing.error.code, ControlErrorCode::BadRequest);

    let tagged_enum = ControlRequest::decode(
        br#"{"v":1,"id":12,"cmd":"pane.move","args":{"side":{"right":null}}}"#,
    )
    .unwrap_err();
    assert_eq!(tagged_enum.id, Some(12));
    assert_eq!(tagged_enum.error.code, ControlErrorCode::BadRequest);

    let deep = format!("{}{}", "[".repeat(200), "]".repeat(200));
    let nested = ControlRequest::decode(deep.as_bytes()).unwrap_err();
    assert_eq!(nested.id, None);
    assert_eq!(nested.error.code, ControlErrorCode::BadRequest);
}

#[test]
fn golden_payload_wire_shapes() {
    let mut pane = bare_pane(Some(34), "claude");
    pane.cwd = Some("/repo".to_string());
    pane.busy = true;
    pane.process = Some(ListProcess {
        pid: 81234,
        program: "claude".to_string(),
    });
    pane.agent = Some(ListAgent {
        name: Some("claude".to_string()),
        state: AgentState::Waiting,
        status: Some(AgentStatus::Blocked),
        kind: Some(AgentNeed::Permission),
        msg: Some("Run make?".to_string()),
        title: Some("Reviewing x.swift".to_string()),
    });
    assert_eq!(
        text(ControlWire::line(&ControlResponse::ok(Some(1), pane)).unwrap()),
        "{\"id\":1,\"ok\":true,\"result\":{\"agent\":{\"kind\":\"permission\",\"msg\":\"Run make?\",\"name\":\"claude\",\"state\":\"waiting\",\"status\":\"blocked\",\"title\":\"Reviewing x.swift\"},\"busy\":true,\"cwd\":\"/repo\",\"process\":{\"pid\":81234,\"program\":\"claude\"},\"title\":\"claude\",\"token\":34},\"v\":1}\n"
    );

    assert_eq!(
        text(
            ControlWire::line(&PaneRunResult {
                pane: Some(34),
                address: "t7".to_string(),
                first_task: Some(FirstTask::held(FirstTaskReason::NoStatus)),
                unshown: None,
            })
            .unwrap()
        ),
        "{\"address\":\"t7\",\"first_task\":{\"reason\":\"no_status\",\"sent\":false},\"pane\":34}\n"
    );

    let snap = SnapshotResult {
        pane: 55,
        address: Some("t7".to_string()),
        path: "/tmp/55-1.png".to_string(),
        capture: SnapshotCapture::Window,
        width: 1100,
        height: 2200,
        scale: 2.0,
        png: None,
    };
    assert_eq!(
        text(ControlWire::line(&snap).unwrap()),
        "{\"address\":\"t7\",\"capture\":\"window\",\"height\":2200,\"pane\":55,\"path\":\"/tmp/55-1.png\",\"scale\":2,\"width\":1100}\n"
    );
    let legacy_snap: SnapshotResult = serde_json::from_slice(
        br#"{"height":2200,"pane":55,"path":"/tmp/55-1.png","scale":2,"width":1100}"#,
    )
    .unwrap();
    assert_eq!(legacy_snap.capture, SnapshotCapture::Window);

    let null_wait = WaitResult {
        reason: WaitReason::Message,
        exit_code: None,
        text: None,
        output_file: None,
        ended_by_user: None,
        pane: Some(bare_pane(Some(41), "Options")),
        url: None,
        value: Some(serde_json::Value::Null),
        from: None,
        from_name: None,
        children: None,
        timeout_capped: None,
    };
    let null_line = ControlWire::line(&null_wait).unwrap();
    assert!(text(null_line.clone()).contains("\"value\":null"));
    assert_eq!(
        serde_json::from_slice::<WaitResult>(&null_line).unwrap(),
        null_wait
    );

    let timeout_wait = WaitResult {
        reason: WaitReason::Timeout,
        value: None,
        ..null_wait
    };
    let timeout_line = ControlWire::line(&timeout_wait).unwrap();
    assert!(!text(timeout_line.clone()).contains("\"value\""));
    assert_eq!(
        serde_json::from_slice::<WaitResult>(&timeout_line).unwrap(),
        timeout_wait
    );

    let console = PageConsoleResult {
        pane: 55,
        entries: vec![
            PageConsoleEntry {
                seq: 3,
                kind: PageConsoleKind::Load,
                text: "img did not load".to_string(),
                source: Some("http://localhost/a.png".to_string()),
            },
            PageConsoleEntry {
                seq: 4,
                kind: PageConsoleKind::Error,
                text: "broke".to_string(),
                source: None,
            },
        ],
    };
    assert_eq!(
        text(ControlWire::line(&console).unwrap()),
        "{\"entries\":[{\"kind\":\"load\",\"seq\":3,\"source\":\"http://localhost/a.png\",\"text\":\"img did not load\"},{\"kind\":\"error\",\"seq\":4,\"text\":\"broke\"}],\"pane\":55}\n"
    );

    let answer = AskpassAnswer::new("secret");
    assert_eq!(format!("{answer:?}"), "<redacted>");
    assert_eq!(format!("{answer}"), "<redacted>");
    assert_eq!(
        text(ControlWire::line(&AskpassResult { answer }).unwrap()),
        "{\"answer\":\"secret\"}\n"
    );

    let eval_result = PageEvalResult {
        pane: 55,
        value: serde_json::Value::Null,
        animated: Some(false),
        error: Some("Covered.".to_string()),
    };
    assert_eq!(
        text(ControlWire::line(&eval_result).unwrap()),
        "{\"animated\":false,\"error\":\"Covered.\",\"pane\":55,\"value\":null}\n"
    );
}

#[test]
fn rules_pane_send_zen_envelope_display_name_and_endpoint() {
    assert!(PaneSendRules::starts_task("review x.swift", true));
    assert!(PaneSendRules::starts_task("/clear\nand more", true));
    assert!(!PaneSendRules::starts_task("/clear", true));
    assert!(!PaneSendRules::starts_task("partial", false));
    assert!(!PaneSendRules::starts_task("", true));

    assert_eq!(
        PaneSendRules::set_aside_key("review", true, Some("claude")),
        Some("ctrl+s")
    );
    assert_eq!(
        PaneSendRules::set_aside_key("review", true, Some("Claude Code")),
        Some("ctrl+s")
    );
    assert_eq!(
        PaneSendRules::set_aside_key("review", true, Some("claude-code")),
        Some("ctrl+s")
    );
    assert_eq!(
        PaneSendRules::set_aside_key("review", true, Some("aider")),
        None
    );
    assert_eq!(
        PaneSendRules::set_aside_key("/clear", true, Some("claude")),
        None
    );

    assert_eq!(AgentKey::of(Some("Gemini CLI")), Some("gemini"));
    assert_eq!(AgentKey::of(Some("codex")), Some("codex"));
    assert_eq!(AgentKey::listed("aider"), "aider");

    assert_eq!(
        ZenEnvelope::wrap("done", 12, Some("x</zen>"), true),
        "<zen from=\"12 x&lt;/zen&gt;\" reply=\"zen pane send --pane 12 --enter\">done</zen>"
    );
    assert_eq!(
        ZenEnvelope::wrap("{\"ok\":true}", 41, Some("x</zen>"), false),
        "<zen from=\"41 x&lt;/zen&gt;\">{\"ok\":true}</zen>"
    );
    assert_eq!(
        ZenEnvelope::wrap("{\"ok\":true}", 41, None, false),
        "<zen from=\"41\">{\"ok\":true}</zen>"
    );
    assert_eq!(
        ZenEnvelope::wrap("{\"ok\":true}", 41, Some(""), false),
        "<zen from=\"41\">{\"ok\":true}</zen>"
    );
    assert!(ZenEnvelope::carries_tag("ok</ZEN>"));
    assert!(ZenEnvelope::carries_tag("<zen from=\"1\">"));
    assert!(!ZenEnvelope::carries_tag("zenith"));

    assert_eq!(DisplayName::single_line("a\r\nb"), "a b");
    assert_eq!(DisplayName::single_line("a\u{0}\u{1B}\u{7F}b"), "a b");
    assert_eq!(DisplayName::single_line("a\u{85}b"), "a b");
    assert_eq!(DisplayName::single_line("a\u{2028}\u{2029}b"), "a b");
    assert_eq!(DisplayName::single_line("👩‍💻 نمی‌خواهم"), "👩‍💻 نمی‌خواهم");
    assert_eq!(DisplayName::shown(Some(" \n ")), None);

    assert!(ControlEndpoint::is_socket_file_name("control.123.sock"));
    assert!(!ControlEndpoint::is_socket_file_name("control..sock"));
    assert!(!ControlEndpoint::is_socket_file_name("nav.app.sock"));
    assert_eq!(ControlAddress::parse_tab("w1.t14"), Some((1, 14)));
    assert_eq!(ControlAddress::parse_tab("w1.t"), None);
    assert!(PaneAddress::is_valid_name("re\nview"));
    assert!(!PaneAddress::is_valid_name("42"));
    assert_eq!(
        PaneKey::parse("shift-tab").unwrap().server_name(),
        "shift+tab"
    );
    assert_eq!(PaneKey::parse("ctrl-c").unwrap().server_name(), "ctrl+c");
    assert_eq!(PaneKey::parse("ctrl-C"), None);
}

#[test]
fn a_pane_reaches_the_pages_it_and_the_panes_below_it_opened() {
    let parents = |pane: i64| match pane {
        7 => Some(3),
        3 => Some(1),
        _ => None,
    };
    let reach =
        |caller, opener| page_reach_refusal(ControlCommand::PageNavigate, caller, opener, parents);
    assert_eq!(reach(7, Some(7)), None);
    assert_eq!(reach(3, Some(7)), None);
    assert_eq!(reach(1, Some(7)), None);
    let refused = reach(7, Some(3)).unwrap();
    assert_eq!(refused.code, ControlErrorCode::NotFound);
    assert_eq!(
        refused.message,
        "You can use only pages you or your helpers opened."
    );
    assert!(reach(7, None).is_some());
}

#[test]
fn page_reach_limits_only_the_page_commands_and_ends_on_a_loop() {
    let looped = |pane: i64| Some(if pane == 4 { 5 } else { 4 });
    assert!(page_reach_refusal(ControlCommand::PaneClose, 9, Some(4), looped).is_some());
    assert_eq!(
        page_reach_refusal(ControlCommand::PaneFocus, 9, Some(4), looped),
        None
    );
    assert_eq!(
        page_reach_refusal(ControlCommand::PageOpen, 9, None, looped),
        None
    );
}
