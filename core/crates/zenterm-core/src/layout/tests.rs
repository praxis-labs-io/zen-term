use super::*;
use std::collections::{BTreeMap, HashMap, HashSet};
use uuid::Uuid;

fn term(cwd: Option<&str>, address: Option<&str>) -> Terminal {
    Terminal {
        cwd: cwd.map(str::to_string),
        terminal: address.map(str::to_string),
        pane: None,
        record: None,
        page: None,
    }
}

fn leaf(address: &str) -> Pane {
    Pane::Leaf(Box::new(term(Some("/a"), Some(address))))
}

fn row(addresses: &[&str]) -> Pane {
    let mut iter = addresses.iter();
    let first = leaf(iter.next().expect("non-empty row"));
    iter.fold(first, |acc, addr| Pane::Split {
        axis: Axis::Vertical,
        ratio: 0.5,
        a: Box::new(acc),
        b: Box::new(leaf(addr)),
    })
}

fn float(address: &str) -> Float {
    Float {
        pane: term(Some("/a"), Some(address)),
    }
}

fn tab(panes: Pane) -> Tab {
    Tab {
        key: Uuid::new_v4(),
        name: None,
        panes,
        drawers: Drawers::default(),
        scratch: None,
        floats: Vec::new(),
        recipe: None,
    }
}

fn workspace(folder: &str, tabs: Vec<Tab>) -> Workspace {
    Workspace {
        key: Uuid::new_v4(),
        folder: folder.into(),
        configured: false,
        name: None,
        pinned_name: None,
        worktree: None,
        tabs,
    }
}

fn doc(workspaces: Vec<Workspace>) -> LayoutDocument {
    LayoutDocument {
        workspaces,
        core: None,
    }
}

fn tiled_addresses(workspaces: &[Workspace]) -> HashSet<String> {
    workspaces
        .iter()
        .flat_map(|w| &w.tabs)
        .flat_map(|t| t.panes.terminals())
        .filter_map(|t| t.terminal.clone())
        .collect()
}

fn all_addresses(workspaces: &[Workspace]) -> Vec<String> {
    let mut out: Vec<String> = workspaces
        .iter()
        .flat_map(|w| &w.tabs)
        .flat_map(Tab::terminals)
        .filter_map(|t| t.terminal.clone())
        .collect();
    out.sort();
    out
}

fn places(address: &str, workspaces: &[Workspace]) -> Vec<Uuid> {
    workspaces
        .iter()
        .flat_map(|w| &w.tabs)
        .flat_map(|t| {
            t.terminals()
                .into_iter()
                .filter(|term| term.terminal.as_deref() == Some(address))
                .map(|_| t.key)
                .collect::<Vec<_>>()
        })
        .collect()
}

