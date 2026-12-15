import AppKit
import AppLog
internal import GhosttyKit

// One `ghostty_app_t` per process. C callbacks use `shared`, since `userdata` would need `self` before init.
final class GhosttyApp {
    private static var _shared: GhosttyApp?

    // Later surfaces' themes do not apply here; `updateSurfaceConfig` gives one surface its own config.
    static func shared(theme: TerminalTheme?, behavior: TerminalBehavior?) -> GhosttyApp {
        if let existing = _shared { return existing }
        let created = GhosttyApp(theme: theme, behavior: behavior)
        _shared = created
        return created
    }

    static var shared: GhosttyApp {
        guard let shared = _shared else {
            fatalError("GhosttyApp accessed before the first GhosttySurface created it")
        }
        return shared
    }

    let app: ghostty_app_t
    // libghostty keeps a reference to the config it was created with, so it is freed only after a swap.
    private var config: ghostty_config_t
    private var lastConfigText: String?
    private(set) var appliedTheme: TerminalTheme?
    private(set) var appliedBehavior: TerminalBehavior?
    // Building a config is a synchronous file round-trip; `ghostty_surface_update_config` copies, so sharing is safe.
    private var surfaceConfigCache: [String: ghostty_config_t] = [:]
    private var focusObservers: [NSObjectProtocol] = []
    private var colorScheme = GHOSTTY_COLOR_SCHEME_LIGHT

    // Never loads default config files, so a user's ~/.config/ghostty cannot skew zen-term.
    private init(theme: TerminalTheme?, behavior: TerminalBehavior?) {
        Self.useBundledResources()

        guard ghostty_init(UInt(CommandLine.argc), CommandLine.unsafeArgv) == GHOSTTY_SUCCESS else {
            fatalError("ghostty_init failed")
        }

        guard let cfg = ghostty_config_new() else { fatalError("ghostty_config_new failed") }
        if let generated = GhosttyConfigWriter.writeConfig(for: theme, behavior: behavior) {
            ghostty_config_load_file(cfg, generated)
        }
        ghostty_config_finalize(cfg)
        Self.logDiagnostics(of: cfg, context: "init")
        config = cfg
        appliedTheme = theme
        appliedBehavior = behavior

        var runtime = ghostty_runtime_config_s(
            userdata: nil,
            supports_selection_clipboard: false,
            wakeup_cb: { _ in GhosttyApp.wakeup() },
            action_cb: { app, target, action in GhosttyApp.action(app, target, action) },
            read_clipboard_cb: { ud, loc, state, mimes, mimesLen, list in
                GhosttyApp.readClipboard(ud, loc, state, mimes, mimesLen, list)
            },
            confirm_read_clipboard_cb: { ud, confirm, state, request in
                GhosttyApp.confirmReadClipboard(ud, confirm, state, request)
            },
            write_clipboard_cb: { ud, _, content, len, _ in GhosttyApp.writeClipboard(ud, content, len) },
            close_surface_cb: { ud, alive in GhosttyApp.closeSurface(ud, alive) }
        )

        guard let app = ghostty_app_new(&runtime, cfg) else {
            fatalError("ghostty_app_new failed")
        }
        self.app = app
        adoptColorScheme(for: theme)
        ghostty_app_set_focus(app, NSApp.isActive)
        observeAppFocus()
    }

    deinit {
        for focusObserver in focusObservers { NotificationCenter.default.removeObserver(focusObserver) }
        clearSurfaceConfigCache()
    }

    func tick() { ghostty_app_tick(app) }

    static func makeSurface(
        _ config: TerminalSurfaceConfig, backend: inout ghostty_surface_config_s, externalIO: GhosttyExternalIO?
    ) -> ghostty_surface_t? {
        let app = shared(theme: config.theme, behavior: config.behavior)
        app.adoptColorScheme(for: config.theme)
        let command = config.command.map { ([$0] + config.args).map(GhosttyShellWord.quote).joined(separator: " ") }
        return backend.withStrings(
            workingDirectory: config.workingDirectory?.path,
            command: command,
            environment: config.environment
        ) { cfg in
            guard let externalIO else { return ghostty_surface_new(app.app, &cfg) }
            return externalIO.withCallbacks { callbacks in
                cfg.external_io = callbacks
                return ghostty_surface_new(app.app, &cfg)
            }
        }
    }

    // libghostty's app focus gates cursor blink and is otherwise set only once at creation.
    private func observeAppFocus() {
        let center = NotificationCenter.default
        let apply: (Bool) -> Void = { [weak self] focused in
            guard let self else { return }
            ghostty_app_set_focus(self.app, focused)
            self.tick()
        }
        focusObservers = [
            center.addObserver(
                forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
            ) { _ in apply(true) },
            center.addObserver(
                forName: NSApplication.didResignActiveNotification, object: nil, queue: .main
            ) { _ in apply(false) },
        ]
    }

