import AppLog
import ControlProtocol
import Foundation

/// The open workspaces as zen-server's `zenterm` document holds them, in the shape of the tab list and pane tree.
public struct LayoutDocument: Codable, Equatable, Sendable {
    /// The server document's name.
    public static let name = "zenterm"
    /// The schema a layout with a page in Scratch uses. An older app would drop that page on its next write.
    public static let currentSchema = 5
    private static let agentPageSchema = 4
    private static let pageSchema = 3
    /// The schema a document without a page is written in. An app that predates pages reads a page leaf as a
    /// pane with no terminal and writes a new shell over it, so a document holding a page is written newer than it reads.
    public static let pagelessSchema = 2

    /// How many times a writer that lost a versioned write's race rereads and writes again before giving up.
    public static let writeRetries = 5

    /// A workspace, keyed by a UUID every Mac shares.
    public struct Workspace: Codable, Equatable, Sendable {
        public let key: UUID
        public let folder: String
        public let configured: Bool
        public let name: String?
        /// The name someone gave it, which wins over `name`.
        public var pinnedName: String?
        public let worktree: Worktree?
        public var tabs: [Tab]

        public init(
            key: UUID, folder: String, configured: Bool, name: String?, pinnedName: String?, worktree: Worktree?,
            tabs: [Tab]
        ) {
            self.key = key
            self.folder = folder
            self.configured = configured
            self.name = DisplayName.shown(name)
            self.pinnedName = DisplayName.shown(pinnedName)
            self.worktree = worktree
            self.tabs = tabs
        }
    }

    public struct Worktree: Codable, Equatable, Sendable {
        public let parentTitle: String
        public let parentFolder: String
        public let name: String

        public init(parentTitle: String, parentFolder: String, name: String) {
            self.parentTitle = parentTitle
            self.parentFolder = parentFolder
            self.name = name
        }
    }

    /// A tab, keyed by a UUID every Mac shares. `name` is the name someone gave it.
    public struct Tab: Codable, Equatable, Sendable {
        public var key: UUID
        public var name: String?
        public var panes: Pane
        public var drawers: Drawers
        /// What Scratch holds. An app that predates it drops a terminal here, which its `zen.tool` label still finds.
        public var scratch: Terminal?
        public var floats: [Float]
        public var recipe: Recipe?

        public init(
            key: UUID, name: String?, panes: Pane, drawers: Drawers, scratch: Terminal? = nil, floats: [Float],
            recipe: Recipe? = nil
        ) {
            self.key = key
            self.name = DisplayName.shown(name)
            self.panes = panes
            self.drawers = drawers
            self.scratch = scratch
            self.floats = floats
            self.recipe = recipe
        }

        /// Its pane tree's terminals in tree order, then its drawers', Scratch's and its float panes'.
        public var terminals: [Terminal] {
            panes.terminals + [drawers.bottom, drawers.right, scratch].compactMap { $0 } + floats.map(\.pane)
        }

        public func mapTerminals(_ transform: (Terminal) -> Terminal) -> Tab {
            var tab = self
            tab.panes = panes.mapTerminals(transform)
            tab.drawers.bottom = drawers.bottom.map(transform)
            tab.drawers.right = drawers.right.map(transform)
            tab.scratch = scratch.map(transform)
            tab.floats = floats.map { float in
                var float = float
                float.pane = transform(float.pane)
                return float
            }
            return tab
        }
    }

    /// The configured tab a tab was built from, and the pane, in tree order, its main command runs in.
    public struct Recipe: Codable, Equatable, Sendable {
        public let tab: Int
        public let mainPane: Int?

        public init(tab: Int, mainPane: Int?) {
            self.tab = tab
            self.mainPane = mainPane
        }
    }

    public struct Drawers: Codable, Equatable, Sendable {
        public var bottom: Terminal?
        public var right: Terminal?

        public init(bottom: Terminal? = nil, right: Terminal? = nil) {
            self.bottom = bottom
            self.right = right
        }
    }

    public struct Float: Codable, Equatable, Sendable {
        public var pane: Terminal

