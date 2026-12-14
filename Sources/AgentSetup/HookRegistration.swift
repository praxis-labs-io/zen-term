import Foundation

struct HookRegistration {
    enum Matching { case filename, resolvedPath }

    private var document: JSONDocument
    let url: URL
    let script: URL
    let matching: Matching

    static func read(at url: URL, script: URL, matching: Matching) throws(AgentSetupError) -> HookRegistration {
        let empty = HookRegistration(document: JSONDocument(), url: url, script: script, matching: matching)
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch CocoaError.fileReadNoSuchFile {
            return empty
        } catch {
            throw .unreadable(url, error)
        }
        if String(decoding: data, as: UTF8.self).allSatisfy(\.isWhitespace) {
            return empty
        }
        guard let object = try? JSONSerialization.jsonObject(with: data), object is [String: Any] else {
            throw .malformed(url, "isn't a JSON object")
        }
        guard String(data: data, encoding: .utf8) != nil, !data.contains(0) else {
            throw .malformed(url, "isn't UTF-8")
        }
        let document = JSONDocument(validated: data)
        let settings = HookRegistration(document: document, url: url, script: script, matching: matching)
        let groups = try settings.sessionStart(at: url)
        try settings.checkRepeatedKeys(in: groups.indices, at: url)
        return settings
    }

    func write() throws(AgentSetupError) {
        let target = url.resolvingSymlinksInPath()
        do {
            try FileManager.default.createDirectory(
                at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try document.data.write(to: target, options: .atomic)
        } catch {
            throw .unwritable(target, error)
        }
    }

    func isRegistered() -> Bool {
        if matching == .resolvedPath { return hasOwnEntry() }
        var copy = self
        return !copy.register()
    }

    func hasOwnEntry() -> Bool {
        sessionStartGroups.contains {
            (($0 as? [String: Any])?["hooks"] as? [Any])?.contains(where: isOwn) == true
        }
    }

    mutating func register() -> Bool {
        if matching == .resolvedPath, hasOwnEntry() { return false }
        let before = document.data
        let command = Self.command(for: script)
        let hook = JSONDocument.Value.object([
            ("type", .string("command")), ("command", .string(command)), ("timeout", .int(Self.timeout)),
        ])
        let own = JSONDocument.Value.object([("hooks", .array([hook]))])
        let groups = sessionStartGroups
        let replaced = groups.firstIndex { group in
            guard let hooks = (group as? [String: Any])?["hooks"] as? [Any], !hooks.isEmpty else { return false }
            return hooks.allSatisfy(isOwn)
        }
        for index in groups.indices.reversed() {
            if index == replaced {
                document.set(own, at: Self.sessionStartPath + [.index(index)])
            } else {
                removeOwnHooks(fromGroup: groups[index], at: index)
            }
        }
        if replaced == nil {
            if root["hooks"] == nil {
                document.set(.object([("SessionStart", .array([own]))]), at: [.key("hooks")])
            } else if (root["hooks"] as? [String: Any])?["SessionStart"] == nil {
                document.set(.array([own]), at: Self.sessionStartPath)
            } else {
                document.append(own, at: Self.sessionStartPath)
            }
        }
        return document.data != before
    }

    mutating func unregister() -> Bool {
        let before = document.data
        let groups = sessionStartGroups
        for index in groups.indices.reversed() {
            removeOwnHooks(fromGroup: groups[index], at: index)
        }
        guard document.data != before else { return false }
        if sessionStartGroups.isEmpty { document.remove(at: Self.sessionStartPath) }
        if (root["hooks"] as? [String: Any])?.isEmpty == true { document.remove(at: [.key("hooks")]) }
        return true
    }

    private mutating func removeOwnHooks(fromGroup group: Any, at index: Int) {
        guard let hooks = (group as? [String: Any])?["hooks"] as? [Any] else { return }
        let own = hooks.indices.filter { isOwn(hooks[$0]) }
        let path = Self.sessionStartPath + [.index(index)]
        if own.isEmpty { return }
        if own.count == hooks.count {
            document.remove(at: path)
        } else {
            for hook in own.reversed() {
                document.remove(at: path + [.key("hooks"), .index(hook)])
            }
        }
    }

    private func isOwn(_ hook: Any) -> Bool {
        guard let command = (hook as? [String: Any])?["command"] as? String else { return false }
        if matching == .resolvedPath {
            guard command.hasPrefix("bash '"), command.hasSuffix("'") else { return false }
            let path = command.dropFirst(6).dropLast().replacingOccurrences(of: "'\\''", with: "'")
            guard path.hasPrefix("/") else { return false }
            let commandScript = URL(fileURLWithPath: path)
            return command == Self.command(for: commandScript)
                && commandScript.resolvingSymlinksInPath().path == script.resolvingSymlinksInPath().path
        }
        return command.contains("/\(script.lastPathComponent)")
    }

    static func command(for script: URL) -> String {
        "bash '\(script.path.replacingOccurrences(of: "'", with: "'\\''"))'"
    }

    private static let timeout = 5
    private static let sessionStartPath: [JSONDocument.Step] = [.key("hooks"), .key("SessionStart")]

    private var root: [String: Any] {
        (try? JSONSerialization.jsonObject(with: document.data)) as? [String: Any] ?? [:]
    }

    private var sessionStartGroups: [Any] {
        (root["hooks"] as? [String: Any])?["SessionStart"] as? [Any] ?? []
    }

    private func sessionStart(at url: URL) throws(AgentSetupError) -> [Any] {
        guard let hooks = root["hooks"] else { return [] }
        guard let events = hooks as? [String: Any] else {
            throw .malformed(url, "has a \"hooks\" that isn't an object")
        }
        guard let groups = events["SessionStart"] else { return [] }
        guard let list = groups as? [Any] else {
            throw .malformed(url, "has a \"hooks.SessionStart\" that isn't a list")
        }
        return list
    }

    private func checkRepeatedKeys(in groups: Range<Int>, at url: URL) throws(AgentSetupError) {
        let keys: [(String, [JSONDocument.Step])] =
            [("hooks", []), ("SessionStart", [.key("hooks")])]
            + groups.map { ("hooks", Self.sessionStartPath + [.index($0)]) }
        if let repeated = keys.first(where: { document.repeats($0.0, at: $0.1) }) {
            throw .malformed(url, "has more than one \"\(repeated.0)\" key in one object")
        }
    }
}
