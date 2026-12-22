import PageKit
import TerminalKit

/// Owns the live content per leaf. Retained leaves keep their content across any tree change.
@MainActor
public final class PaneSurfaceRegistry {
    private var contents: [PaneID: PaneContent] = [:]
    private var pageOpenings: [PaneID: PaneContent.Opening] = [:]
    private let makeSurface: () -> TerminalSurface
    private let makePage: (String?) -> PageSurface

    public init(makeSurface: @escaping () -> TerminalSurface, makePage: @escaping (String?) -> PageSurface) {
        self.makeSurface = makeSurface
        self.makePage = makePage
    }

    public func content(for id: PaneID) -> PaneContent? { contents[id] }
    public func surface(for id: PaneID) -> TerminalSurface? { contents[id]?.terminal }
    public func page(for id: PaneID) -> PageSurface? { contents[id]?.page }
    public var ids: Set<PaneID> { Set(contents.keys) }
    public var allSurfaces: [TerminalSurface] { contents.values.compactMap(\.terminal) }

    public func leaf(showing surface: TerminalSurface) -> PaneID? {
        contents.first { $0.value.terminal === surface }?.key
    }

    public func leaf(showing page: PageSurface) -> PaneID? {
        contents.first { $0.value.page === page }?.key
    }

    /// What a leaf with no content yet opens as once `apply` creates it, nil for a leaf that has content.
    public func opening(for id: PaneID) -> PaneContent.Opening? {
        if let opening = pageOpenings[id] { return opening }
        return contents[id] == nil ? .shell : nil
    }

    /// Sets what a leaf with no content yet opens as, until the next `apply`.
    public func open(_ id: PaneID, as opening: PaneContent.Opening) {
        switch opening {
        case .shell: pageOpenings[id] = nil
        case .page: pageOpenings[id] = opening
        }
    }

    /// Takes a leaf's live content out without ending it, for another registry to `adopt`. Nil for a leaf with none.
    public func release(_ id: PaneID) -> PaneContent? {
        pageOpenings[id] = nil
        return contents.removeValue(forKey: id)
    }

    /// Files live content another registry released as leaf `id`'s, so `apply` creates nothing for it.
    public func adopt(_ content: PaneContent, as id: PaneID) {
        pageOpenings[id] = nil
        contents[id] = content
    }

    /// Ends every leaf's content: a terminal closed by `closer`, a page ended.
    public func endAll(by closer: TerminalCloser) {
        for content in contents.values { content.end(by: closer) }
        contents.removeAll()
        pageOpenings.removeAll()
    }

    /// Ends removed leaves' content, closed by `closer`, and returns new content, made from what each created leaf
    /// opens as, for the caller to configure and start. An opening for a leaf the diff does not create is dropped.
    @discardableResult
    public func apply(_ diff: PaneDiff, endingRemovedBy closer: TerminalCloser) -> [(
        id: PaneID, content: PaneContent, opening: PaneContent.Opening
    )] {
        for id in diff.removed { contents.removeValue(forKey: id)?.end(by: closer) }
        var created: [(id: PaneID, content: PaneContent, opening: PaneContent.Opening)] = []
        for id in diff.created {
            let opening = opening(for: id) ?? .shell
            let content: PaneContent =
                switch opening {
                case .shell: .terminal(makeSurface())
                case .page(_, let agentID): .page(makePage(agentID))
                }
            contents[id] = content
            created.append((id, content, opening))
        }
        pageOpenings.removeAll()
        return created
    }
}
