import Foundation

// The JSON hook configuration, edited only under `hooks.SessionStart`.
struct ClaudeSettings {
    private(set) var root: [String: Any]
    let codexHook: URL?

    static func read(at url: URL, codexHook: URL? = nil) throws(ClaudeSetupError) -> ClaudeSettings {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch CocoaError.fileReadNoSuchFile {
            return ClaudeSettings(root: [:], codexHook: codexHook)
        } catch {
            throw .unreadable(url, error)
        }
        if String(decoding: data, as: UTF8.self).allSatisfy(\.isWhitespace) {
            return ClaudeSettings(root: [:], codexHook: codexHook)
        }
        guard let object = try? JSONSerialization.jsonObject(with: data), let root = object as? [String: Any] else {
            throw .malformed(url, "isn't a JSON object")
        }
        let settings = ClaudeSettings(root: root, codexHook: codexHook)
        _ = try settings.sessionStart(at: url)
        return settings
    }

    func write(to url: URL) throws(ClaudeSetupError) {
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

    func isRegistered(command: String) -> Bool {
        if codexHook != nil { return hasOwnEntry() }
        var copy = self
        return !copy.register(command: command)
    }

    func hasOwnEntry() -> Bool {
        sessionStartGroups.contains {
            (($0 as? [String: Any])?["hooks"] as? [Any])?.contains(where: isOwn) == true
        }
    }

    mutating func register(command: String) -> Bool {
        if codexHook != nil, hasOwnEntry() { return false }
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

    // Recognized by the script's file name, so an entry wired by hand before `zen setup` is adopted, not duplicated.
    private func isOwn(_ hook: Any) -> Bool {
        guard let command = (hook as? [String: Any])?["command"] as? String else { return false }
        if let codexHook {
            guard command.hasPrefix("bash '"), command.hasSuffix("'") else { return false }
            let path = command.dropFirst(6).dropLast().replacingOccurrences(of: "'\\''", with: "'")
            guard path.hasPrefix("/") else { return false }
            let script = URL(fileURLWithPath: path)
            return command == Self.command(for: script)
                && script.resolvingSymlinksInPath().path == codexHook.resolvingSymlinksInPath().path
        }
        return command.contains("/\(ClaudeSetup.hookFileName)")
    }

    static func command(for script: URL) -> String {
        "bash '\(script.path.replacingOccurrences(of: "'", with: "'\\''"))'"
    }

    private static let timeout = 5

    private var sessionStartGroups: [Any] {
        (root["hooks"] as? [String: Any])?["SessionStart"] as? [Any] ?? []
    }

    private func sessionStart(at url: URL) throws(ClaudeSetupError) -> [Any] {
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
