import AppLog
import Foundation
import TerminalKit

// Puts the server's running terminals that no pane shows into the app's windows, at a relaunch and as they appear.
@MainActor
final class OrphanPlacer {
    private let server: () -> TerminalServer?
    private let adopters: () -> [any OrphanAdopter]
    // Another instance's panes run in this session too, so then only a terminal labeled with this app's tab is taken.
    private let isOnlyInstance: () -> Bool
    private let mayPlaceAppeared: () -> Bool
    // The tab keys of a machine's layout document, nil until that document has loaded.
    private let loadedTabs: (String?) -> Set<UUID>?
    private var isListing = false
    private var listsAgain = false

    var isPlacing: Bool { isListing || listsAgain }

    init(
        server: @escaping () -> TerminalServer?, adopters: @escaping () -> [any OrphanAdopter],
        isOnlyInstance: @escaping () -> Bool, mayPlaceAppeared: @escaping () -> Bool,
        loadedTabs: @escaping (String?) -> Set<UUID>?
    ) {
        self.server = server
        self.adopters = adopters
        self.isOnlyInstance = isOnlyInstance
        self.mayPlaceAppeared = mayPlaceAppeared
        self.loadedTabs = loadedTabs
    }

    // A pane opened while the load ran late holds its token already, and the listing finds its terminal too.
    func place(_ restore: LayoutRestore) {
        let isOnlyInstance = isOnlyInstance()
        placeOrphans(restore.orphans, intoItsTabOnly: !isOnlyInstance)
        adoptScratch(restore.scratchByTab, endingStray: restore.strayScratch, endsUnclaimed: isOnlyInstance)
        let server = server()
        for address in restore.closedWithTab where server?.isShowing(address) == false {
            Log.info("ending terminal \(address), whose tab closed with its last pane", category: .workspace)
            server?.end(address)
        }
    }

    // The server's events say when to look and its list says what runs, so a missed or repeated event costs nothing.
    func placeAppeared() {
        guard let server = server(), mayPlace() else { return }
        guard !isListing else {
            listsAgain = true
            return
        }
        isListing = true
        let folders = Dictionary(adopters().flatMap(\.configuredFolders)) { first, _ in first }
        Task { [weak self] in
            var orphans: [LayoutRestore.Orphan] = []
            do {
                let live = try await server.liveTerminals(onEveryMachine: true)
                orphans = await Self.orphans(among: live, configuredFolders: folders)
            } catch {
                Log.warning("running terminals not listed, so none is placed: \(error)", category: .workspace)
            }
            guard let self else { return }
            self.isListing = false
            if self.mayPlace() { self.placeOrphans(orphans) }
            guard self.listsAgain else { return }
            self.listsAgain = false
            self.placeAppeared()
        }
    }

    private func mayPlace() -> Bool { isOnlyInstance() && mayPlaceAppeared() }

    @concurrent
    private static func orphans(among live: [LiveTerminal], configuredFolders folders: [UUID: URL]) async
        -> [LayoutRestore.Orphan]
    {
        LayoutRestore.orphans(among: live, configuredFolders: folders)
    }

    private func placeOrphans(_ found: [LayoutRestore.Orphan], intoItsTabOnly: Bool = false) {
        let server = server()
        let orphans = found.compactMap { Self.resolved($0, by: server) }.filter(isUnshown)
        guard !orphans.isEmpty else { return }
        Log.info("placing \(orphans.count) running terminals no pane shows", category: .workspace)
        for found in orphans {
            let adopters = adopters()
            let recovered = adopters.first { $0.holdsRecoveredWorkspace } ?? adopters.first
            let reopens = !intoItsTabOnly && Self.waitsForItsTab(found) && isGone(tabOf: found)
            let orphan = reopens ? found.reopeningItsGoneTab() : found
            let tried =
                Self.placements(of: orphan, intoItsTabOnly: intoItsTabOnly) + (reopens ? [.activeWorkspace] : [])
            if tried.contains(where: { placement in adopters.contains { $0.adopt(orphan, into: placement) } }) {
                continue
            }
            if intoItsTabOnly || orphan.machineID != nil || Self.waitsForItsTab(orphan) { continue }
            let placed =
                orphan.terminal.pane == nil
                ? recovered?.adopt(orphan, into: .recoveredWorkspace) == true
                : adopters.first?.adopt(orphan, into: .activeWorkspace) == true
            if !placed { Log.warning("no window to place a running terminal in", category: .workspace) }
        }
    }

