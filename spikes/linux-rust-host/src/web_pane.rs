#[cfg(feature = "webkit")]
pub mod enabled {
    use gtk4::glib;
    use std::cell::RefCell;
    use std::io::{Read, Write};
    use std::net::TcpListener;
    use std::path::Path;
    use std::rc::Rc;
    use webkit6::prelude::*;
    use webkit6::{NetworkSession, UserContentInjectedFrames, UserContentManager, UserScript, UserScriptInjectionTime, WebView};

    #[derive(Default)]
    pub struct WebProbeState {
        pub messages: Vec<String>,
        pub dom_counter_after_hide: Option<String>,
    }

    pub struct WebProbe {
        pub primary_view: WebView,
        pub isolated_view: WebView,
        pub state: Rc<RefCell<WebProbeState>>,
        pub base_url: String,
    }

    fn start_loopback_server() -> String {
        let listener = TcpListener::bind("127.0.0.1:0").expect("bind loopback");
        let addr = listener.local_addr().unwrap();
        let html = r#"<!doctype html>
<html>
<head>
<meta charset="utf-8">
<style>
  html, body { margin: 0; padding: 16px; background: #10243a; color: #5ef2a8; font-family: monospace; }
  #badge { display: inline-block; padding: 10px 14px; background: #1e4d3b; color: #ffffff; border: 2px solid #5ef2a8; }
</style>
</head>
<body>
  <div id="badge">WebKitGTK Probe</div>
  <div id="status">loading</div>
  <script>
    const params = new URLSearchParams(location.search);
    const id = params.get("id") || "unknown";
    const prior = localStorage.getItem("zen_isolation_key");
    localStorage.setItem("zen_isolation_key", id);
    window.__zen_live_token = "alive-" + id;
    document.getElementById("status").textContent = "id=" + id + " prior=" + String(prior);
    window.zen.send(JSON.stringify({ id, prior }));
  </script>
</body>
</html>"#;

        std::thread::spawn(move || {
            for stream in listener.incoming().flatten() {
                let mut stream = stream;
                let mut buf = [0u8; 1024];
                let _ = stream.read(&mut buf);
                let resp = format!(
                    "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{}",
                    html.len(),
                    html
                );
                let _ = stream.write_all(resp.as_bytes());
                let _ = stream.flush();
            }
        });
        format!("http://127.0.0.1:{}", addr.port())
    }

    fn build_isolated_view(
        data_dir: &Path,
        cache_dir: &Path,
        state: Rc<RefCell<WebProbeState>>,
    ) -> WebView {
        std::fs::create_dir_all(data_dir).expect("create data_dir");
        std::fs::create_dir_all(cache_dir).expect("create cache_dir");

        let session = NetworkSession::new(
            Some(data_dir.to_str().unwrap()),
            Some(cache_dir.to_str().unwrap()),
        );
        let ucm = UserContentManager::new();
        let injected = UserScript::new(
            "window.zen = { send: function(msg) { window.webkit.messageHandlers.zen.postMessage(String(msg)); } };",
            UserContentInjectedFrames::TopFrameOnly,
            UserScriptInjectionTime::Start,
            &[],
            &[],
        );
        ucm.add_script(&injected);
        ucm.register_script_message_handler("zen", None);
        ucm.connect_script_message_received(Some("zen"), move |_ucm, value| {
            let text = value.to_str().to_string();
            println!("webkit-bridge: received window.zen.send -> {text}");
            state.borrow_mut().messages.push(text);
        });

        let view = WebView::builder()
            .network_session(&session)
            .user_content_manager(&ucm)
            .build();
        view.set_hexpand(true);
        view.set_vexpand(true);
        view
    }

    pub fn create_probe(base_dir: &Path) -> WebProbe {
        let base_url = start_loopback_server();
        let state = Rc::new(RefCell::new(WebProbeState::default()));

        let primary_view = build_isolated_view(
            &base_dir.join("machine-a-data"),
            &base_dir.join("machine-a-cache"),
            state.clone(),
        );
        let isolated_view = build_isolated_view(
            &base_dir.join("machine-b-data"),
            &base_dir.join("machine-b-cache"),
            state.clone(),
        );

        primary_view.load_uri(&format!("{base_url}/?id=machine-a"));
        isolated_view.load_uri(&format!("{base_url}/?id=machine-b"));

        WebProbe {
            primary_view,
            isolated_view,
            state,
            base_url,
        }
    }

    pub fn verify_live_js_token(view: &WebView, state: Rc<RefCell<WebProbeState>>) {
        view.evaluate_javascript(
            "window.__zen_live_token + ':' + localStorage.getItem('zen_isolation_key')",
            None,
            None,
            None::<&gtk4::gio::Cancellable>,
            move |res| {
                if let Ok(val) = res {
                    let s = val.to_str().to_string();
                    println!("webkit-post-hide: js state preserved -> {s}");
                    state.borrow_mut().dom_counter_after_hide = Some(s);
                }
            },
        );
    }
}