        public init(pane: Terminal) { self.pane = pane }
    }

    /// One pane: its folder, its server terminal's address or the page it shows, and the pane's `$ZEN_PANE` token,
    /// which is never stored for a terminal.
    public struct Terminal: Codable, Equatable, Sendable {
        public let cwd: String?
        public var terminal: String?
        public var pane: Int?
        public var record: Record?
        public var page: Page?

        private enum CodingKeys: String, CodingKey { case cwd, terminal, record, page }

        public init(cwd: String?, terminal: String? = nil, pane: Int? = nil, record: Record? = nil, page: Page? = nil) {
            self.cwd = cwd
            self.terminal = terminal
            self.pane = pane
            self.record = record
            self.page = page
        }
    }

    /// A page's last URL and its token, which only the document holds, since a page has no terminal to label.
    public struct Page: Codable, Equatable, Sendable {
        public let url: String
        public let token: Int?
        /// WebKit's opaque record of the page's history and scroll, which only the WebKit version that wrote it reads.
        public var sessionState: Data?

        public let servedFolders: [URL: URL]?
        public let agentID: String?
        /// The terminal that opened it, as its server's id and its address there, such as `<server id>/t7`, which names
        /// it alike on every Mac. Nil when no server runs that terminal, or an older app wrote the page.
        public var parent: String?
        /// The last address an agent sent the page to, which every Mac showing the page loads once. `url` alone moves no
        /// other Mac's page, since a person's browsing changes it too.
        public let agentNavigation: AgentNavigation?

        public init(
            url: String, token: Int?, sessionState: Data? = nil, servedFolders: [URL: URL]? = nil,
            agentID: String? = nil, parent: String? = nil, agentNavigation: AgentNavigation? = nil
        ) {
            self.url = url
            self.token = token
            self.sessionState = sessionState
            self.servedFolders = servedFolders
            self.agentID = agentID
            self.parent = parent
            self.agentNavigation = agentNavigation
        }
    }

    /// One navigation an agent made, told from the next by its id.
    public struct AgentNavigation: Codable, Equatable, Sendable {
        public let id: UUID
        public let url: URL

        public init(id: UUID, url: URL) {
            self.id = id
            self.url = url
        }
    }

    /// A pane's name and parent, kept until its terminal carries them as labels, and always for a pane with no server
    /// terminal, whose labels have nowhere to go.
    public struct Record: Codable, Equatable, Sendable {
        public let name: String?
        public let parent: Int?
        public let outlivesParent: Bool

        public init(name: String?, parent: Int?, outlivesParent: Bool) {
            self.name = DisplayName.shown(name)
            self.parent = parent
            self.outlivesParent = outlivesParent
        }
    }

    public enum Axis: String, Codable, Sendable {
        case vertical, horizontal
    }

    public indirect enum Pane: Equatable, Sendable {
        case leaf(Terminal)
        case split(axis: Axis, ratio: Double, a: Pane, b: Pane)
    }

    public enum Unreadable: Error, Equatable {
        case schema(Int?)
        case newer(Int)
        case damaged(String)
    }

    public enum Read: Equatable {
        case document(LayoutDocument)
        /// Written by a newer app, so this one never writes over it.
        case newer(schema: Int)
        case unreadable
    }

    public let workspaces: [Workspace]
    /// The server store's id its terminal addresses belong to. A store made anew starts its addresses over.
    public let core: String?

    public init(workspaces: [Workspace], core: String? = nil) {
        self.workspaces = workspaces
        self.core = core
    }

    public var schema: Int {
        let tabs = workspaces.flatMap(\.tabs)
        if tabs.contains(where: { $0.scratch?.page != nil }) { return Self.currentSchema }
        let pages = tabs.lazy.flatMap(\.terminals).compactMap(\.page)
        if pages.contains(where: { $0.agentID != nil }) { return Self.agentPageSchema }
        return pages.isEmpty ? Self.pagelessSchema : Self.pageSchema
    }

