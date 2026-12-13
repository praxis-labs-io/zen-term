import Foundation

public struct AgentSetup: Sendable {
    private struct OwnedCopy {
        let url: URL
        let contents: Data
        let label: String
        let pruneParent: Bool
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
                url: roots.resolved.appendingPathComponent(file.path), contents: data, label: file.label,
                pruneParent: file.pruneParent)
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
            if isSymbolicLink(configuredRoot) || destinations.contains(where: followsSymbolicLink) { return .edited }
        }
        let registration = try agent.readRegistration(in: configRoot)
        let installed = try installedCopies()
        let protectEdits = !agent.permitsReplacingEdits
        let recognized = zip(installed, copies).map(recognizes)
        if protectEdits, try isFromNewerBuild(installed) { return .newer }
        if registration?.hasOwnEntry() != true {
            if installed.allSatisfy({ $0 == nil }) { return .notInstalled }
            if protectEdits, !recognized.contains(true) { return forStartup ? .edited : .notInstalled }
        }
        if forStartup, try installedLegacySkill(registration: registration) != nil { return .outdated }
        guard installed.allSatisfy({ $0 != nil }), registration?.isRegistered() != false else { return .edited }
        if installed == files.contents.map(Optional.some) { return .current }
        if !protectEdits, try isFromNewerBuild(installed) { return .newer }
        return recognized.allSatisfy { $0 } ? .outdated : .edited
    }

    private func followsSymbolicLink(_ url: URL) -> Bool {
        var location = url
        let rootDepth = configRoot.pathComponents.count
        while location.pathComponents.count > rootDepth {
            if isSymbolicLink(location) { return true }
            location.deleteLastPathComponent()
        }
        return false
    }

    private func isSymbolicLink(_ url: URL) -> Bool {
        (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) != nil
    }

    public func install(preservingLegacySkill: Bool = false) throws(AgentSetupError) -> [String] {
        let registration = try agent.readRegistration(in: configRoot)
        let legacy = try preservingLegacySkill ? nil : installedLegacySkill(registration: registration)
        if !agent.permitsReplacingEdits { try checkProtectedCopies() }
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
        if let build = files.build {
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
        let removable: [OwnedCopy]
        if agent.permitsReplacingEdits {
            removable = copies
        } else {
            let installed = try installedCopies()
            if try installedBuild(for: installed) != nil {
                removable = copies
            } else {
                removable = zip(installed, copies).filter(recognizes).map(\.1)
            }
        }
        var changes: [String] = []
        if var hook = registration, hook.unregister() {
            try hook.write()
            changes.append("Removed the SessionStart entry from \(hook.url.path)")
        }
        for copy in removable where try delete(copy.url) {
            if copy.pruneParent { _ = rmdir(copy.url.deletingLastPathComponent().path) }
            changes.append("Removed \(copy.label) from \(copy.url.path)")
        }
        if let legacy, try delete(legacy) {
            _ = rmdir(legacy.deletingLastPathComponent().path)
            changes.append("Removed the zen skill from \(legacy.path)")
        }
        _ = try delete(stampURL)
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

    private func checkProtectedCopies() throws(AgentSetupError) {
        let installed = try installedCopies()
        if try isFromNewerBuild(installed) {
            throw AgentSetupError(
                message: "A newer ZenTerm installed this \(agent.displayName) integration. Run setup with that version."
            )
        }
        for (data, copy) in zip(installed, copies) where data != nil && !recognizes(data, copy) {
            throw AgentSetupError(
                message: "Setup found a local edit at \(copy.url.path). Move it aside, then rerun setup.")
        }
    }

    private func recognizes(_ installed: Data?, _ copy: OwnedCopy) -> Bool {
        guard let installed else { return false }
        return installed == copy.contents || files.isShipped(installed)
    }

    private func installedCopies() throws(AgentSetupError) -> [Data?] {
        try copies.map { (copy) throws(AgentSetupError) in try contents(of: copy.url) }
    }

    private func isFromNewerBuild(_ installed: [Data?]) throws(AgentSetupError) -> Bool {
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