    func updateConfig(theme: TerminalTheme?, behavior: TerminalBehavior?) {
        let text = GhosttyConfigWriter.configText(for: theme, behavior: behavior)
        guard text != lastConfigText else { return }
        guard let cfg = ghostty_config_new() else { return }
        guard let path = GhosttyConfigWriter.writeConfig(for: theme, behavior: behavior) else {
            ghostty_config_free(cfg)
            return
        }
        ghostty_config_load_file(cfg, path)
        ghostty_config_finalize(cfg)
        Self.logDiagnostics(of: cfg, context: "updateConfig")
        adoptColorScheme(for: theme)
        ghostty_app_update_config(app, cfg)
        let old = config
        config = cfg
        ghostty_config_free(old)
        lastConfigText = text
        appliedTheme = theme
        appliedBehavior = behavior
        clearSurfaceConfigCache()
        tick()
    }

    // A new surface's child can ask for the scheme before `ghostty_surface_set_color_scheme` lands.
    func adoptColorScheme(for theme: TerminalTheme?) {
        guard let background = theme?.background else { return }
        let scheme = Self.colorScheme(of: background)
        guard scheme != colorScheme else { return }
        colorScheme = scheme
        ghostty_app_set_color_scheme(app, scheme)
    }

    // From the background, not `effectiveAppearance`, which reads light for a dark theme on a light system.
    static func colorScheme(of background: TerminalColor) -> ghostty_color_scheme_e {
        background.isDark ? GHOSTTY_COLOR_SCHEME_DARK : GHOSTTY_COLOR_SCHEME_LIGHT
    }

    @discardableResult
    func updateSurfaceConfig(
        _ surfacePtr: ghostty_surface_t, theme: TerminalTheme?, behavior: TerminalBehavior,
        shaderAnimation: GhosttyConfigWriter.ShaderAnimation, fontSize: CGFloat? = nil
    ) -> Bool {
        let text = GhosttyConfigWriter.configText(
            for: theme, behavior: behavior, shaderAnimation: shaderAnimation, fontSize: fontSize)
        if let cached = surfaceConfigCache[text] {
            ghostty_surface_update_config(surfacePtr, cached)
            tick()
            return true
        }
        guard let cfg = ghostty_config_new() else { return false }
        guard
            let path = GhosttyConfigWriter.writeConfig(
                for: theme, behavior: behavior, shaderAnimation: shaderAnimation,
                variant: "surface", fontSize: fontSize)
        else {
            ghostty_config_free(cfg)
            return false
        }
        ghostty_config_load_file(cfg, path)
        ghostty_config_finalize(cfg)
        Self.logDiagnostics(of: cfg, context: "updateSurfaceConfig")
        surfaceConfigCache[text] = cfg
        ghostty_surface_update_config(surfacePtr, cfg)
        tick()
        return true
    }

    // The config is fully generated, so any diagnostic means a setting this ghostty pin silently ignores.
    static func diagnostics(of cfg: ghostty_config_t) -> [String] {
        (0..<ghostty_config_diagnostics_count(cfg)).compactMap { index in
            ghostty_config_get_diagnostic(cfg, index).message.map { String(cString: $0) }
        }
    }

    private static func logDiagnostics(of cfg: ghostty_config_t, context: String) {
        for message in diagnostics(of: cfg) {
            Log.error("GhosttyApp: config diagnostic (\(context)): \(message)", category: .config)
        }
    }

    private func clearSurfaceConfigCache() {
        for config in surfaceConfigCache.values { ghostty_config_free(config) }
        surfaceConfigCache.removeAll()
    }

    // Always overrides an inherited `GHOSTTY_RESOURCES_DIR`, which launching from Ghostty would mismatch.
    private static func useBundledResources() {
        guard let dir = TerminalKitResources.ghosttyResourcesPath else {
            Log.warning(
                "GhosttyApp: staged ghostty resources missing — shell integration and "
                    + "terminfo degraded. Re-run bin/build-ghosttykit.", category: .surface)
            return
        }
        // swiftlint:disable:next set_env - runs before ghostty_init, when libghostty takes its copy of the environment
        setenv("GHOSTTY_RESOURCES_DIR", dir, 1)
    }

    private static func wakeup() {
        DispatchQueue.main.async { GhosttyApp.shared.tick() }
    }

