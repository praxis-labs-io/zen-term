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
    private var isListing = false
    private var listsAgain = false

    var isPlacing: Bool { isListing || listsAgain }

    init(
        server: @escaping () -> TerminalServer?, adopters: @escaping () -> [any OrphanAdopter],
        isOnlyInstance: @escaping () -> Bool, mayPlaceAppeared: @escaping () -> Bool
    ) {
        self.server = server
        self.adopters = adopters
        self.isOnlyInstance = isOnlyInstance
        self.mayPlaceAppeared = mayPlaceAppeared
    }

    // A pane opened while the load ran late holds its token already, and the listing finds its terminal too.
    func place(_ restore: LayoutRestore) {
        let isOnlyInstance = isOnlyInstance()
        placeOrphans(restore.orphans, intoItsTabOnly: !isOnlyInstance)
        adoptScratch(restore.scratchByTab, endingStray: restore.strayScratch, endsUnclaimed: isOnlyInstance)
        let server = server()
        for (address, labels) in restore.relabels { server?.label(address, labels) }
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
                let live = try await server.liveTerminals()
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
        let orphans = found.filter(isUnshown)
        guard !orphans.isEmpty else { return }
        Log.info("placing \(orphans.count) running terminals no pane shows", category: .workspace)
        for orphan in orphans {
            let adopters = adopters()
            let recovered = adopters.first { $0.holdsRecoveredWorkspace } ?? adopters.first
            if adopters.contains(where: { $0.adopt(orphan, into: .itsTab) }) || intoItsTabOnly { continue }
            let placed =
                adopters.contains { $0.adopt(orphan, into: .itsWorkspace) }
                || (orphan.terminal.pane == nil
                    ? recovered?.adopt(orphan, into: .recoveredWorkspace) == true
                    : adopters.first?.adopt(orphan, into: .activeWorkspace) == true)
            if !placed { Log.warning("no window to place a running terminal in", category: .workspace) }
        }
    }

    // A pane that holds the token, shows the address or waits to reattach to it has the terminal already.
    private func isUnshown(_ orphan: LayoutRestore.Orphan) -> Bool {
        guard let address = orphan.terminal.terminal, !isHeld(address) else { return false }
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
