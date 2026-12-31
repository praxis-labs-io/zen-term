import AppLog
import Foundation
import ServerKit
internal import ZenTermCore

// Best-effort: unknown keys are ignored, bad entries logged and skipped, and nothing throws.
public nonisolated enum WorkspacesParser {
    /// The workspaces in `configFolder`'s `workspaces` file, none when it is missing or unreadable. Blocks on the read.
    public static func load(from configFolder: URL) -> [Workspace] {
        let url = configFolder.appendingPathComponent("workspaces")
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        do {
            return parse(try String(contentsOf: url, encoding: .utf8))
        } catch {
            Log.warning(
                "Workspaces: could not read \(url.path), so no workspaces loaded: \(error)", category: .workspace)
            return []
        }
    }

    // Another machine's file spells `~` for that machine's home, never this Mac's.
    public static func parse(_ text: String, home: URL? = nil) -> [Workspace] {
        var workspaces: [Workspace] = []
        var current: Section?

        func flush() {
            defer { current = nil }
            guard let workspace = current?.build(home: home) else { return }
            workspaces.removeAll { $0.title == workspace.title }
            workspaces.append(workspace)
        }

        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = configLine(line: String(rawLine)).text.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }

            if line.hasPrefix("[") && line.hasSuffix("]") {
                flush()
                let title = String(line.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
                if title.isEmpty {
                    Log.warning(
                        "Workspaces: an empty `[…]` section header — ignored", category: .workspace)
                    continue
                }
                current = Section(title: title)
                continue
            }

            let key: String
            let value: String
            if let equals = line.firstIndex(of: "=") {
                key = line[..<equals].trimmingCharacters(in: .whitespaces)
                let rawValue = String(line[line.index(after: equals)...]).trimmingCharacters(in: .whitespaces)
                value = configUnquoted(value: rawValue)
            } else if line == Section.tabKey {
                key = line
                value = ""
            } else {
                continue
            }
            guard current != nil else {
                Log.warning(
                    "Workspaces: `\(key)` appears before any [section] — ignored", category: .workspace)
                continue
            }
            current?.set(key: key, value: value)
        }
        flush()
        return workspaces
    }

    private struct Section {
        static let tabKey = "tab"

        let title: String
        var path: String?
        var tabs: [Workspace.Tab] = []
        var focus: Workspace.LaunchFocus?
        var env: [(key: String, value: String)] = []
        var carry: [String] = []

        mutating func set(key: String, value: String) {
            if key == Self.tabKey {
                tabs.append(Workspace.Tab(name: value.isEmpty ? nil : value))
                return
            }
            if key != "env", value.isEmpty { return }
            switch key {
            case "path": path = value
            case "main": setInCurrentTab(.main, value)
            case "right": setInCurrentTab(.right, value)
            case "bottom": setInCurrentTab(.bottom, value)
            case "focus": setFocus(value)
            case "env":
                guard let equals = value.firstIndex(of: "=") else {
                    Log.warning(
                        "Workspaces: `\(title)` env entry `\(value)` isn't KEY=VALUE — skipped",
                        category: .workspace)
                    return
                }
                let name = String(value[..<equals]).trimmingCharacters(in: .whitespaces)
                guard !name.isEmpty else {
                    Log.warning(
                        "Workspaces: `\(title)` env entry `\(value)` has an empty key — skipped",
                        category: .workspace)
                    return
                }
                let raw = String(value[value.index(after: equals)...]).trimmingCharacters(in: .whitespaces)
                env.append((name, configUnquoted(value: raw)))
            case "carry":
                let entry = value.hasSuffix("/") ? String(value.dropLast()) : value
                guard !entry.hasPrefix("/"), !entry.hasPrefix("~"),
                    !entry.split(separator: "/").contains("..")
                else {
                    Log.warning(
                        "Workspaces: `\(title)` carry `\(value)` leaves the workspace — skipped",
                        category: .workspace)
                    return
                }
                carry.append(entry)
            default:
                break
            }
        }

        private mutating func setInCurrentTab(_ region: Workspace.Region, _ command: String) {
            if tabs.isEmpty { tabs.append(Workspace.Tab()) }
            let index = tabs.count - 1
            switch region {
            case .main: tabs[index].main = command
            case .right: tabs[index].right = command
            case .bottom: tabs[index].bottom = command
            }
        }

        private mutating func setFocus(_ raw: String) {
            if tabs.isEmpty { tabs.append(Workspace.Tab()) }
            if focus != nil {
                Log.warning(
                    "Workspaces: `\(title)` has more than one `focus` — the last one wins", category: .workspace)
            }
            let region = Workspace.Region(rawValue: raw.lowercased())
            if region == nil {
                Log.warning(
                    "Workspaces: `\(title)` focus `\(raw)` isn't main/right/bottom — using main",
                    category: .workspace)
            }
            focus = Workspace.LaunchFocus(tab: tabs.count - 1, region: region ?? .main)
        }

        func build(home: URL?) -> Workspace? {
            guard let path, !path.isEmpty else {
                Log.warning(
                    "Workspaces: `\(title)` has no `path` — section dropped", category: .workspace)
                return nil
            }
            guard let folder = Self.folder(path, home: home) else {
                Log.warning(
                    "Workspaces: `\(title)` path `\(path)` is neither absolute nor under ~ on its machine: section dropped",
                    category: .workspace)
                return nil
            }
            var envMap: [String: String] = [:]
            for entry in env { envMap[entry.key] = entry.value }
            return Workspace(title: title, path: folder, tabs: tabs, focus: focus ?? .start, env: envMap, carry: carry)
        }

        // Another machine's `~user` and relative paths resolve there, never against this Mac's accounts or folder.
        private static func folder(_ path: String, home: URL?) -> URL? {
            guard let home else {
                return URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
            }
            if path == "~" || path.hasPrefix("~/") {
                return URL(fileURLWithPath: home.path + path.dropFirst(), isDirectory: true)
            }
            return path.hasPrefix("/") ? URL(fileURLWithPath: path, isDirectory: true) : nil
        }
    }

}
