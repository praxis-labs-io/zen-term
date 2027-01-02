import Foundation

struct HookRegistration {
    struct Hook: Equatable {
        let event: String
        let script: URL
        let timeout: Int
    }

    private var document: JSONDocument
    let url: URL
    let hooks: [Hook]

    static func read(at url: URL, hooks: [Hook]) throws(AgentSetupError) -> HookRegistration {
        let empty = HookRegistration(document: JSONDocument(), url: url, hooks: hooks)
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
        let settings = HookRegistration(document: document, url: url, hooks: hooks)
        try settings.checkShape(at: url)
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

    func isRegistered(skipping skipped: Set<String> = []) -> Bool {
        var copy = self
        return hooks.filter { !skipped.contains($0.event) }.allSatisfy { !copy.register($0) }
    }

    func hasOwnEntry() -> Bool {
        hooks.contains(where: hasOwnEntry)
    }

    func hasOwnEntry(_ hook: Hook) -> Bool {
        groups(of: hook.event).contains {
            (($0 as? [String: Any])?["hooks"] as? [Any])?.contains { isOwn($0, hook) } == true
        }
    }

    // The events whose entry was added or updated, in `hooks` order.
    mutating func register() -> [(event: String, added: Bool)] {
        hooks.compactMap { hook in
            let added = !hasOwnEntry(hook)
            return register(hook) ? (hook.event, added) : nil
        }
    }

    private mutating func register(_ hook: Hook) -> Bool {
        let before = document.data
        let path = Self.path(of: hook.event)
        let entry = JSONDocument.Value.object([
            ("type", .string("command")), ("command", .string(Self.command(for: hook.script))),
            ("timeout", .int(hook.timeout)),
        ])
        let own = JSONDocument.Value.object([("hooks", .array([entry]))])
        let groups = groups(of: hook.event)
        let replaced = groups.firstIndex { group in
            guard let entries = (group as? [String: Any])?["hooks"] as? [Any], !entries.isEmpty else { return false }
            return entries.allSatisfy { isOwn($0, hook) }
        }
        for index in groups.indices.reversed() {
            if index == replaced {
                document.set(own, at: path + [.index(index)])
            } else {
                removeOwnHooks(hook, fromGroup: groups[index], at: index)
            }
        }
        if replaced == nil {
            if root["hooks"] == nil {
                document.set(.object([(hook.event, .array([own]))]), at: [.key("hooks")])
            } else if (root["hooks"] as? [String: Any])?[hook.event] == nil {
                document.set(.array([own]), at: path)
            } else {
                document.append(own, at: path)
            }
        }
        return document.data != before
    }

    // The events whose entry was removed, in `hooks` order.
    mutating func unregister() -> [String] {
        hooks.compactMap { hook in unregister(hook) ? hook.event : nil }
    }

    private mutating func unregister(_ hook: Hook) -> Bool {
        let before = document.data
        let groups = groups(of: hook.event)
        for index in groups.indices.reversed() {
            removeOwnHooks(hook, fromGroup: groups[index], at: index)
        }
        guard document.data != before else { return false }
        if self.groups(of: hook.event).isEmpty { document.remove(at: Self.path(of: hook.event)) }
        if (root["hooks"] as? [String: Any])?.isEmpty == true { document.remove(at: [.key("hooks")]) }
        return true
    }

    private mutating func removeOwnHooks(_ hook: Hook, fromGroup group: Any, at index: Int) {
        guard let entries = (group as? [String: Any])?["hooks"] as? [Any] else { return }
        let own = entries.indices.filter { isOwn(entries[$0], hook) }
        let path = Self.path(of: hook.event) + [.index(index)]
        if own.isEmpty { return }
        if own.count == entries.count {
            document.remove(at: path)
        } else {
            for entry in own.reversed() {
                document.remove(at: path + [.key("hooks"), .index(entry)])
            }
        }
    }

    private func isOwn(_ entry: Any, _ hook: Hook) -> Bool {
        guard let command = (entry as? [String: Any])?["command"] as? String else { return false }
        return command.contains("/\(hook.script.lastPathComponent)")
    }

    static func command(for script: URL) -> String {
        "bash '\(script.path.replacingOccurrences(of: "'", with: "'\\''"))'"
    }

    private static func path(of event: String) -> [JSONDocument.Step] { [.key("hooks"), .key(event)] }

    private var root: [String: Any] {
        (try? JSONSerialization.jsonObject(with: document.data)) as? [String: Any] ?? [:]
    }

    private func groups(of event: String) -> [Any] {
        (root["hooks"] as? [String: Any])?[event] as? [Any] ?? []
    }

    private func checkShape(at url: URL) throws(AgentSetupError) {
        var keys: [(String, [JSONDocument.Step])] = [("hooks", [])]
        if let events = root["hooks"] {
            guard let events = events as? [String: Any] else {
                throw .malformed(url, "has a \"hooks\" that isn't an object")
            }
            for event in hooks.map(\.event) {
                guard let groups = events[event] else { continue }
                guard let list = groups as? [Any] else {
                    throw .malformed(url, "has a \"hooks.\(event)\" that isn't a list")
                }
                keys.append((event, [.key("hooks")]))
                keys += list.indices.map { ("hooks", Self.path(of: event) + [.index($0)]) }
            }
        }
        if let repeated = document.repeatedKey(among: keys) {
            throw .malformed(url, "has more than one \"\(repeated)\" key in one object")
        }
    }
}
