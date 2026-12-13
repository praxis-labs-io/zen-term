import Foundation

public typealias ClaudeSetup = SessionHookSetup

/// Installs, refreshes and removes the zen skill and a JSON SessionStart hook.
public struct SessionHookSetup: Sendable {
    public enum State: Equatable, Sendable {
        case notInstalled
        /// Every part is installed, and each file differs from this build's only as an earlier build shipped it.
        case outdated
        /// A file holds edits no build shipped, a part is missing, or the SessionStart entry is not the one setup
        /// writes, so updating would undo the user's change.
        case edited
        /// A later build installed these files and they are untouched, so this build must not replace them.
        case newer
        case current
    }

    static let hookFileName = "zenterm-context.sh"
    static let stampFileName = "zenterm-context.build"

    static let codexHookFileName = "zenterm-codex-context.sh"

    public let configRoot: URL
    public let files: SessionHookFiles
    public let skillURL: URL
    private let isCodex: Bool

    public init(configRoot: URL, files: SessionHookFiles) {
        self.init(configRoot: configRoot, skillRoot: configRoot, files: files, isCodex: false)
    }

    private init(configRoot: URL, skillRoot: URL, files: SessionHookFiles, isCodex: Bool) {
        self.configRoot = configRoot
        self.files = files
        self.skillURL = skillRoot.appendingPathComponent("skills/zen/SKILL.md")
        self.isCodex = isCodex
    }

