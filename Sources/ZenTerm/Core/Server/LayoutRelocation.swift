import Foundation
import LayoutKit

// The open tabs and panes an incoming layout lists in another container, planned before any window changes.
nonisolated struct LayoutRelocation: Equatable {
    struct Place: Hashable {
        let workspace: UUID
        let tab: UUID
    }

    enum Pane: Hashable {
        case terminal(String)
        case page(Int, agentID: String?)

        init?(_ stored: LayoutDocument.Terminal) {
            if let address = stored.terminal {
                self = .terminal(address)
            } else if let page = stored.page, let token = page.token {
                self = .page(token, agentID: page.agentID)
            } else {
                return nil
            }
        }
    }

    struct TabMove: Equatable {
        let tab: Place
        let to: UUID
        let crossesWindows: Bool
    }

    struct PaneMove: Equatable {
        let pane: Pane
        let from: Place
        let crossesWindows: Bool
    }

    private enum Slot { case tree, float }

    private struct Listing: Equatable {
        let place: Place
        let slot: Slot
    }

    private(set) var tabs: [TabMove] = []
    private(set) var panes: [PaneMove] = []

    // `windows` holds what each window shows, and the window at `opening` takes each workspace that none has open.
    init(from windows: [[LayoutDocument.Workspace]], to layouts: [LayoutDocument.Workspace], opening: Int?) {
        let open = windows.flatMap { $0 }
        let windowByWorkspace = Dictionary(
            windows.enumerated().flatMap { index, shown in shown.map { ($0.key, index) } }
        ) { first, _ in first }
        let crosses = { (from: UUID, to: UUID) in windowByWorkspace[from] != (windowByWorkspace[to] ?? opening) }
        let shown = Set(open.flatMap(Self.places))
        let listed = layouts.flatMap(Self.places)
        let isListed = Set(listed).contains

        var home: [Place: Place] = [:]
        var movedKeys: Set<UUID> = []
        for place in open.flatMap(Self.places) {
            if isListed(place) {
                home[place] = place
            } else if !movedKeys.contains(place.tab),
                let target = listed.first(where: { $0.tab == place.tab && !shown.contains($0) })
            {
                movedKeys.insert(place.tab)
                home[place] = target
                tabs.append(
                    TabMove(
                        tab: place, to: target.workspace,
                        crossesWindows: crosses(place.workspace, target.workspace)))
            }
        }

        let listings = Self.listings(in: layouts)
        let shownPanes = open.flatMap { workspace in
            workspace.tabs.flatMap { tab in
                Self.panes(of: tab).map { ($0.pane, Listing(place: Place(workspace, tab), slot: $0.slot)) }
            }
        }
        // A tab's tree wins over its drawers and floats, as a merge holds a terminal they share.
        var settled = Set(
            shownPanes.filter { pane, at in
                guard let home = home[at.place], let listed = listings[pane] else { return false }
                let inTree = listed.contains(Listing(place: home, slot: .tree))
                return at.slot == .tree ? inTree : !inTree && listed.contains(Listing(place: home, slot: .float))
            }.map(\.0))
        let repeated = Self.repeated(in: layouts)
        for (pane, at) in shownPanes {
            guard let listed = listings[pane], let first = listed.first, !settled.contains(pane) else { continue }
            let inOwnTree = home[at.place].map { listed.contains(Listing(place: $0, slot: .tree)) } ?? false
            guard inOwnTree || !repeated(pane) else { continue }
            settled.insert(pane)
            let target = listed.first { $0.place == home[at.place] }?.place ?? first.place
            panes.append(
                PaneMove(
                    pane: pane, from: at.place, crossesWindows: crosses(at.place.workspace, target.workspace)))
        }
    }

    private static func places(_ workspace: LayoutDocument.Workspace) -> [Place] {
        workspace.tabs.map { Place(workspace, $0) }
    }

    private static func panes(of tab: LayoutDocument.Tab) -> [(pane: Pane, slot: Slot)] {
        tab.panes.terminals.compactMap { Pane($0).map { ($0, .tree) } }
            + tab.floats.compactMap { Pane($0.pane).map { ($0, .float) } }
    }

    private static func listings(in layouts: [LayoutDocument.Workspace]) -> [Pane: [Listing]] {
        var listings: [Pane: [Listing]] = [:]
        for workspace in layouts {
            for tab in workspace.tabs {
                for (pane, slot) in panes(of: tab) {
                    listings[pane, default: []].append(Listing(place: Place(workspace, tab), slot: slot))
                }
            }
        }
        return listings
    }

    // A terminal a drawer lists too has no one new place. Each Mac mints page tokens, so one token listed twice can name
    // two pages.
    private static func repeated(in layouts: [LayoutDocument.Workspace]) -> (Pane) -> Bool {
        let tabs = layouts.flatMap(\.tabs)
        let drawers = Set(tabs.flatMap { [$0.drawers.bottom, $0.drawers.right] }.compactMap(\.?.terminal))
        let pages = tabs.flatMap(\.terminals).compactMap(\.page?.token).reduce(into: [Int: Int]()) {
            $0[$1, default: 0] += 1
        }
        return { pane in
            switch pane {
            case .terminal(let address): drawers.contains(address)
            case .page(let token, _): pages[token] != 1
            }
        }
    }
}

extension LayoutRelocation.Place {
    nonisolated init(_ workspace: LayoutDocument.Workspace, _ tab: LayoutDocument.Tab) {
        self.init(workspace: workspace.key, tab: tab.key)
    }
}
