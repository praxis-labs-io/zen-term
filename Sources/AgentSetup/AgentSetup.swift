import Foundation

public struct AgentSetup: Sendable {
    private struct OwnedCopy {
        let url: URL
        let contents: Data
        let label: String
        let pruneParent: Bool
    }

    private let agent: ManagedAgent
    private let configRoot: URL
    private let legacySkill: URL?
    private let copies: [OwnedCopy]
    private let stampURL: URL
    public let files: BundledAgentFiles

    private var runningBuild: Int? { files.build ?? (agent == .agy ? 0 : nil) }
    private var stampPrefix: String { agent == .agy ? "ZenTerm Antigravity\n" : "" }

    public init(
        _ agent: ManagedAgent, files: BundledAgentFiles,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) {
        self.agent = agent
        self.files = files
        let root = agent.configRoot(environment: environment)
        configRoot = root
        let owned = agent.ownedFiles
        precondition(owned.count == files.contents.count)
        copies = zip(owned, files.contents).map { file, data in
            OwnedCopy(
                url: root.appendingPathComponent(file.path), contents: data, label: file.label,
                pruneParent: file.pruneParent)
        }
        stampURL = root.appendingPathComponent(agent.stampPath)
        legacySkill = agent.legacySkill(in: environment)
    }

    public func state() throws(AgentSetupError) -> AgentSetupState {
        try state(forStartup: false)
    }

    // Startup treats unrecognized files as edits even when Settings reports that Codex setup owns nothing.
    public func startupState() throws(AgentSetupError) -> AgentSetupState {
        try state(forStartup: true)
    }

    private func state(forStartup: Bool) throws(AgentSetupError) -> AgentSetupState {
        let registration = try agent.readRegistration(in: configRoot)
        let installed = try installedCopies()
        let protectEdits = !agent.permitsReplacingEdits
        let recognized = zip(installed, copies).map(recognizes)
        if protectEdits, try isFromNewerBuild(installed) { return .newer }
        if try hasEditedStamp() { return .edited }
        if registration?.hasOwnEntry() != true {
            if installed.allSatisfy({ $0 == nil }) { return .notInstalled }
            if agent == .codex, !recognized.contains(true) { return forStartup ? .edited : .notInstalled }
        }
        if forStartup, try installedLegacySkill(registration: registration) != nil { return .outdated }
        guard installed.allSatisfy({ $0 != nil }), registration?.isRegistered() != false else { return .edited }
        if installed == files.contents.map(Optional.some) { return .current }
        if !protectEdits, try isFromNewerBuild(installed) { return .newer }
        if agent == .agy, try installedBuild(for: installed) != nil { return .outdated }
        return recognized.allSatisfy { $0 } ? .outdated : .edited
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
        if let build = runningBuild {
            _ = try place(Data("\(stampPrefix)\(build) \(files.version)\n".utf8), at: stampURL)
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
        let editedStamp = try hasEditedStamp()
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
        if editedStamp {
            changes.append("Kept the local file at \(stampURL.path)")
        }
        let removedStamp = editedStamp ? false : try delete(stampURL)
        if agent == .agy, removedStamp || !changes.isEmpty {
            _ = rmdir(configRoot.appendingPathComponent("skills").path)
            _ = rmdir(configRoot.path)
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

    private func checkProtectedCopies() throws(AgentSetupError) {
        let installed = try installedCopies()
        if try isFromNewerBuild(installed) {
            throw AgentSetupError(
                message: "A newer ZenTerm installed this \(agent.displayName) integration. Run setup with that version."
            )
        }
        if agent == .agy, try installedBuild(for: installed) != nil { return }
        let editedCopy = zip(installed, copies).first { data, copy in data != nil && !recognizes(data, copy) }
        let editedStamp = try hasEditedStamp() ? stampURL : nil
        if let url = editedCopy?.1.url ?? editedStamp {
            throw AgentSetupError(message: "Setup found a local edit at \(url.path). Move it aside, then rerun setup.")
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
        guard let running = runningBuild, let installer = try installedBuild(for: installed) else { return false }
        return installer > running
    }

    private func installedBuild(for installed: [Data?]) throws(AgentSetupError) -> Int? {
        let data = installed.compactMap { $0 }
        guard data.count == copies.count, let stamp = try stamp(),
            stamp.version == BundledAgentFiles.version(of: data)
        else { return nil }
        return stamp.build
    }

    private func stamp() throws(AgentSetupError) -> (build: Int, version: Substring)? {
        guard let data = try contents(of: stampURL) else { return nil }
        return parseStamp(data)
    }

    private func hasEditedStamp() throws(AgentSetupError) -> Bool {
        guard agent == .agy, let data = try contents(of: stampURL) else { return false }
        return parseStamp(data) == nil
    }

    private func parseStamp(_ data: Data) -> (build: Int, version: Substring)? {
        let text = String(decoding: data, as: UTF8.self)
        guard text.hasPrefix(stampPrefix) else { return nil }
        let fields = text.dropFirst(stampPrefix.count).split(whereSeparator: \.isWhitespace)
        guard fields.count == 2, let build = Int(fields[0]), fields[1].utf8.count == 64,
            fields[1].utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) })
        else { return nil }
        return (build, fields[1])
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