    private static func action(
        _ app: ghostty_app_t?, _ target: ghostty_target_s, _ action: ghostty_action_s
    ) -> Bool {
        guard target.tag == GHOSTTY_TARGET_SURFACE,
            let surfacePtr = target.target.surface,
            let surface = GhosttySurfaceHandle.surface(from: ghostty_surface_userdata(surfacePtr))
        else { return false }
        return surface.handle(action)
    }

    private static let plainTextMime = "text/plain"

    // Never answers UNAVAILABLE: libghostty drops that result for an OSC 52 read, which leaves the program waiting.
    private static func readClipboard(
        _ userdata: UnsafeMutableRawPointer?,
        _ location: ghostty_clipboard_e,
        _ state: UnsafeMutableRawPointer?,
        _ mimes: UnsafePointer<UnsafePointer<CChar>?>?,
        _ mimesLen: Int,
        _ list: Bool
    ) -> ghostty_clipboard_read_result_e {
        guard location == GHOSTTY_CLIPBOARD_STANDARD,
            let surface = GhosttySurfaceHandle.surface(from: userdata), let ptr = surface.surfacePtr
        else { return GHOSTTY_CLIPBOARD_READ_UNSUPPORTED }
        let pasteboardText = TerminalPaste.text(.general)
        let wantsText = (0..<mimesLen).contains { index in
            mimes?[index].map { String(cString: $0) } == plainTextMime
        }
        let text = wantsText ? pasteboardText : nil
        completeClipboardRequest(ptr, state, text: text, listsText: list && pasteboardText != nil)
        return GHOSTTY_CLIPBOARD_READ_STARTED
    }

    private static func completeClipboardRequest(
        _ surfacePtr: ghostty_surface_t, _ state: UnsafeMutableRawPointer?, text: String?, listsText: Bool
    ) {
        plainTextMime.withCString { mime in
            var availableMime: UnsafePointer<CChar>? = mime
            (text ?? "").utf8CString.withUnsafeBufferPointer { bytes in
                var content = ghostty_clipboard_content_s(
                    mime: mime, data: bytes.baseAddress, len: bytes.count - 1)
                withUnsafePointer(to: &content) { contentPtr in
                    withUnsafePointer(to: &availableMime) { availablePtr in
                        var complete = ghostty_clipboard_complete_s(
                            contents: text == nil ? nil : contentPtr,
                            contents_len: text == nil ? 0 : 1,
                            available: listsText ? availablePtr : nil,
                            available_len: listsText ? 1 : 0,
                            confirmed: false,
                            remember: false)
                        GhosttyInput.completeClipboardRequest(surfacePtr, &complete, state)
                    }
                }
            }
        }
    }

    // Denies every program read, OSC 52 and Kitty alike, so a remote host never sees the clipboard. Denying answers it.
    private static func confirmReadClipboard(
        _ userdata: UnsafeMutableRawPointer?,
        _ confirm: UnsafePointer<ghostty_clipboard_confirm_s>?,
        _ state: UnsafeMutableRawPointer?,
        _ request: ghostty_clipboard_request_e
    ) {
        guard let surface = GhosttySurfaceHandle.surface(from: userdata), let ptr = surface.surfacePtr else { return }
        guard let confirmation = confirm?.pointee,
            request != GHOSTTY_CLIPBOARD_REQUEST_OSC_52_READ, request != GHOSTTY_CLIPBOARD_REQUEST_KITTY_READ
        else {
            ghostty_surface_deny_clipboard_request(ptr, state)
            return
        }
        var complete = ghostty_clipboard_complete_s(
            contents: confirmation.contents,
            contents_len: confirmation.contents_len,
            available: confirmation.available,
            available_len: confirmation.available_len,
            confirmed: true,
            remember: false)
        GhosttyInput.completeClipboardRequest(ptr, &complete, state)
    }

    // The data is length-delimited and not NUL-terminated.
    private static func writeClipboard(
        _ userdata: UnsafeMutableRawPointer?,
        _ content: UnsafePointer<ghostty_clipboard_content_s>?,
        _ len: Int
    ) {
        guard let surface = GhosttySurfaceHandle.surface(from: userdata), surface.closer == nil, let content, len > 0
        else { return }
        for i in 0..<len {
            let item = content[i]
            guard let mime = item.mime, String(cString: mime) == plainTextMime, let data = item.data
            else { continue }
            let text = String(decoding: UnsafeRawBufferPointer(start: data, count: item.len), as: UTF8.self)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            return
        }
    }

    // Only child exit reaches this, and the chrome already closes the pane then. Registered to silence libghostty.
    private static func closeSurface(_ userdata: UnsafeMutableRawPointer?, _ processAlive: Bool) {}
}