    // A split or another machine's new tab is the one `zen.tab` names, so every Mac uses the same tab key. A workspace
    // placement joins the workspace its key names once one Mac has made it.
    static func placements(of orphan: LayoutRestore.Orphan, intoItsTabOnly: Bool) -> [OrphanPlacement] {
        let splits = if case .beside? = orphan.placement, orphan.tab != nil { true } else { false }
        let inItsTab: [OrphanPlacement] = splits ? [.besidePane, .itsTab] : [.itsTab]
        guard !intoItsTabOnly, orphan.machineID == nil || orphan.tab != nil, !waitsForItsTab(orphan) else {
            return inItsTab
        }
        return inItsTab + [.itsWorkspace] + (orphan.placement == .workspace ? [.newWorkspace] : [])
    }

    // Only `tab` makes a tab under its key. A float or split waits for the tab its key names to arrive in a layout, since
    // a tab made here under that key would replace the real one's panes when the document merges.
    private static func waitsForItsTab(_ orphan: LayoutRestore.Orphan) -> Bool {
        guard orphan.tab != nil else { return false }
        switch orphan.placement {
        case .float?, .beside?: return true
        case .tab?, .workspace?, nil: return false
        }
    }

    // Not yet loaded is not gone: that document may still bring the tab.
    private func isGone(tabOf orphan: LayoutRestore.Orphan) -> Bool {
        guard let key = orphan.tab, let loaded = loadedTabs(orphan.machineID) else { return false }
        return !loaded.contains(key)
    }

    // Another machine's terminal is placed only when it asks for a place, and only in that machine's workspaces.
    static func resolved(_ orphan: LayoutRestore.Orphan, by server: TerminalServer?) -> LayoutRestore.Orphan? {
        guard let address = orphan.terminal.terminal else { return nil }
        var resolved = orphan
        if case .beside(let label, let direction)? = orphan.placement {
            resolved.placement = server?.address(labeled: label, besideTerminalAt: address).map {
                .beside($0, direction)
            }
        }
        guard let machine = TerminalServer.machine(of: address) else { return resolved }
        guard orphan.placement != nil, let id = server?.machines.first(where: { $0.name == machine })?.id else {
            return nil
        }
        resolved.machineID = id
        return resolved
    }

    // A pane that holds the token, shows the address or waits to reattach to it has the terminal already. Another
    // machine's token is another Mac's, so only the address tells.
    private func isUnshown(_ orphan: LayoutRestore.Orphan) -> Bool {
        guard let address = orphan.terminal.terminal, !isHeld(address) else { return false }
        guard orphan.machineID == nil else { return true }
        return orphan.terminal.pane.map { !NavRegistry.shared.isLive(token: $0) } ?? true
    }

    private func isHeld(_ address: String) -> Bool {
        let server = server()
        if server?.isShowing(address) == true || server?.isWithheld(address) == true { return true }
        return adopters().contains { $0.awaitsReattach(to: address) }
    }

    // Runs after the orphans, which can open a Scratch's tab. A late listing also finds a Scratch a tab opened meanwhile.
    private func adoptScratch(_ scratch: [UUID: String], endingStray stray: [String], endsUnclaimed: Bool) {
        var ending = stray
        for (tab, address) in scratch where !isHeld(address) {
            if !adopters().contains(where: { $0.adoptScratch(address, forTab: tab) }) { ending.append(address) }
        }
        guard endsUnclaimed else { return }
        let server = server()
        for address in ending where server?.isShowing(address) == false {
            Log.info("ending scratch terminal \(address), which no tab took", category: .workspace)
            server?.end(address)
        }
    }
}
