import AppLog
import Foundation
import ServerKit
import Synchronization
import TerminalKit
import WorktreeKit
import ZenTermCore

enum ConfigLoader {
    #if DEBUG
        /// Not an env var: `ProcessInfo.environment` caches, so a later `setenv` is invisible.
        static var defaultRootOverrideForTesting: URL? {
            get { AppConfig.state.rootOverride }
            set { AppConfig.state.rootOverride = newValue }
        }
    #endif

    static var defaultRoot: URL {
        #if DEBUG
            if let defaultRootOverrideForTesting { return defaultRootOverrideForTesting }
        #endif
        return ConfigFolder.url(
            environment: ProcessInfo.processInfo.environment, home: FileManager.default.homeDirectoryForCurrentUser)
    }

    static func loadAppTheme(configRoot: URL = defaultRoot, general: GeneralConfig = .current) -> AppTheme {
        let builtIn = Theme.zenInk

        var terminal = builtIn
        var themeAccent = Theme.zenInkAccent
        if let themeURL = activeThemeURL(configRoot: configRoot, themeName: general.themeName) {
            do {
                let text = try String(contentsOf: themeURL, encoding: .utf8)
                terminal = GhosttyThemeParser.parse(
                    text, fontName: builtIn.fontName, fontSize: builtIn.fontSize, fallback: builtIn)
                themeAccent = GhosttyThemeParser.accentSlot(in: text) ?? .themeDefault
            } catch {
                Log.warning(
                    "ConfigLoader: could not read \(themeURL.path): \(error) — using built-in theme",
                    category: .config)
            }
        }

        terminal.fontName = general.fontName
        terminal.fontSize = general.fontSize

        return AppTheme(terminal: terminal, accent: general.accentColor, themeAccent: themeAccent)
    }

    nonisolated static func activeThemeURL(configRoot: URL, themeName: String?) -> URL? {
        if let name = themeName {
            if let url = namedThemeURL(configRoot: configRoot, name: name) { return url }
            Log.warning(
                "ConfigLoader: theme `\(name)` not found in user themes/ or the bundled catalog — using built-in theme",
                category: .config)
            return nil
        }
        let legacy = configRoot.appendingPathComponent("theme")
        if FileManager.default.fileExists(atPath: legacy.path) { return legacy }
        return namedThemeURL(configRoot: configRoot, name: ThemeCatalog.defaultThemeName)
    }

    private nonisolated static func namedThemeURL(configRoot: URL, name: String) -> URL? {
        let userURL = configRoot.appendingPathComponent("themes").appendingPathComponent(name)
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: userURL.path, isDirectory: &isDir), !isDir.boolValue {
            return userURL
        }
        return ThemeCatalog.bundledURL(for: name)
    }

    // Never `nonisolated`: keymap assembly calls TIS, which kills the process off-main with no crash report.
    static func loadConfig(configRoot: URL = defaultRoot) -> LoadedConfig {
        let configURL = ConfigFolder.generalConfig(in: configRoot)
        guard FileManager.default.fileExists(atPath: configURL.path) else {
            return .builtIn
        }
        do {
            let text = try String(contentsOf: configURL, encoding: .utf8)
            var config = LoadedConfig(reading: text)
            config.general.cursorShader =
                CursorTrailTracker.isEnabled ? nil : resolveShader(config.general.cursorShader)
            return config
        } catch {
            Log.warning(
                "ConfigLoader: could not read \(configURL.path): \(error) — using built-in config",
                category: .config)
            return .builtIn
        }
    }

    private static func resolveShader(_ name: String?) -> String? {
        guard let name else { return nil }
        guard let url = ShaderCatalog.bundledURL(for: name) else {
            Log.warning(
                "ConfigLoader: cursor-shader `\(name)` is not a bundled shader — ignored",
                category: .config)
            return nil
        }
        return url.path
    }

    static func loadWorkspaces(configRoot: URL = defaultRoot, completion: @escaping ([Workspace]) -> Void) {
        enqueue(
            preparing: {
                {
                    let workspaces = WorkspacesParser.load(from: configRoot)
                    workspaceWarningQueue.async { warnAboutMissingDirectories(workspaces) }
                    return workspaces
                }
            }, completion: completion)
    }

    static func write<Value: Sendable>(
        configRoot: URL = defaultRoot,
        _ write: @escaping @Sendable (URL) throws -> Value,
        completion: @escaping @MainActor (Result<Value, Error>) -> Void
    ) {
        self.write(configRoot: configRoot, preparing: { write }, completion: completion)
    }

    static func write<Value: Sendable>(
        configRoot: URL = defaultRoot,
        preparing write: @escaping @MainActor () -> @Sendable (URL) throws -> Value,
        completion: @escaping @MainActor (Result<Value, Error>) -> Void
    ) {
        enqueue(
            preparing: {
                let operation = write()
                return { Result { try operation(configRoot) } }
            }, completion: completion)
    }

    private static var pendingLoads: [() -> Void] = []
    private static var isLoading = false

    private static func enqueue<Value: Sendable>(
        preparing prepare: @escaping @MainActor () -> @Sendable () -> Value,
        completion: @escaping @MainActor (Value) -> Void
    ) {
        pendingLoads.append {
            let operation = prepare()
            loadQueue.async {
                let value = operation()
                DispatchQueue.main.async {
                    completion(value)
                    isLoading = false
                    startNextLoad()
                }
            }
        }
        startNextLoad()
    }

    private static func startNextLoad() {
        guard !isLoading, !pendingLoads.isEmpty else { return }
        isLoading = true
        pendingLoads.removeFirst()()
    }

    private static let loadQueue = DispatchQueue(label: "com.zenterm.config-load", qos: .userInitiated)

    /// Separate from the load queue so a hung mount's `stat` cannot block the next load.
    nonisolated static let validationQueue = DispatchQueue(
        label: "com.zenterm.config-validate", qos: .utility, attributes: .concurrent)

    nonisolated private static let workspaceWarningQueue = DispatchQueue(
        label: "com.zenterm.workspace-warnings", qos: .utility)

    nonisolated private static let warnedPaths = Mutex<Set<String>>([])

    nonisolated private static func warnAboutMissingDirectories(_ workspaces: [Workspace]) {
        for workspace in workspaces
        where warnedPaths.withLock({ $0.insert(workspace.path.path).inserted })
            && !DirectoryValidation.isDirectory(workspace.path)
        {
            Log.warning(
                "ConfigLoader: workspace `\(workspace.title)` path \(workspace.path.path) isn't a directory",
                category: .workspace)
        }
    }
}
