import AppLog
import Foundation

// The open workspaces as zen-server's `zenterm` document holds them, in the shape of the tab list and pane tree.
struct LayoutDocument: Codable, Equatable, Sendable {
    static let name = "zenterm"
    static let currentSchema = 1

    struct Workspace: Codable, Equatable, Sendable {
        let key: UUID
        let folder: String
        let host: String?
        let configured: Bool
        let name: String?
        let pinnedName: String?
        let worktree: Worktree?
        let tabs: [Tab]
    }

    struct Worktree: Codable, Equatable, Sendable {
        let parentTitle: String
        let parentFolder: String
        let name: String
    }

    struct Tab: Codable, Equatable, Sendable {
        let name: String?
        let panes: Pane
        let drawers: Drawers
        let floats: [Float]
        var recipe: Recipe?
    }

    // The configured tab a tab was built from, and the pane, in tree order, its main command runs in.
    struct Recipe: Codable, Equatable, Sendable {
        let tab: Int
        let mainPane: Int?
    }

    struct Drawers: Codable, Equatable, Sendable {
        let bottom: Terminal?
        let right: Terminal?
    }

    struct Float: Codable, Equatable, Sendable {
        let name: String?
        let pane: Terminal
    }

    struct Terminal: Codable, Equatable, Sendable {
        let cwd: String?
        let terminal: String?
    }

    enum Axis: String, Codable, Sendable {
        case vertical, horizontal
    }

    indirect enum Pane: Equatable, Sendable {
        case leaf(Terminal)
        case split(axis: Axis, ratio: Double, a: Pane, b: Pane)
    }

    enum Unreadable: Error, Equatable {
        case schema(Int?)
        case damaged(String)
    }

    let schema: Int
    let workspaces: [Workspace]

    init(workspaces: [Workspace]) {
        schema = Self.currentSchema
        self.workspaces = workspaces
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
        guard header.schema == currentSchema else { throw Unreadable.schema(header.schema) }
        let document: LayoutDocument
        do {
            document = try JSONDecoder().decode(LayoutDocument.self, from: data)
        } catch {
            throw Unreadable.damaged(String(describing: error))
        }
        if let problem = document.problem { throw Unreadable.damaged(problem) }
        return document
    }

    static func read(_ data: Data) -> LayoutDocument? {
        do {
            return try decode(data)
        } catch Unreadable.schema(let schema) {
            Log.warning(
                "layout document has schema \(schema.map(String.init) ?? "none"), and this app reads \(currentSchema)",
                category: .workspace)
        } catch {
            Log.warning("layout document is damaged: \(error)", category: .workspace)
        }
        return nil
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

extension LayoutDocument.Pane: Codable {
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

    var ratiosAreInRange: Bool {
        switch self {
        case .leaf: return true
        case .split(_, let ratio, let a, let b):
            return ratio > 0 && ratio < 1 && a.ratiosAreInRange && b.ratiosAreInRange
        }
    }
}
