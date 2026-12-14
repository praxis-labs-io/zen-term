import Foundation

struct HookRegistration {
    enum Matching { case filename, resolvedPath }

    private var root: [String: Any]
    let url: URL
    let script: URL
    let matching: Matching

    static func read(at url: URL, script: URL, matching: Matching) throws(AgentSetupError) -> HookRegistration {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch CocoaError.fileReadNoSuchFile {
            return HookRegistration(root: [:], url: url, script: script, matching: matching)
        } catch {
            throw .unreadable(url, error)
        }
        if String(decoding: data, as: UTF8.self).allSatisfy(\.isWhitespace) {
            return HookRegistration(root: [:], url: url, script: script, matching: matching)
        }
        guard let object = try? JSONSerialization.jsonObject(with: data), let root = object as? [String: Any] else {
            throw .malformed(url, "isn't a JSON object")
        }
        let settings = HookRegistration(root: root, url: url, script: script, matching: matching)
        _ = try settings.sessionStart(at: url)
        return settings
    }

    func write() throws(AgentSetupError) {
        let target = url.resolvingSymlinksInPath()
        do {
            var data = try JSONSerialization.data(
                withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            data.append(0x0A)
            try FileManager.default.createDirectory(
                at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: target, options: .atomic)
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
        let command = Self.command(for: script)
        let own: [String: Any] = ["hooks": [["type": "command", "command": command, "timeout": Self.timeout]]]
        var placed = false
        var groups: [Any] = []
        for group in sessionStartGroups {
            guard var fields = group as? [String: Any], let hooks = fields["hooks"] as? [Any] else {
                groups.append(group)
                continue
            }
            let kept = hooks.filter { !isOwn($0) }
            if kept.count == hooks.count {
                groups.append(group)
            } else if kept.isEmpty {
                if !placed { groups.append(own) }
                placed = true
            } else {
                fields["hooks"] = kept
                groups.append(fields)
            }
        }
        if !placed { groups.append(own) }
        return replaceSessionStart(with: groups)
    }

    mutating func unregister() -> Bool {
        var groups: [Any] = []
        for group in sessionStartGroups {
            guard var fields = group as? [String: Any], let hooks = fields["hooks"] as? [Any] else {
                groups.append(group)
                continue
            }
            let kept = hooks.filter { !isOwn($0) }
            if kept.count == hooks.count {
                groups.append(group)
            } else if !kept.isEmpty {
                fields["hooks"] = kept
                groups.append(fields)
            }
        }
        return replaceSessionStart(with: groups)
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

    private mutating func replaceSessionStart(with groups: [Any]) -> Bool {
        guard !NSArray(array: sessionStartGroups).isEqual(to: groups) else { return false }
        var hooks = root["hooks"] as? [String: Any] ?? [:]
        hooks["SessionStart"] = groups.isEmpty ? nil : groups
        root["hooks"] = hooks.isEmpty ? nil : hooks
        return true
    }
}
