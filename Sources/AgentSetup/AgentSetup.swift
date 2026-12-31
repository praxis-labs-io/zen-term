import Foundation

public struct AgentSetup: Sendable {
    private struct OwnedCopy {
        let path: String
        let url: URL
        let contents: Data
        let label: String
        let pruneParent: Bool
        let hookEvent: String?
        let stamped: Bool
        let skillMention: String?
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

    private enum RetiredSkill: Equatable {
        case absent, shipped, unrecognized
    }

    private let agent: ManagedAgent
    private let configRoot: URL
    private let copies: [OwnedCopy]
    private let stampURL: URL
    private let retiredSkillURL: URL?
    public let files: BundledAgentFiles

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
                path: file.path, url: root.appendingPathComponent(file.path), contents: data,
                label: file.label, pruneParent: file.pruneParent, hookEvent: file.hook?.event,
                stamped: file.stamped, skillMention: file.skillMention)
        }
        stampURL = root.appendingPathComponent(agent.stampPath)
        retiredSkillURL = agent.retiredSkillPath.map(root.appendingPathComponent)
    }

    public func state() throws(AgentSetupError) -> AgentSetupState {
        try state(forStartup: false)
    }

    // Startup treats unrecognized owned files as edits even when Settings reports that setup owns nothing.
    public func startupState(preservingLinks: Bool = false) throws(AgentSetupError) -> AgentSetupState {
        try state(forStartup: true, preservingLinks: preservingLinks)
    }

    private func state(forStartup: Bool, preservingLinks: Bool = false) throws(AgentSetupError) -> AgentSetupState {
        if preservingLinks {
            let destinations = copies.map(\.url) + [stampURL, agent.registrationURL(in: configRoot)].compactMap { $0 }
            if ([configRoot] + destinations).contains(where: followsSymbolicLink) { return .edited }
        }
        let registration: HookRegistration?
        do {
            registration = try agent.readRegistration(in: configRoot)
        } catch  where preservingLinks && error.isMalformed {
            return .edited
        }
        let installed = try installedCopies()
        let retired = try retiredSkill()
        let plugin = try readPluginStamp()
        let protectEdits = !agent.permitsReplacingEdits
        let added = hooksAddedSince(installed, registration).union(skillsAddedSince(installed))
        let recognized = zip(installed, copies).map { data, copy in
            recognizes(data, copy, plugin: plugin.stamp) || data == nil && added.contains(copy.path)
        }
        if protectEdits, try isFromNewerBuild(installed, plugin: plugin.stamp) { return .newer }
        if registration?.hasOwnEntry() != true {
            if installed.allSatisfy({ $0 == nil }) {
                switch retired {
                case .absent: return forStartup && plugin.edited ? .edited : .notInstalled
                case .unrecognized where try contents(of: stampURL) == nil:
                    return .notInstalled
                case .shipped, .unrecognized: break
                }
            }
            if agent == .agy, plugin.stamp == nil, !recognized.contains(true) {
                return forStartup ? .edited : .notInstalled
            }
        }
        if plugin.edited { return .edited }
        let addedEvents = Set(copies.filter { added.contains($0.path) }.compactMap(\.hookEvent))
        let registrationIsCurrent = registration?.isRegistered(skipping: addedEvents) != false
        let present = zip(installed, copies).allSatisfy { data, copy in data != nil || added.contains(copy.path) }
        guard present, registrationIsCurrent else {
            if preservingLinks, (try? isUnfinished()) == true { return .outdated }
            return .edited
        }
        let matchesBuild = added.isEmpty && installed == files.contents.map(Optional.some)
        if matchesBuild, retired == .absent { return .current }
        if !protectEdits, try isFromNewerBuild(installed) { return .newer }
        if matchesBuild { return retired == .shipped ? .outdated : .conflict }
        let recognizedOldCopies = recognized.allSatisfy { $0 }
        let ownedStampMatches: Bool
        if recognizedOldCopies, retired == .unrecognized {
            ownedStampMatches = try stampMatchesOwnedCopies(installed)
        } else {
            ownedStampMatches = false
        }
        if recognizedOldCopies, retired != .unrecognized || ownedStampMatches { return .outdated }
        return .edited
    }

    // Hooks a build adds go after the files earlier builds owned, so an older install lacks a run of hooks at the end
    // with no entry of their own, beside an entry it added. A script there is shipped or absent.
    private func hooksAddedSince(_ installed: [Data?], _ registration: HookRegistration?) -> Set<String> {
        guard let registration, registration.hasOwnEntry() else { return [] }
        let hooks = Dictionary(registration.hooks.map { ($0.script.path, $0) }) { first, _ in first }
        let scripts = zip(installed, copies).filter { hooks[$1.url.path] != nil }
        let added = scripts.reversed().prefix { data, copy in
            guard let hook = hooks[copy.url.path], !registration.hasOwnEntry(hook) else { return false }
            return data == nil || recognizes(data, copy)
        }
        return Set(added.map(\.1.path))
    }

    // A skill is missing because the install predates it when the zen skill beside it doesn't mention it yet.
    // Otherwise the user removed it.
    private func skillsAddedSince(_ installed: [Data?]) -> Set<String> {
        let skill = zip(installed, copies).first { $1.path == ManagedAgent.skillPath }?.0
        guard let text = skill.map({ String(decoding: $0, as: UTF8.self) }) else { return [] }
        let added = zip(installed, copies).filter { data, copy in
            data == nil && copy.skillMention.map(text.contains) == false
        }
        return Set(added.map(\.1.path))
    }

    private func isUnfinished() throws(AgentSetupError) -> Bool {
        let registration = try agent.readRegistration(in: configRoot)
        let onlyShippedFiles = zip(try installedCopies(), copies).allSatisfy { $0 == nil || recognizes($0, $1) }
        guard onlyShippedFiles, registration?.hasOwnEntry() != true || registration?.isRegistered() == true else {
            return false
        }
        guard try retiredSkill() != .unrecognized else { return false }
        return try contents(of: stampURL) == nil
    }

    private func stampMatchesOwnedCopies(_ installed: [Data?]) throws(AgentSetupError) -> Bool {
        guard let data = stamped(installed), let stamp = try contents(of: stampURL) else { return false }
        let fields = String(decoding: stamp, as: UTF8.self).split(whereSeparator: \.isWhitespace)
        return fields.count == 2 && BundledAgentFiles.version(of: data) == fields[1]
    }

    /// The zen skill where an earlier setup put one, when it has edits, is a link or never shipped. Setup keeps it.
    public func keptSkill() throws(AgentSetupError) -> URL? {
        try retiredSkill() == .unrecognized ? retiredSkillURL : nil
    }

    private func retiredSkill() throws(AgentSetupError) -> RetiredSkill {
        guard let url = retiredSkillURL else { return .absent }
        if isSymbolicLink(url) { return .unrecognized }
        let data: Data
        do {
            guard let contents = try contents(of: url) else { return .absent }
            data = contents
        } catch {
            return .unrecognized
        }
        let folder = url.deletingLastPathComponent()
        if isSymbolicLink(folder) || isSymbolicLink(folder.deletingLastPathComponent()) { return .unrecognized }
        return files.isShipped(data) ? .shipped : .unrecognized
    }

    private func isSymbolicLink(_ url: URL) -> Bool {
        (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) != nil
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

    /// Installs when nothing is set up and returns the state it leaves. Any other setup stays as it is, except that
    /// `resuming`, for a caller whose own attempt threw, finishes one that holds only shipped files and has no stamp.
    public func installIfMissing(resuming: Bool = false) throws(AgentSetupError) -> AgentSetupState {
        let found = try state()
        switch found {
        case .notInstalled: break
        case .edited, .current: guard resuming, try isUnfinished() else { return found }
        case .outdated, .newer, .conflict: return found
        }
        _ = try install()
        return try state()
    }

    public func install(replacingAnyBuild: Bool = false) throws(AgentSetupError) -> [String] {
        let registration = try agent.readRegistration(in: configRoot)
        if !agent.permitsReplacingEdits { try checkProtectedCopies(replacingAnyBuild: replacingAnyBuild) }
        var changes: [String] = []
        for copy in installOrder {
            if let verb = try place(copy.contents, at: copy.url) {
                guard try contents(of: copy.url) == copy.contents else { throw .unverified(copy.url) }
                changes.append("\(verb) \(copy.label) at \(copy.url.path)")
            }
        }
        if var hook = registration {
            let registered = hook.register()
            if !registered.isEmpty { try hook.write() }
            for (event, added) in registered {
                changes.append("\(added ? "Added" : "Updated") the \(event) entry in \(hook.url.path)")
            }
        }
        if agent == .agy {
            let digests = copies.map { BundledAgentFiles.digestEntry(of: $0.contents, at: $0.path) }
            let lines = [PluginStamp.owner, String(files.build ?? 0)] + digests
            _ = try place(Data((lines.joined(separator: "\n") + "\n").utf8), at: stampURL)
        } else if let build = files.build {
            let version = BundledAgentFiles.version(of: copies.filter(\.stamped).map(\.contents))
            _ = try place(Data("\(build) \(version)\n".utf8), at: stampURL)
        }
        if let removed = try deleteRetiredSkill() { changes.append(removed) }
        return changes
    }

    private func deleteRetiredSkill() throws(AgentSetupError) -> String? {
        guard let url = retiredSkillURL, try retiredSkill() == .shipped, try delete(url) else { return nil }
        _ = rmdir(url.deletingLastPathComponent().path)
        return "Removed the zen skill from \(url.path)"
    }

    public func remove() throws(AgentSetupError) -> [String] {
        let registration = try agent.readRegistration(in: configRoot)
        let plugin = try readPluginStamp()
        let removable: [OwnedCopy]
        if agent.permitsReplacingEdits {
            removable = copies
        } else {
            removable = zip(try installedCopies(), copies)
                .filter { recognizes($0, $1, plugin: plugin.stamp) }.map(\.1)
        }
        var changes: [String] = []
        if var hook = registration {
            let removed = hook.unregister()
            if !removed.isEmpty { try hook.write() }
            changes += removed.map { "Removed the \($0) entry from \(hook.url.path)" }
        }
        for copy in removable where try delete(copy.url) {
            if copy.pruneParent, agent != .agy { _ = rmdir(copy.url.deletingLastPathComponent().path) }
            changes.append("Removed \(copy.label) from \(copy.url.path)")
        }
        if let removed = try deleteRetiredSkill() { changes.append(removed) }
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

    private func checkProtectedCopies(replacingAnyBuild: Bool) throws(AgentSetupError) {
        let installed = try installedCopies()
        let plugin = try readPluginStamp()
        if !replacingAnyBuild, try isFromNewerBuild(installed, plugin: plugin.stamp) {
            throw AgentSetupError(
                message: "A newer ZenTerm installed this \(agent.displayName) integration. Run setup with that version."
            )
        }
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

    // An added skill goes in before the zen skill that mentions it, so an install that stops between them doesn't read
    // as one the user removed it from.
    private var installOrder: [OwnedCopy] {
        copies.filter { $0.skillMention != nil } + copies.filter { $0.skillMention == nil }
    }

    private func stamped(_ installed: [Data?]) -> [Data]? {
        let data = zip(installed, copies).filter { $0.1.stamped }.map(\.0)
        return data.allSatisfy { $0 != nil } ? data.compactMap { $0 } : nil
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
        guard let data = stamped(installed), let stamp = try contents(of: stampURL) else { return nil }
        let fields = String(decoding: stamp, as: UTF8.self).split(whereSeparator: \.isWhitespace)
        guard fields.count == 2 else { return nil }
        var layouts = [data]
        if let url = retiredSkillURL, let skill = try? contents(of: url) { layouts.append([skill] + data) }
        guard layouts.contains(where: { BundledAgentFiles.version(of: $0) == fields[1] }) else { return nil }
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
