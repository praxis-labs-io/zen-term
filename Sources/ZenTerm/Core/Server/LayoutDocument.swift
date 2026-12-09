import AppLog
import Foundation

// The open workspaces as zen-server's `zenterm` document holds them, in the shape of the tab list and pane tree.
nonisolated struct LayoutDocument: Codable, Equatable, Sendable {
    static let name = "zenterm"
    static let currentSchema = 2

    struct Workspace: Codable, Equatable, Sendable {
        let key: UUID
        let folder: String
        let configured: Bool
        let name: String?
        let pinnedName: String?
        let worktree: Worktree?
        var tabs: [Tab]
    }

    struct Worktree: Codable, Equatable, Sendable {
        let parentTitle: String
        let parentFolder: String
        let name: String
    }

    struct Tab: Codable, Equatable, Sendable {
        var key: UUID
        let name: String?
        var panes: Pane
        var drawers: Drawers
        var floats: [Float]
        var recipe: Recipe?

        var terminals: [Terminal] {
            panes.terminals + [drawers.bottom, drawers.right].compactMap { $0 } + floats.map(\.pane)
        }

        func mapTerminals(_ transform: (Terminal) -> Terminal) -> Tab {
            var tab = self
            tab.panes = panes.mapTerminals(transform)
            tab.drawers.bottom = drawers.bottom.map(transform)
            tab.drawers.right = drawers.right.map(transform)
            tab.floats = floats.map { float in
                var float = float
                float.pane = transform(float.pane)
                return float
            }
            return tab
        }
    }

    // The configured tab a tab was built from, and the pane, in tree order, its main command runs in.
    struct Recipe: Codable, Equatable, Sendable {
        let tab: Int
        let mainPane: Int?
    }

    struct Drawers: Codable, Equatable, Sendable {
        var bottom: Terminal?
        var right: Terminal?
    }

    struct Float: Codable, Equatable, Sendable {
        var pane: Terminal
    }

    struct Terminal: Codable, Equatable, Sendable {
        let cwd: String?
        var terminal: String?
        // The pane's `$ZEN_PANE` token, never stored: a restore takes it from the terminal's `zen.pane` label.
        var pane: Int?
        var record: Record?

        private enum CodingKeys: String, CodingKey { case cwd, terminal, record }

        init(cwd: String?, terminal: String? = nil, pane: Int? = nil, record: PaneRecord? = nil) {
            self.cwd = cwd
            self.terminal = terminal
            self.pane = pane
            self.record = record.flatMap(Record.init)
        }
    }

    // A pane's name, parent and outlive-parent as an older app wrote them, before they moved to its terminal's labels.
    // Kept until the terminal is seen carrying them, so a Mac that stops first loses nothing.
    struct Record: Codable, Equatable, Sendable {
        let name: String?
        let parent: Int?
        let outlivesParent: Bool

        init?(_ record: PaneRecord) {
            guard record.labelsPending, record.name != nil || record.parent != nil else { return nil }
            name = record.name
            parent = record.parent
            outlivesParent = record.outlivesParent
        }

        func apply(to record: inout PaneRecord) {
            record.name = name
            record.parent = parent
            record.outlivesParent = outlivesParent
            record.labelsPending = true
        }

        var labels: [String: String] {
            var record = PaneRecord()
            apply(to: &record)
            return record.serverLabels
        }
    }

    enum Axis: String, Codable, Sendable {
        case vertical, horizontal
    }

    nonisolated indirect enum Pane: Equatable, Sendable {
        case leaf(Terminal)
        case split(axis: Axis, ratio: Double, a: Pane, b: Pane)
    }

    enum Unreadable: Error, Equatable {
        case schema(Int?)
        case newer(Int)
        case damaged(String)
    }

    enum Read: Equatable {
        case document(LayoutDocument)
        // Written by a newer app, so this one never writes over it.
        case newer(schema: Int)
        case unreadable
    }

    let schema: Int
    let workspaces: [Workspace]
    // The server store's id its terminal addresses belong to. A store made anew starts its addresses over.
    let core: String?

    init(workspaces: [Workspace], core: String? = nil) {
        schema = Self.currentSchema
        self.workspaces = workspaces
        self.core = core
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try encoder.encode(self)
    }

    static func decode(_ data: Data) throws -> LayoutDocument {
        struct Header: Decodable { let schema: Int? }
        let header: Header
        do {
            header = try JSONDecoder().decode(Header.self, from: data)
        } catch {
            throw Unreadable.damaged(String(describing: error))
        }
        let current: Data
        switch header.schema {
        case currentSchema?: current = data
        case 1?: current = try migratingSchemaOne(data)
        case let schema? where schema > currentSchema: throw Unreadable.newer(schema)
        default: throw Unreadable.schema(header.schema)
        }
        let document: LayoutDocument
        do {
            document = try JSONDecoder().decode(LayoutDocument.self, from: current)
        } catch {
            throw Unreadable.damaged(String(describing: error))
        }
        if let problem = document.problem { throw Unreadable.damaged(problem) }
        return document
    }

    static func read(_ data: Data) -> Read {
        do {
            return .document(try decode(data))
        } catch Unreadable.newer(let schema) {
            Log.warning(
                "layout document has schema \(schema), newer than this app's \(currentSchema), so it is never written",
                category: .workspace)
            return .newer(schema: schema)
        } catch Unreadable.schema(let schema) {
            Log.warning(
                "layout document has schema \(schema.map(String.init) ?? "none"), and this app reads \(currentSchema)",
                category: .workspace)
        } catch {
            Log.warning("layout document is damaged: \(error)", category: .workspace)
        }
        return .unreadable
    }

    // Schema 1 held SSH host workspaces, which machines replace, and tabs that could lack a key.
    private static func migratingSchemaOne(_ data: Data) throws -> Data {
        guard var root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let workspaces = root["workspaces"] as? [[String: Any]]
        else { throw Unreadable.damaged("schema 1 document has no workspace list") }
        let local = workspaces.filter { $0["host"] == nil || $0["host"] is NSNull }
        if local.count < workspaces.count {
            Log.info(
                "layout migration drops \(workspaces.count - local.count) SSH host workspaces", category: .workspace)
        }
        root["schema"] = currentSchema
        root["workspaces"] = local.map { workspace in
            var workspace = workspace
            workspace["host"] = nil
            guard let tabs = workspace["tabs"] as? [[String: Any]] else { return workspace }
            workspace["tabs"] = tabs.map { tab in
                var tab = tab
                if tab["key"] == nil || tab["key"] is NSNull { tab["key"] = UUID().uuidString }
                return tab
            }
            return workspace
        }
        return try JSONSerialization.data(withJSONObject: root)
    }

    private var problem: String? {
        for workspace in workspaces {
            if workspace.tabs.isEmpty { return "workspace \(workspace.key) has no tabs" }
            if workspace.tabs.contains(where: { !$0.panes.ratiosAreInRange }) {
                return "workspace \(workspace.key) has a split ratio outside 0 to 1"
            }
        }
        let keys = workspaces.map(\.key)
        return Set(keys).count == keys.count ? nil : "two workspaces share a key"
    }
}