#[test]
fn document_round_trips_all_schemas_and_wire_formats() {
    let mut served = BTreeMap::new();
    served.insert(
        "file:///repo/docs".into(),
        "http://127.0.0.1:4000/abc".into(),
    );
    let nav_id = Uuid::new_v4();
    let page = Page {
        url: "http://localhost:3000/a".into(),
        token: Some(12),
        session_state: Some(vec![0, 1, 255]),
        served_folders: Some(served),
        agent_id: Some("server/t9".into()),
        parent: Some("server/t9".into()),
        agent_navigation: Some(AgentNavigation {
            id: nav_id,
            url: "http://localhost:3000/b".into(),
        }),
    };
    let mut page_term = term(Some("/repo"), None);
    page_term.pane = Some(99);
    page_term.page = Some(page);

    let mut t = tab(Pane::Split {
        axis: Axis::Vertical,
        ratio: 0.4,
        a: Box::new(leaf("t1")),
        b: Box::new(Pane::Leaf(Box::new(page_term.clone()))),
    });
    t.name = Some("Build".into());
    t.drawers.bottom = Some(term(Some("/repo"), Some("t4")));
    t.floats.push(Float {
        pane: Terminal {
            cwd: Some("/repo".into()),
            terminal: Some("t5".into()),
            pane: Some(77),
            record: Some(Record {
                name: Some("tests".into()),
                parent: Some(3),
                outlives_parent: true,
            }),
            page: None,
        },
    });
    let ws = Workspace {
        key: Uuid::new_v4(),
        folder: "/repo-wt".into(),
        configured: true,
        name: Some("Repo".into()),
        pinned_name: Some("Pinned".into()),
        worktree: Some(Worktree {
            parent_title: "Repo".into(),
            parent_folder: "/repo".into(),
            name: "wt".into(),
        }),
        tabs: vec![t],
    };
    let original = LayoutDocument {
        workspaces: vec![ws],
        core: Some("core-1".into()),
    };

    assert_eq!(original.schema(), 4);
    let encoded = original.encode().expect("encode");
    let raw: serde_json::Value = serde_json::from_slice(&encoded).expect("json");
    assert_eq!(raw["schema"], 4);
    let ws_key = raw["workspaces"][0]["key"].as_str().expect("key");
    assert_eq!(
        ws_key,
        ws_key.to_uppercase(),
        "UUID must serialize uppercase"
    );
    let leaf_b = &raw["workspaces"][0]["tabs"][0]["panes"]["split"]["b"]["leaf"];
    assert!(
        leaf_b.get("pane").is_none(),
        "pane token must never serialize"
    );
    assert_eq!(
        leaf_b["page"]["servedFolders"],
        serde_json::json!(["file:///repo/docs", "http://127.0.0.1:4000/abc"])
    );
    assert_eq!(leaf_b["page"]["sessionState"], "AAH/");

    let decoded = LayoutDocument::decode(&encoded).expect("decode");
    let mut expected = original;
    expected.workspaces[0].tabs[0] = expected.workspaces[0].tabs[0].map_terminals(&mut |term| {
        let mut copy = term.clone();
        copy.pane = None;
        copy
    });
    assert_eq!(decoded, expected);

    let mut scratch_shell_tab = tab(leaf("t1"));
    scratch_shell_tab.scratch = Some(term(Some("/repo"), Some("t2")));
    assert_eq!(
        doc(vec![workspace("/repo", vec![scratch_shell_tab])]).schema(),
        2
    );

    let mut scratch_page_tab = tab(leaf("t1"));
    scratch_page_tab.scratch = Some(Terminal {
        cwd: Some("/repo".into()),
        terminal: None,
        pane: None,
        record: None,
        page: Some(Page {
            url: "http://localhost:3000".into(),
            token: Some(1),
            session_state: None,
            served_folders: None,
            agent_id: None,
            parent: None,
            agent_navigation: None,
        }),
    });
    let scratch_page_doc = doc(vec![workspace("/repo", vec![scratch_page_tab])]);
    assert_eq!(scratch_page_doc.schema(), 5);
    assert_eq!(
        LayoutDocument::decode(&scratch_page_doc.encode().unwrap()).unwrap(),
        scratch_page_doc
    );
}