    public static func codex(environment: [String: String], files: SessionHookFiles) -> Self {
        let home = environment["HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? NSHomeDirectory()
        let homeURL = URL(fileURLWithPath: home)
        let configRoot =
            environment["CODEX_HOME"].flatMap { folder in
                folder.isEmpty ? nil : URL(fileURLWithPath: (folder as NSString).expandingTildeInPath)
            } ?? homeURL.appendingPathComponent(".codex")
        return Self(
            configRoot: configRoot, skillRoot: homeURL.appendingPathComponent(".agents"),
            files: files, isCodex: true)
    }

    /// The folder Claude Code reads: `$CLAUDE_CONFIG_DIR` when set, else `.claude` in `$HOME`.
    public static func configRoot(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        if let folder = environment["CLAUDE_CONFIG_DIR"], !folder.isEmpty {
            return URL(fileURLWithPath: (folder as NSString).expandingTildeInPath)
        }
        let home = environment["HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? NSHomeDirectory()
        return URL(fileURLWithPath: home).appendingPathComponent(".claude")
    }

    public var hookURL: URL {
        configRoot.appendingPathComponent("hooks/" + (isCodex ? Self.codexHookFileName : Self.hookFileName))
    }
    public var settingsURL: URL { configRoot.appendingPathComponent(isCodex ? "hooks.json" : "settings.json") }
    var stampURL: URL {
        isCodex
            ? hookURL.deletingPathExtension().appendingPathExtension("build")
            : configRoot.appendingPathComponent("hooks/\(Self.stampFileName)")
    }

    var hookCommand: String { "bash '\(hookURL.path.replacingOccurrences(of: "'", with: "'\\''"))'" }

    /// Reads what is installed; throws when settings.json cannot be read or is not the shape Claude Code reads.
    public func state() throws(ClaudeSetupError) -> State {
        let settings = try readSettings()
        let skill = try contents(of: skillURL)
        let hook = try contents(of: hookURL)
        if skill == nil, hook == nil, !settings.hasOwnEntry() { return .notInstalled }
        guard let skill, let hook, settings.isRegistered(command: hookCommand) else { return .edited }
        if skill == files.skill, hook == files.hook { return .current }
        if try isFromNewerBuild(skill: skill, hook: hook) { return .newer }
        let isShipped = [(skill, files.skill), (hook, files.hook)].allSatisfy { $0 == $1 || files.isShipped($0) }
        return isShipped ? .outdated : .edited
    }

    /// Writes what is missing or out of date and returns one line per change, none when it was already current.
    /// Refuses before writing anything when settings.json is malformed.
    public func install() throws(ClaudeSetupError) -> [String] {
        var settings = try readSettings()
        if isCodex { try checkCodexFiles() }
        var changes: [String] = []
        if let verb = try place(files.skill, at: skillURL) {
            changes.append("\(verb) the zen skill at \(skillURL.path)")
        }
        if let verb = try place(files.hook, at: hookURL) {
            changes.append("\(verb) the session hook at \(hookURL.path)")
        }
        let wasRegistered = settings.hasOwnEntry()
        if settings.register(command: hookCommand) {
            try settings.write(to: settingsURL)
            let verb = wasRegistered ? "Updated" : "Added"
            changes.append("\(verb) the SessionStart entry in \(settingsURL.path)")
        }
        if let build = files.build {
            _ = try place(Data("\(build) \(files.version)\n".utf8), at: stampURL)
        }
        return changes
    }

    /// Deletes what setup installed, keeping every other entry, and returns one line per change.
    /// Refuses before deleting anything when settings.json is malformed.
    public func remove() throws(ClaudeSetupError) -> [String] {
        var settings = try readSettings()
        if isCodex { try checkCodexFiles() }
        var changes: [String] = []
        if settings.unregister() {
            try settings.write(to: settingsURL)
            changes.append("Removed the SessionStart entry from \(settingsURL.path)")
        }
        if try delete(skillURL) {
            _ = rmdir(skillURL.deletingLastPathComponent().path)
            changes.append("Removed the zen skill from \(skillURL.path)")
        }
        if try delete(hookURL) {
            changes.append("Removed the session hook from \(hookURL.path)")
        }
        _ = try delete(stampURL)
        return changes
    }

    private func readSettings() throws(ClaudeSetupError) -> ClaudeSettings {
        try ClaudeSettings.read(at: settingsURL, ownedCommand: isCodex ? hookCommand : nil)
    }

    // Codex skills share the user skill directory. Check both paths before writing or deleting either.
    private func checkCodexFiles() throws(ClaudeSetupError) {
        let skill = try contents(of: skillURL)
        let hook = try contents(of: hookURL)
        if let skill, let hook, try isFromNewerBuild(skill: skill, hook: hook) {
            throw ClaudeSetupError(
                message: "A newer ZenTerm installed this Codex integration. Run setup with that version.")
        }
        for (url, existing, shipped) in [(skillURL, skill, files.skill), (hookURL, hook, files.hook)] {
            if let existing, existing != shipped, !files.isShipped(existing) {
                throw ClaudeSetupError(
                    message: "Setup found a local edit at \(url.path). Move it aside, then rerun setup.")
            }
        }
    }

    private func isFromNewerBuild(skill: Data, hook: Data) throws(ClaudeSetupError) -> Bool {
        guard let running = files.build, let stamp = try contents(of: stampURL) else { return false }
        let fields = String(decoding: stamp, as: UTF8.self).split(whereSeparator: \.isWhitespace)
        guard fields.count == 2, let installer = Int(fields[0]) else { return false }
        return installer > running && fields[1] == SessionHookFiles(skill: skill, hook: hook).version
    }

    private func contents(of url: URL) throws(ClaudeSetupError) -> Data? {
        do {
            return try Data(contentsOf: url)
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        } catch {
            throw .unreadable(url, error)
        }
    }

    private func place(_ data: Data, at url: URL) throws(ClaudeSetupError) -> String? {
        let existing = try contents(of: url)
        guard existing != data else { return nil }
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        } catch {
            throw .unwritable(url, error)
        }
        return existing == nil ? "Installed" : "Updated"
    }

    private func delete(_ url: URL) throws(ClaudeSetupError) -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        do {
            try FileManager.default.removeItem(at: url)
        } catch {
            throw .unwritable(url, error)
        }
        return true
    }
}