nonisolated extension LayoutDocument.Pane: Codable {
    private enum CodingKeys: String, CodingKey { case leaf, split }

    private struct Split: Codable {
        let axis: LayoutDocument.Axis
        let ratio: Double
        let a: LayoutDocument.Pane
        let b: LayoutDocument.Pane
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let terminal = try container.decodeIfPresent(LayoutDocument.Terminal.self, forKey: .leaf) {
            self = .leaf(terminal)
            return
        }
        let split = try container.decode(Split.self, forKey: .split)
        self = .split(axis: split.axis, ratio: split.ratio, a: split.a, b: split.b)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .leaf(let terminal):
            try container.encode(terminal, forKey: .leaf)
        case .split(let axis, let ratio, let a, let b):
            try container.encode(Split(axis: axis, ratio: ratio, a: a, b: b), forKey: .split)
        }
    }

    func mapTerminals(_ transform: (LayoutDocument.Terminal) -> LayoutDocument.Terminal) -> LayoutDocument.Pane {
        switch self {
        case .leaf(let terminal): return .leaf(transform(terminal))
        case .split(let axis, let ratio, let a, let b):
            return .split(axis: axis, ratio: ratio, a: a.mapTerminals(transform), b: b.mapTerminals(transform))
        }
    }

    var terminals: [LayoutDocument.Terminal] {
        switch self {
        case .leaf(let terminal): return [terminal]
        case .split(_, _, let a, let b): return a.terminals + b.terminals
        }
    }

    var ratiosAreInRange: Bool {
        switch self {
        case .leaf: return true
        case .split(_, let ratio, let a, let b):
            return ratio > 0 && ratio < 1 && a.ratiosAreInRange && b.ratiosAreInRange
        }
    }
}
