import Foundation

public struct AgentSetup: Sendable {
    private struct OwnedCopy {
        let path: String
        let url: URL
        let contents: Data
        let label: String
        let pruneParent: Bool
    }

    private struct PluginStamp {
        static let owner = "ZenTerm Antigravity"
        let build: Int
        let digests: Set<String>

        init?(_ data: Data) {
            let lines = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline)
            guard lines.count > 2, lines[0] == Self.owner, let build = Int(lines[1]), build >= 0 else { return nil }
            let records = lines.dropFirst(2)
            guard records.allSatisfy({ $0.wholeMatch(of: /[a-f0-9]{64}  \S+/) != nil }) else { return nil }
            self.build = build
            digests = Set(records.map(String.init))
        }
    }

    private let agent: ManagedAgent
    private let configuredRoot: URL
    private let configRoot: URL
    private let legacySkill: URL?
    private let copies: [OwnedCopy]
    private let stampURL: URL
    public let files: BundledAgentFiles

    public init(
        _ agent: ManagedAgent, files: BundledAgentFiles,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) {
        self.agent = agent
        self.files = files
        let roots = agent.configRoots(environment: environment)
        configuredRoot = roots.configured
        configRoot = roots.resolved
        let owned = agent.ownedFiles
        precondition(owned.count == files.contents.count)
        copies = zip(owned, files.contents).map { file, data in
            OwnedCopy(
                path: file.path, url: roots.resolved.appendingPathComponent(file.path), contents: data,
                label: file.label, pruneParent: file.pruneParent)
        }
        stampURL = roots.resolved.appendingPathComponent(agent.stampPath)
        legacySkill = agent.legacySkill(in: environment)
    }

    public func state() throws(AgentSetupError) -> AgentSetupState {
        try state(forStartup: false)
    }

    // Startup treats unrecognized files as edits even when Settings reports that Codex setup owns nothing.
    public func startupState(preservingLinks: Bool = false) throws(AgentSetupError) -> AgentSetupState {
        try state(forStartup: true, preservingLinks: preservingLinks)
    }

    private func state(forStartup: Bool, preservingLinks: Bool = false) throws(AgentSetupError) -> AgentSetupState {
        if preservingLinks {
            let destinations = copies.map(\.url) + [stampURL, agent.registrationURL(in: configRoot)].compactMap { $0 }
            if ([configuredRoot] + destinations).contains(where: followsSymbolicLink) { return .edited }
        }
        let registration: HookRegistration?
        do {
            registration = try agent.readRegistration(in: configRoot)
        } catch  where preservingLinks && error.isMalformed {
            return .edited
        }
        let installed = try installedCopies()
        let plugin = try readPluginStamp()
        let protectEdits = !agent.permitsReplacingEdits
        let recognized = zip(installed, copies).map { recognizes($0, $1, plugin: plugin.stamp) }
        if protectEdits, try isFromNewerBuild(installed, plugin: plugin.stamp) { return .newer }
        if registration?.hasOwnEntry() != true {
            if installed.allSatisfy({ $0 == nil }) { return forStartup && plugin.edited ? .edited : .notInstalled }
            if agent == .codex || agent == .agy && plugin.stamp == nil, !recognized.contains(true) {
                return forStartup ? .edited : .notInstalled
            }
        }
        if plugin.edited { return .edited }
        if forStartup, try installedLegacySkill(registration: registration) != nil { return .outdated }
        let registrationIsCurrent = registration?.isRegistered() != false
        guard installed.allSatisfy({ $0 != nil }), registrationIsCurrent else {
            if preservingLinks,
                registration?.hasOwnEntry() != true || registrationIsCurrent,
                zip(installed, recognized).allSatisfy({ $0.0 == nil || $0.1 }),
                (try? contents(of: stampURL) == nil) == true
            {
                return .outdated
            }
            return .edited
        }
        if installed == files.contents.map(Optional.some) { return .current }
        if !protectEdits, try isFromNewerBuild(installed) { return .newer }
        return recognized.allSatisfy { $0 } ? .outdated : .edited
    }

    private func followsSymbolicLink(_ url: URL) -> Bool {
        var path = ""
        for component in url.path.split(separator: "/") where component != "." {
            path += "/" + component
            if let destination = try? FileManager.default.destinationOfSymbolicLink(atPath: path) {
                #if os(macOS)
                    if Self.macOSAliases[path] != destination { return true }
                #else
                    return true
                #endif
            }
        }
        return false
    }

    #if os(macOS)
        private static let macOSAliases = ["/etc": "private/etc", "/tmp": "private/tmp", "/var": "private/var"]
    #endif

    public func install(
        preservingLegacySkill: Bool = false, replacingAnyBuild: Bool = false
    ) throws(AgentSetupError) -> [String] {
        let registration = try agent.readRegistration(in: configRoot)
        let legacy = try preservingLegacySkill ? nil : installedLegacySkill(registration: registration)
        if !agent.permitsReplacingEdits { try checkProtectedCopies(replacingAnyBuild: replacingAnyBuild) }
        var changes: [String] = []
        for copy in copies {
            if let verb = try place(copy.contents, at: copy.url) {
                changes.append("\(verb) \(copy.label) at \(copy.url.path)")
            }
        }
        if var hook = registration {
            let wasRegistered = hook.hasOwnEntry()
            if hook.register() {
                try hook.write()
                let verb = wasRegistered ? "Updated" : "Added"
                changes.append("\(verb) the SessionStart entry in \(hook.url.path)")
            }
        }
        if agent == .agy {
            let digests = copies.map { BundledAgentFiles.digestEntry(of: $0.contents, at: $0.path) }
            let lines = [PluginStamp.owner, String(files.build ?? 0)] + digests
            _ = try place(Data((lines.joined(separator: "\n") + "\n").utf8), at: stampURL)
        } else if let build = files.build {
            _ = try place(Data("\(build) \(files.version)\n".utf8), at: stampURL)
        }
        if let legacy, try delete(legacy) {
            _ = rmdir(legacy.deletingLastPathComponent().path)
            changes.append("Moved the zen skill from \(legacy.path)")
        }
        return changes
    }

    public func remove() throws(AgentSetupError) -> [String] {
        let registration = try agent.readRegistration(in: configRoot)
        let legacy = try installedLegacySkill(registration: registration)
        let plugin = try readPluginStamp()
        let removable: [OwnedCopy]
        if agent.permitsReplacingEdits {
            removable = copies
        } else {
            let installed = try installedCopies()
            if agent != .agy, try installedBuild(for: installed) != nil {
                removable = copies
            } else {
                removable = zip(installed, copies).filter { recognizes($0, $1, plugin: plugin.stamp) }.map(\.1)
            }
        }
        var changes: [String] = []
        if var hook = registration, hook.unregister() {
            try hook.write()
            changes.append("Removed the SessionStart entry from \(hook.url.path)")
        }
        for copy in removable where try delete(copy.url) {
            if copy.pruneParent, agent != .agy { _ = rmdir(copy.url.deletingLastPathComponent().path) }
            changes.append("Removed \(copy.label) from \(copy.url.path)")
        }
        if let legacy, try delete(legacy) {
            _ = rmdir(legacy.deletingLastPathComponent().path)
            changes.append("Removed the zen skill from \(legacy.path)")
        }
        let removedStamp = plugin.edited ? false : try delete(stampURL)
        if agent == .agy, removedStamp || !changes.isEmpty {
            for copy in copies where copy.pruneParent {
                _ = rmdir(copy.url.deletingLastPathComponent().path)
            }
            _ = rmdir(configRoot.appendingPathComponent("skills").path)
            _ = rmdir(configRoot.path)
        }
        if plugin.edited {
            changes.append("Kept the local file at \(stampURL.path)")
        }
        return changes
    }

    private func installedLegacySkill(registration: HookRegistration?) throws(AgentSetupError) -> URL? {
        guard let legacySkill, registration?.hasOwnEntry() == true,
            try contents(of: copies[0].url) == nil,
            try recognizes(contents(of: copies[1].url), copies[1]),
            try recognizes(contents(of: legacySkill), copies[0])
        else { return nil }
        return legacySkill
    }

    private func checkProtectedCopies(replacingAnyBuild: Bool) throws(AgentSetupError) {
        let installed = try installedCopies()
        let plugin = try readPluginStamp()
        if !replacingAnyBuild, try isFromNewerBuild(installed, plugin: plugin.stamp) {
            throw AgentSetupError(
                message: "A newer ZenTerm installed this \(agent.displayName) integration. Run setup with that version."
            )
        }
        if replacingAnyBuild, agent != .agy, try installedBuild(for: installed) != nil { return }
        let editedCopy = zip(installed, copies).first { data, copy in
            data != nil && !recognizes(data, copy, plugin: plugin.stamp)
        }
        let editedStamp = plugin.edited ? stampURL : nil
        if let url = editedCopy?.1.url ?? editedStamp {
            throw AgentSetupError(message: "Setup found a local edit at \(url.path). Move it aside, then rerun setup.")
        }
    }

    private func recognizes(_ installed: Data?, _ copy: OwnedCopy, plugin: PluginStamp? = nil) -> Bool {
        guard let installed else { return false }
        if installed == copy.contents { return true }
        let entry = BundledAgentFiles.digestEntry(of: installed, at: agent == .agy ? copy.path : nil)
        return files.shippedDigests.contains(entry) || plugin?.digests.contains(entry) == true
    }

    private func installedCopies() throws(AgentSetupError) -> [Data?] {
        try copies.map { (copy) throws(AgentSetupError) in try contents(of: copy.url) }
    }

    private func isFromNewerBuild(_ installed: [Data?], plugin: PluginStamp? = nil) throws(AgentSetupError) -> Bool {
        if agent == .agy {
            let unedited = zip(installed, copies).allSatisfy { $0 == nil || recognizes($0, $1, plugin: plugin) }
            return unedited && (plugin?.build ?? 0) > (files.build ?? 0)
        }
        guard let running = files.build, let installer = try installedBuild(for: installed) else { return false }
        return installer > running
    }

    private func installedBuild(for installed: [Data?]) throws(AgentSetupError) -> Int? {
        let data = installed.compactMap { $0 }
        guard data.count == copies.count, let stamp = try contents(of: stampURL) else { return nil }
        let fields = String(decoding: stamp, as: UTF8.self).split(whereSeparator: \.isWhitespace)
        guard fields.count == 2, fields[1] == BundledAgentFiles.version(of: data) else { return nil }
        return Int(fields[0])
    }

    private func readPluginStamp() throws(AgentSetupError) -> (stamp: PluginStamp?, edited: Bool) {
        guard agent == .agy, let data = try contents(of: stampURL) else { return (nil, false) }
        let stamp = PluginStamp(data)
        return (stamp, stamp == nil)
    }

    private func contents(of url: URL) throws(AgentSetupError) -> Data? {
        do {
            return try Data(contentsOf: url)
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        } catch {
            throw .unreadable(url, error)
        }
    }

    private func place(_ data: Data, at url: URL) throws(AgentSetupError) -> String? {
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

    private func delete(_ url: URL) throws(AgentSetupError) -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        do {
            try FileManager.default.removeItem(at: url)
        } catch {
            throw .unwritable(url, error)
        }
        return true
    }
}