    private enum CodingKeys: String, CodingKey { case schema, workspaces, core }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        workspaces = try container.decode([Workspace].self, forKey: .workspaces).map(Self.namedOnOneLine)
        core = try container.decodeIfPresent(String.self, forKey: .core)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(schema, forKey: .schema)
        try container.encode(workspaces, forKey: .workspaces)
        try container.encodeIfPresent(core, forKey: .core)
    }

    public func encoded() throws -> Data {
        #if canImport(ZenTermCore)
            return try coreEncode()
        #else
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            return try encoder.encode(self)
        #endif
    }

    /// Decodes a stored document, migrating schema 1. Throws `Unreadable` for a newer, unknown or damaged one.
    public static func decode(_ data: Data) throws -> LayoutDocument {
        #if canImport(ZenTermCore)
            return try coreDecode(data)
        #else
            struct Header: Decodable { let schema: Int? }
            let header: Header
            do {
                header = try JSONDecoder().decode(Header.self, from: data)
            } catch {
                throw Unreadable.damaged(String(describing: error))
            }
            let current: Data
            switch header.schema {
            case pagelessSchema?, pageSchema?, agentPageSchema?, currentSchema?: current = data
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
        #endif
    }

    /// `decode`, logging why a document is unreadable.
    public static func read(_ data: Data) -> Read {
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

    #if !canImport(ZenTermCore)
        // Schema 1 held SSH host workspaces, which machines replace, and tabs that could lack a key.
        private static func migratingSchemaOne(_ data: Data) throws -> Data {
            guard var root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                let workspaces = root["workspaces"] as? [[String: Any]]
            else { throw Unreadable.damaged("schema 1 document has no workspace list") }
            let local = workspaces.filter { $0["host"] == nil || $0["host"] is NSNull }
            if local.count < workspaces.count {
                Log.info(
                    "layout migration drops \(workspaces.count - local.count) SSH host workspaces", category: .workspace
                )
            }
            root["schema"] = pagelessSchema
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
    #endif
}

extension LayoutDocument.Pane: Codable {
    private enum CodingKeys: String, CodingKey { case leaf, split }

    private struct Split: Codable {
        let axis: LayoutDocument.Axis
        let ratio: Double
        let a: LayoutDocument.Pane
        let b: LayoutDocument.Pane
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let terminal = try container.decodeIfPresent(LayoutDocument.Terminal.self, forKey: .leaf) {
            self = .leaf(terminal)
            return
        }
        let split = try container.decode(Split.self, forKey: .split)
        self = .split(axis: split.axis, ratio: split.ratio, a: split.a, b: split.b)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .leaf(let terminal):
            try container.encode(terminal, forKey: .leaf)
        case .split(let axis, let ratio, let a, let b):
            try container.encode(Split(axis: axis, ratio: ratio, a: a, b: b), forKey: .split)
        }
    }

    public func mapTerminals(_ transform: (LayoutDocument.Terminal) -> LayoutDocument.Terminal) -> LayoutDocument.Pane {
        switch self {
        case .leaf(let terminal): return .leaf(transform(terminal))
        case .split(let axis, let ratio, let a, let b):
            return .split(axis: axis, ratio: ratio, a: a.mapTerminals(transform), b: b.mapTerminals(transform))
        }
    }

    public static func == (one: Self, other: Self) -> Bool {
        switch (one, other) {
        case (.leaf(let terminal), .leaf(let otherTerminal)): return terminal == otherTerminal
        case (.split(let axis, let ratio, let a, let b), .split(let otherAxis, let otherRatio, let otherA, let otherB)):
            return axis == otherAxis && isSameRatio(ratio, otherRatio) && a == otherA && b == otherB
        default: return false
        }
    }

    /// Whether two ratios place a divider alike. Each server a document passes through can move a ratio by a
    /// floating-point step, which is no resize.
    public static func isSameRatio(_ one: Double, _ other: Double) -> Bool { abs(one - other) < 1e-9 }

    /// Its terminals in tree order.
    public var terminals: [LayoutDocument.Terminal] {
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