#[test]
fn schema_one_migrates_and_validation_rejects_bad_documents() {
    let local = Uuid::new_v4();
    let keyed = Uuid::new_v4();
    let schema_one = format!(
        r#"{{"schema":1,"core":"c1","workspaces":[
          {{"key":"{}","folder":"/Users/me","host":"box","configured":false,
            "tabs":[{{"panes":{{"leaf":{{"cwd":"/"}}}},"drawers":{{}},"floats":[]}}]}},
          {{"key":"{}","folder":"/repo","configured":true,"name":"Repo",
            "tabs":[
              {{"key":"{}","name":"Build","panes":{{"leaf":{{"cwd":"/repo","terminal":"t1","pane":4}}}},"drawers":{{}},"floats":[]}},
              {{"panes":{{"leaf":{{"cwd":"/repo","terminal":"t4"}}}},"drawers":{{}},"floats":[]}}]}}]}}"#,
        Uuid::new_v4().as_hyphenated().to_string().to_uppercase(),
        local.as_hyphenated().to_string().to_uppercase(),
        keyed.as_hyphenated().to_string().to_uppercase(),
    );

    let migrated = LayoutDocument::decode(schema_one.as_bytes()).expect("migrate");
    assert_eq!(migrated.schema(), 2);
    assert_eq!(migrated.core.as_deref(), Some("c1"));
    assert_eq!(migrated.workspaces.len(), 1);
    assert_eq!(migrated.workspaces[0].key, local);
    assert_eq!(migrated.workspaces[0].tabs.len(), 2);
    assert_eq!(migrated.workspaces[0].tabs[0].key, keyed);
    assert_ne!(migrated.workspaces[0].tabs[1].key, keyed);
    assert_eq!(
        LayoutDocument::decode(&migrated.encode().unwrap()).unwrap(),
        migrated
    );

    assert_eq!(
        LayoutDocument::decode(br#"{"schema":6,"workspaces":[]}"#),
        Err(LayoutUnreadableError::Newer { schema: 6 })
    );
    assert_eq!(
        LayoutDocument::decode(br#"{"workspaces":[]}"#),
        Err(LayoutUnreadableError::Schema { schema: None })
    );
    assert_eq!(
        LayoutDocument::decode(br#"{"schema":0,"workspaces":[]}"#),
        Err(LayoutUnreadableError::Schema { schema: Some(0) })
    );

    let empty_ws = doc(vec![workspace("/a", vec![])]);
    assert!(matches!(
        LayoutDocument::decode(&empty_ws.encode().unwrap()),
        Err(LayoutUnreadableError::Damaged { .. })
    ));

    let bad_ratio = doc(vec![workspace(
        "/a",
        vec![tab(Pane::Split {
            axis: Axis::Vertical,
            ratio: 1.5,
            a: Box::new(leaf("t1")),
            b: Box::new(leaf("t2")),
        })],
    )]);
    assert!(matches!(
        LayoutDocument::decode(&bad_ratio.encode().unwrap()),
        Err(LayoutUnreadableError::Damaged { .. })
    ));

    let dup = workspace("/a", vec![tab(leaf("t1"))]);
    let dup_doc = doc(vec![dup.clone(), dup]);
    assert!(matches!(
        LayoutDocument::decode(&dup_doc.encode().unwrap()),
        Err(LayoutUnreadableError::Damaged { .. })
    ));
}

#[test]
fn machine_address_translation_and_removal_and_rename() {
    let on_air = ServerIds {
        core: Some("air-core".into()),
        by_name: HashMap::from([("work".into(), "work-core".into())]),
    };
    let on_work = ServerIds {
        core: Some("work-core".into()),
        by_name: HashMap::from([("air".into(), "air-core".into())]),
    };
    let mut t = tab(leaf("t1"));
    t.floats.push(float("work-core/t17"));
    t.scratch = Some(term(Some("/air"), Some("pi-core/t4")));
    let stored = LayoutDocument {
        workspaces: vec![workspace("/air", vec![t])],
        core: Some("air-core".into()),
    };

    let seen_on_air = stored.seen(None, &on_air);
    assert_eq!(
        all_addresses(&seen_on_air.workspaces),
        vec!["pi-core/t4", "t1", "work/t17"]
    );
    let seen_on_work = stored.seen(Some("air"), &on_work);
    assert_eq!(
        all_addresses(&seen_on_work.workspaces),
        vec!["air/t1", "pi-core/t4", "t17"]
    );
    assert_eq!(
        seen_on_work.stored(Some("air"), Some("air-core".into()), &on_work),
        stored
    );

    let removed = stored.removing_terminals(&HashSet::from([
        "work-core/t17".into(),
        "pi-core/t4".into(),
    ]));
    assert!(removed.workspaces[0].tabs[0].floats.is_empty());
    assert!(removed.workspaces[0].tabs[0].scratch.is_none());

    let tab_key = stored.workspaces[0].tabs[0].key;
    let renamed = stored.renaming_tab(tab_key, "  Build  ").expect("renamed");
    assert_eq!(renamed.workspaces[0].tabs[0].name.as_deref(), Some("Build"));
    let cleared = renamed.renaming_tab(tab_key, "   ").expect("cleared");
    assert_eq!(cleared.workspaces[0].tabs[0].name, None);
    assert!(stored.renaming_tab(Uuid::new_v4(), "x").is_none());

    assert_eq!(
        LayoutDocument::given_name("\nApi\r\nserver\n").as_deref(),
        Some("Api server")
    );
    assert_eq!(
        LayoutDocument::given_name("Api\u{2028}server").as_deref(),
        Some("Api server")
    );
    assert_eq!(LayoutDocument::given_name("\n\u{1B}\u{85}"), None);
    assert_eq!(
        LayoutDocument::given_name(" 👩‍💻 نمی‌خواهم ").as_deref(),
        Some("👩‍💻 نمی‌خواهم")
    );

    let key = "7B5B2E0C-8C0E-4C39-9A37-0A4C4B8E7F10";
    let multiline = format!(
        r#"{{"schema":2,"workspaces":[{{"key":"{key}","folder":"/a","configured":false,"name":"my\napp","pinnedName":"your\napp","tabs":[{{"key":"{key}","name":"one\ntwo","drawers":{{}},"floats":[],"panes":{{"leaf":{{"cwd":"/a","record":{{"name":"re\nview","parent":3,"outlivesParent":true}}}}}}}}]}}]}}"#
    );
    let cleaned = LayoutDocument::decode(multiline.as_bytes()).expect("decode multiline names");
    assert_eq!(cleaned.workspaces[0].name.as_deref(), Some("my app"));
    assert_eq!(
        cleaned.workspaces[0].pinned_name.as_deref(),
        Some("your app")
    );
    assert_eq!(
        cleaned.workspaces[0].tabs[0].name.as_deref(),
        Some("one two")
    );
    assert_eq!(
        cleaned.workspaces[0].tabs[0].terminals()[0]
            .record
            .as_ref()
            .and_then(|r| r.name.as_deref()),
        Some("re view")
    );
}

#[test]
fn move_versus_close_handback_keeps_panes_added_to_reopened_tab_in_either_write_order() {
    let reopened = tab(leaf("t1"));
    let orig = tab(row(&["t0", "t1"]));

    let mut reopened_split = reopened.clone();
    reopened_split.panes = row(&["t1", "t2"]);

    let base_ws = workspace("/repo", vec![reopened.clone()]);
    let app_a = workspace("/repo", vec![reopened_split.clone()]);
    let app_b = Workspace {
        key: base_ws.key,
        tabs: vec![orig.clone()],
        ..base_ws.clone()
    };
    let app_a = Workspace {
        key: base_ws.key,
        ..app_a
    };

    for (mine, stored) in [(&app_a, &app_b), (&app_b, &app_a)] {
        let merged = merge_layouts(
            &doc(vec![base_ws.clone()]),
            &doc(vec![mine.clone()]),
            &doc(vec![stored.clone()]),
        );
        assert_eq!(places("t1", &merged.workspaces), vec![orig.key]);
        assert_eq!(
            tiled_addresses(&merged.workspaces),
            HashSet::from(["t0".into(), "t1".into(), "t2".into()])
        );
    }

    let mut reopened_with_float = reopened.clone();
    reopened_with_float.floats.push(float("t2"));
    let app_a_float = Workspace {
        key: base_ws.key,
        tabs: vec![reopened_with_float],
        ..base_ws.clone()
    };

    for (mine, stored) in [(&app_a_float, &app_b), (&app_b, &app_a_float)] {
        let merged = merge_layouts(
            &doc(vec![base_ws.clone()]),
            &doc(vec![mine.clone()]),
            &doc(vec![stored.clone()]),
        );
        assert_eq!(places("t1", &merged.workspaces), vec![orig.key]);
        assert_eq!(
            all_addresses(&merged.workspaces),
            vec!["t0", "t1", "t2"],
            "float added to reopened tab must not be dropped on handback"
        );
    }

    let kept = tab(leaf("t9"));
    let close_base = workspace("/repo", vec![reopened.clone(), kept.clone()]);
    let closed_side = Workspace {
        key: close_base.key,
        tabs: vec![kept.clone()],
        ..close_base.clone()
    };
    let mut floated_tab = reopened.clone();
    floated_tab.floats.push(float("t2"));
    let float_side = Workspace {
        key: close_base.key,
        tabs: vec![floated_tab, kept.clone()],
        ..close_base.clone()
    };
    for (mine, stored) in [(&closed_side, &float_side), (&float_side, &closed_side)] {
        let merged = merge_layouts(
            &doc(vec![close_base.clone()]),
            &doc(vec![mine.clone()]),
            &doc(vec![stored.clone()]),
        );
        assert_eq!(merged.workspaces[0].tabs, vec![kept.clone()]);
    }
}

#[test]
fn concurrent_reopen_and_late_save_from_empty_base_keeps_added_float_and_holds_moved_pane_once() {
    let mut reopened = tab(leaf("t1"));
    reopened.floats.push(float("t2"));
    let orig = tab(row(&["t0", "t1"]));
    let ws_key = Uuid::new_v4();

    let empty = Workspace {
        key: ws_key,
        ..workspace("/repo", vec![])
    };
    let with_reopened = Workspace {
        key: ws_key,
        ..workspace("/repo", vec![reopened])
    };
    let with_orig = Workspace {
        key: ws_key,
        ..workspace("/repo", vec![orig.clone()])
    };

    let merged = merge_layouts(
        &doc(vec![empty]),
        &doc(vec![with_reopened]),
        &doc(vec![with_orig]),
    );
    assert_eq!(places("t1", &merged.workspaces), vec![orig.key]);
    assert_eq!(all_addresses(&merged.workspaces), vec!["t0", "t1", "t2"]);
}

#[test]
fn cross_workspace_handback_preserves_drawer_added_to_emptied_tab() {
    let reopened = tab(leaf("t1"));
    let orig = tab(row(&["t0", "t1"]));
    let ws_a = workspace("/a", vec![reopened.clone()]);
    let ws_b = workspace("/b", vec![tab(leaf("t9"))]);

    let mut reopened_with_drawer = reopened;
    reopened_with_drawer.drawers.bottom = Some(term(Some("/a"), Some("t2")));
    let ws_a_drawer = Workspace {
        tabs: vec![reopened_with_drawer],
        ..ws_a.clone()
    };
    let ws_b_handback = Workspace {
        tabs: vec![ws_b.tabs[0].clone(), orig.clone()],
        ..ws_b.clone()
    };

    for (mine, stored) in [
        (
            vec![ws_a_drawer.clone(), ws_b.clone()],
            vec![ws_b_handback.clone()],
        ),
        (
            vec![ws_b_handback.clone()],
            vec![ws_a_drawer.clone(), ws_b.clone()],
        ),
    ] {
        let merged = merge_layouts(
            &doc(vec![ws_a.clone(), ws_b.clone()]),
            &doc(mine),
            &doc(stored),
        );
        assert_eq!(places("t1", &merged.workspaces), vec![orig.key]);
        assert_eq!(
            all_addresses(&merged.workspaces),
            vec!["t0", "t1", "t2", "t9"]
        );
    }
}

#[test]
fn independent_divider_resizes_and_worktree_block_gathering_merge() {
    let make_tree = |outer: f64, inner: f64| Pane::Split {
        axis: Axis::Vertical,
        ratio: outer,
        a: Box::new(leaf("t1")),
        b: Box::new(Pane::Split {
            axis: Axis::Horizontal,
            ratio: inner,
            a: Box::new(leaf("t2")),
            b: Box::new(leaf("t3")),
        }),
    };
    let base_tab = tab(make_tree(0.5, 0.5));
    let mut mine_tab = base_tab.clone();
    mine_tab.panes = make_tree(0.7, 0.4);
    let mut stored_tab = base_tab.clone();
    stored_tab.panes = make_tree(0.5, 0.6);

    let base_ws = workspace("/a", vec![base_tab]);
    let mine_ws = Workspace {
        tabs: vec![mine_tab],
        ..base_ws.clone()
    };
    let stored_ws = Workspace {
        tabs: vec![stored_tab],
        ..base_ws.clone()
    };
    let merged = merge_layouts(
        &doc(vec![base_ws]),
        &doc(vec![mine_ws]),
        &doc(vec![stored_ws]),
    );
    assert_eq!(merged.workspaces[0].tabs[0].panes, make_tree(0.7, 0.6));

    let configured = |folder: &str, parent: Option<&str>| Workspace {
        key: Uuid::new_v4(),
        folder: folder.into(),
        configured: true,
        name: None,
        pinned_name: None,
        worktree: parent.map(|p| Worktree {
            parent_title: "a".into(),
            parent_folder: p.into(),
            name: "wt".into(),
        }),
        tabs: vec![tab(Pane::Leaf(Box::new(term(Some(folder), None))))],
    };
    let app = configured("/app", None);
    let other = configured("/other", None);
    let one = configured("/app-one", Some("/app"));
    let two = configured("/app-two", Some("/app"));
    let last = configured("/last", None);
    let merged = merge_layouts(
        &doc(vec![app.clone(), one.clone(), other.clone(), last.clone()]),
        &doc(vec![other.clone(), last.clone(), app.clone(), one.clone()]),
        &doc(vec![app, one, two, other, last]),
    );
    let folders: Vec<&str> = merged
        .workspaces
        .iter()
        .map(|w| w.folder.as_str())
        .collect();
    assert_eq!(
        folders,
        vec!["/other", "/last", "/app", "/app-one", "/app-two"]
    );
}

#[test]
fn deeply_nested_trees_and_newer_deep_schemas_decode_without_depth_failure() {
    let mut deep = leaf("t0");
    for i in 1..=80 {
        deep = Pane::Split {
            axis: Axis::Vertical,
            ratio: 0.5,
            a: Box::new(leaf(&format!("t{i}"))),
            b: Box::new(deep),
        };
    }
    let original = doc(vec![workspace("/deep", vec![tab(deep)])]);
    let encoded = original.encode().expect("encode deep tree");
    let decoded = LayoutDocument::decode(&encoded).expect("decode deep tree");
    assert_eq!(decoded, original);

    let mut newer_value: serde_json::Value =
        document::deserialize_unbounded(&encoded).expect("parse value");
    newer_value["schema"] = serde_json::json!(CURRENT_SCHEMA + 1);
    let newer_bytes = serde_json::to_vec(&newer_value).expect("serialize newer");
    assert_eq!(
        LayoutDocument::decode(&newer_bytes),
        Err(LayoutUnreadableError::Newer {
            schema: CURRENT_SCHEMA + 1
        })
    );
}

#[test]
fn new_pages_with_colliding_tokens_survive_tab_close_and_unnamed_tab_keeps_stored_name() {
    let page_pane = |url: &str| {
        Pane::Leaf(Box::new(Terminal {
            cwd: Some("/a".into()),
            terminal: None,
            pane: None,
            record: None,
            page: Some(Page {
                url: url.into(),
                token: Some(101),
                session_state: None,
                served_folders: None,
                agent_id: None,
                parent: None,
                agent_navigation: None,
            }),
        }))
    };

    let tab_a = tab(leaf("t1"));
    let kept_a = tab(leaf("t2"));
    let tab_b = tab(leaf("t3"));
    let ws_a = workspace("/a", vec![tab_a.clone(), kept_a.clone()]);
    let ws_b = workspace("/b", vec![tab_b.clone()]);

    let mut mine_tab_a = tab_a;
    mine_tab_a.panes = Pane::Split {
        axis: Axis::Vertical,
        ratio: 0.5,
        a: Box::new(leaf("t1")),
        b: Box::new(page_pane("https://a.test")),
    };
    let mine = doc(vec![
        Workspace {
            tabs: vec![mine_tab_a, kept_a.clone()],
            ..ws_a.clone()
        },
        ws_b.clone(),
    ]);

    let mut stored_tab_b = tab_b;
    stored_tab_b.panes = Pane::Split {
        axis: Axis::Vertical,
        ratio: 0.5,
        a: Box::new(leaf("t3")),
        b: Box::new(page_pane("https://b.test")),
    };
    let stored = doc(vec![
        Workspace {
            tabs: vec![kept_a],
            ..ws_a.clone()
        },
        Workspace {
            tabs: vec![stored_tab_b],
            ..ws_b.clone()
        },
    ]);

    let merged = merge_layouts(&doc(vec![ws_a, ws_b]), &mine, &stored);
    let mut urls: Vec<String> = merged
        .workspaces
        .iter()
        .flat_map(|w| &w.tabs)
        .flat_map(|t| t.panes.terminals())
        .filter_map(|t| t.page.as_ref().map(|p| p.url.clone()))
        .collect();
    urls.sort();
    assert_eq!(urls, vec!["https://a.test", "https://b.test"]);

    let shared_tab = tab(leaf("t1"));
    let mut stored_named = shared_tab.clone();
    stored_named.name = Some("Remote".into());
    let ws_base = workspace("/c", vec![]);
    let ws_mine = Workspace {
        tabs: vec![shared_tab],
        ..ws_base.clone()
    };
    let ws_stored = Workspace {
        tabs: vec![stored_named],
        ..ws_base.clone()
    };
    let merged_name = merge_layouts(
        &doc(vec![ws_base]),
        &doc(vec![ws_mine]),
        &doc(vec![ws_stored]),
    );
    assert_eq!(
        merged_name.workspaces[0].tabs[0].name.as_deref(),
        Some("Remote")
    );
}

#[test]
fn a_pages_parent_survives_a_merge_and_leaves_the_schema_an_older_app_reads() {
    let page_pane = |parent: Option<&str>| {
        let mut terminal = term(Some("/a"), None);
        terminal.page = Some(Page {
            url: "http://localhost:3000".into(),
            token: Some(7),
            session_state: None,
            served_folders: None,
            agent_id: None,
            parent: parent.map(Into::into),
            agent_navigation: None,
        });
        Pane::Leaf(Box::new(terminal))
    };
    let with_page = |page: Pane| Pane::Split {
        axis: Axis::Vertical,
        ratio: 0.5,
        a: Box::new(leaf("t1")),
        b: Box::new(page),
    };
    let parents = |document: &LayoutDocument| {
        document.workspaces[0].tabs[0]
            .panes
            .terminals()
            .iter()
            .filter_map(|t| t.page.as_ref())
            .map(|p| p.parent.clone())
            .collect::<Vec<_>>()
    };
    let base = doc(vec![workspace("/a", vec![tab(leaf("t1"))])]);
    let mut held = base.clone();
    held.workspaces[0].tabs[0].panes = with_page(page_pane(Some("air-server/t7")));
    let mut dropped = base.clone();
    dropped.workspaces[0].tabs[0].panes = with_page(page_pane(None));

    let written = LayoutDocument::decode(&held.encode().unwrap()).unwrap();
    assert_eq!(written, held);
    assert_eq!(held.schema(), dropped.schema());
    assert_eq!(
        parents(&merge_layouts(&base, &held, &base)),
        [Some("air-server/t7".to_string())]
    );
    assert_eq!(
        parents(&merge_layouts(&base, &base, &held)),
        [Some("air-server/t7".to_string())]
    );
    assert_eq!(
        parents(&merge_layouts(&dropped, &held, &dropped)),
        [Some("air-server/t7".to_string())]
    );
}

fn unnamed(cwd: &str) -> Pane {
    Pane::Leaf(Box::new(term(Some(cwd), None)))
}

fn beside(a: Pane, b: Pane) -> Pane {
    Pane::Split {
        axis: Axis::Vertical,
        ratio: 0.5,
        a: Box::new(a),
        b: Box::new(b),
    }
}

#[test]
fn a_new_workspace_whose_terminal_is_unnamed_waits_for_its_writer() {
    let incoming = doc(vec![workspace("/a", vec![tab(unnamed("/a"))])]);

    assert!(incoming.withholding_unnamed(&[]).workspaces.is_empty());
}

#[test]
fn a_named_terminal_shows_at_once() {
    let incoming = doc(vec![workspace("/a", vec![tab(leaf("t24"))])]);

    assert_eq!(incoming.withholding_unnamed(&[]), incoming);
}

#[test]
fn a_new_tab_whose_terminal_is_unnamed_waits_and_the_named_tabs_stay() {
    let shown = workspace("/a", vec![tab(leaf("t1"))]);
    let mut incoming = shown.clone();
    incoming.tabs.push(tab(unnamed("/a")));

    let withheld = doc(vec![incoming]).withholding_unnamed(std::slice::from_ref(&shown));

    assert_eq!(withheld.workspaces, vec![shown]);
}

#[test]
fn a_split_whose_new_terminal_is_unnamed_keeps_the_tree_shown() {
    let shown = workspace("/a", vec![tab(leaf("t1"))]);
    let mut incoming = shown.clone();
    incoming.tabs[0].panes = beside(leaf("t1"), unnamed("/a"));

    let withheld = doc(vec![incoming]).withholding_unnamed(std::slice::from_ref(&shown));

    assert_eq!(withheld.workspaces, vec![shown]);
}

#[test]
fn the_readers_own_unnamed_pane_stays_matched_by_folder_in_order() {
    let mut shown = workspace("/a", vec![tab(beside(leaf("t1"), unnamed("/a")))]);
    let mut incoming = shown.clone();
    incoming.tabs[0].panes = beside(
        beside(leaf("t1"), unnamed("/a")),
        beside(unnamed("/b"), unnamed("/a")),
    );

    let withheld = doc(vec![incoming]).withholding_unnamed(std::slice::from_ref(&shown));

    shown.tabs[0].panes = beside(leaf("t1"), unnamed("/a"));
    assert_eq!(withheld.workspaces, vec![shown]);
}

#[test]
fn a_page_names_no_terminal_and_still_shows() {
    let mut page = term(Some("/a"), None);
    page.page = Some(Page {
        url: "file:///a/index.html".into(),
        token: Some(7),
        session_state: None,
        served_folders: None,
        parent: None,
        agent_id: None,
        agent_navigation: None,
    });
    let incoming = doc(vec![workspace("/a", vec![tab(Pane::Leaf(Box::new(page)))])]);

    assert_eq!(incoming.withholding_unnamed(&[]), incoming);
}

#[test]
fn an_unnamed_drawer_scratch_or_float_waits_and_keeps_what_this_app_shows_there() {
    let mut shown = workspace("/a", vec![tab(leaf("t1"))]);
    shown.tabs[0].drawers.right = Some(term(Some("/a"), Some("t2")));
    let mut incoming = shown.clone();
    incoming.tabs[0].drawers.bottom = Some(term(Some("/a"), None));
    incoming.tabs[0].drawers.right = Some(term(Some("/a"), None));
    incoming.tabs[0].scratch = Some(term(Some("/a"), None));
    incoming.tabs[0].floats = vec![Float {
        pane: term(Some("/a"), None),
    }];

    let withheld = doc(vec![incoming]).withholding_unnamed(std::slice::from_ref(&shown));

    assert_eq!(withheld.workspaces, vec![shown]);
}

#[test]
fn a_shown_tab_whose_every_pane_is_unnamed_keeps_the_tree_shown() {
    let mut shown = workspace("/a", vec![tab(leaf("t1"))]);
    let mut incoming = shown.clone();
    incoming.tabs[0].panes = unnamed("/a");
    incoming.tabs[0].drawers.bottom = Some(term(Some("/a"), Some("t1")));

    let withheld = doc(vec![incoming]).withholding_unnamed(std::slice::from_ref(&shown));

    shown.tabs[0].drawers.bottom = Some(term(Some("/a"), Some("t1")));
    assert_eq!(withheld.workspaces, vec![shown]);
}

#[test]
fn the_main_pane_keeps_pointing_at_its_pane_when_one_before_it_waits() {
    let mut incoming = tab(beside(unnamed("/a"), beside(leaf("t1"), leaf("t2"))));
    incoming.recipe = Some(Recipe {
        tab: 0,
        main_pane: Some(1),
    });
    let mut gone_main = incoming.clone();
    gone_main.recipe = Some(Recipe {
        tab: 0,
        main_pane: Some(0),
    });

    let withheld = doc(vec![workspace("/a", vec![incoming, gone_main])]).withholding_unnamed(&[]);

    let recipes: Vec<_> = withheld.workspaces[0]
        .tabs
        .iter()
        .map(|t| t.recipe.clone())
        .collect();
    assert_eq!(
        recipes,
        [
            Some(Recipe {
                tab: 0,
                main_pane: Some(0)
            }),
            Some(Recipe {
                tab: 0,
                main_pane: None
            })
        ]
    );
}

#[test]
fn the_readers_own_unnamed_pane_is_the_one_with_its_record() {
    let mut own = term(Some("/a"), None);
    own.record = Some(Record {
        name: Some("mine".into()),
        parent: None,
        outlives_parent: false,
    });
    let mut other = term(Some("/a"), None);
    other.record = Some(Record {
        name: Some("review".into()),
        parent: None,
        outlives_parent: false,
    });
    let shown = workspace(
        "/a",
        vec![tab(beside(leaf("t1"), Pane::Leaf(Box::new(own.clone()))))],
    );
    let mut incoming = shown.clone();
    incoming.tabs[0].panes = beside(
        Pane::Leaf(Box::new(other)),
        beside(leaf("t1"), Pane::Leaf(Box::new(own))),
    );

    let withheld = doc(vec![incoming]).withholding_unnamed(std::slice::from_ref(&shown));

    assert_eq!(withheld.workspaces, vec![shown]);
}
