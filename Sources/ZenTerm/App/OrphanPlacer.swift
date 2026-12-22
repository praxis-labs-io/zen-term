import AppLog
import Foundation
import LayoutKit
import ServerKit
import TerminalKit

// Puts the server's running terminals that no pane shows into the app's windows, at a relaunch and as they appear.
@MainActor
final class OrphanPlacer {
    private let server: () -> TerminalServer?
    private let adopters: () -> [any OrphanAdopter]
    // Another instance's panes run in this session too, so then only a terminal labeled with this app's tab is taken.
    private let isOnlyInstance: () -> Bool
    private let mayPlaceAppeared: () -> Bool
    private let settling: (String?) -> LayoutSync.Settling
    private let list: (TerminalServer) async throws -> [LiveTerminal]
    private let core: (TerminalServer) -> String?
    private let clock: MainClock
    private var isListing = false
    private var listsAgain = false
    // Another Mac's write of a new tab is invisible here until it lands, up to `LayoutRecorder.longestWait` later.
    private var firstSeen: [String: Date] = [:]
    private var recheckDue: Date?
    private var cancelRecheck: MainClock.Cancel?
    private var recheckBackoff = LayoutRecorder.settleDelay
    private var wantsRecheck = false
    // Machines whose Scratch and tool floats had their one pass this launch.
    private var toolsPassed: Set<String> = []
    // A machine that runs nothing lists no terminal either, so its pass stops waiting after this many such listings.
    private var emptyListings: [String: Int] = [:]
    private static let emptyListingsBeforePass = 3

    var isPlacing: Bool { isListing || listsAgain }

    init(
        server: @escaping () -> TerminalServer?, adopters: @escaping () -> [any OrphanAdopter],
        isOnlyInstance: @escaping () -> Bool, mayPlaceAppeared: @escaping () -> Bool,
        settling: @escaping (String?) -> LayoutSync.Settling, clock: MainClock = TimerClock(),
        list: @escaping (TerminalServer) async throws -> [LiveTerminal] = {
            try await $0.liveTerminals(onEveryMachine: true)
        },
        core: @escaping (TerminalServer) -> String? = { $0.coreID }
    ) {
        self.server = server
        self.adopters = adopters
        self.isOnlyInstance = isOnlyInstance
        self.mayPlaceAppeared = mayPlaceAppeared
        self.settling = settling
        self.list = list
        self.core = core
        self.clock = clock
    }

    // A pane opened while the load ran late holds its token already, and the listing finds its terminal too.
    func place(_ restore: LayoutRestore) {
        let isOnlyInstance = isOnlyInstance()
        placeOrphans(restore.orphans, intoItsTabOnly: !isOnlyInstance)
        adoptScratch(restore.scratchByTab, endingStray: restore.strayScratch, endsUnclaimed: isOnlyInstance)
        let server = server()
        for address in restore.closedWithTab where server?.isShowing(address) == false {
            Log.info("ending terminal \(address), whose tab closed with its last pane", category: .workspace)
            server?.end(address, by: .agent)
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
        let connected = Set(server.machines.filter { $0.state == .connected }.map(\.id))
        Task { [weak self] in
            var listed: (live: [LiveTerminal], orphans: [LayoutRestore.Orphan])?
            do {
                let live = try await self?.list(server) ?? []
                listed = (live, await Self.orphans(among: live, configuredFolders: folders))
            } catch {
                Log.warning("running terminals not listed, so none is placed: \(error)", category: .workspace)
            }
            guard let self else { return }
            self.isListing = false
            if self.mayPlace(), let listed {
                self.placeOrphans(listed.orphans, thenToolsOf: (listed.live, connected))
            }
            guard self.listsAgain else { return }
            self.listsAgain = false
            self.placeAppeared()
        }
    }

    // `pane.place`: places the terminal at `address` as its appearance would, without waiting for the server's event.
    // zen asked this instance by its socket, so another instance sharing the session does not stop it, and the
    // rechecks the listings arm for other terminals stay.
    // `preferring` takes a new workspace or the active one first: the caller's window, as the app's own verbs did.
    func place(_ address: String, preferring window: (any OrphanAdopter)? = nil, then done: @escaping () -> Void) {
        guard let server = server(), mayPlaceAppeared() else { return done() }
        let folders = Dictionary(adopters().flatMap(\.configuredFolders)) { first, _ in first }
        Task { [weak self] in
            let live = (try? await self?.list(server)) ?? []
            let orphans = await Self.orphans(among: live.filter { $0.address == address }, configuredFolders: folders)
            if self?.mayPlaceAppeared() == true {
                self?.placeEach(orphans, intoItsTabOnly: false, keepingSeen: true, preferring: window)
            }
            done()
        }
    }

    private func mayPlace() -> Bool { isOnlyInstance() && mayPlaceAppeared() }

    @concurrent
    private static func orphans(among live: [LiveTerminal], configuredFolders folders: [UUID: URL]) async
        -> [LayoutRestore.Orphan]
    {
        LayoutRestore.orphans(among: live, configuredFolders: folders)
    }

    private func placeOrphans(
        _ found: [LayoutRestore.Orphan], intoItsTabOnly: Bool = false,
        thenToolsOf listing: (live: [LiveTerminal], connected: Set<String>)? = nil
    ) {
        wantsRecheck = false
        placeEach(found, intoItsTabOnly: intoItsTabOnly)
        if let listing, let server = server() {
            passMachineTools(listing.live, of: listing.connected, on: server)
        }
        if !wantsRecheck { stopRechecking() }
    }

    // A new workspace opens before the rest, so a tab `zen` opened in it before any app attached joins it.
    private func placeEach(
        _ found: [LayoutRestore.Orphan], intoItsTabOnly: Bool, keepingSeen: Bool = false,
        preferring window: (any OrphanAdopter)? = nil
    ) {
        let server = server()
        let core = server.flatMap(self.core)
        let listed = found.compactMap { Self.resolved($0, by: server) }
        let unshown = listed.filter(isUnshown)
        let orphans = unshown.filter { $0.placement == .workspace } + unshown.filter { $0.placement != .workspace }
        let now = clock.now
        let addresses = listed.compactMap(\.terminal.terminal)
        let seen = Dictionary(addresses.map { ($0, firstSeen[$0] ?? now) }) { first, _ in first }
        firstSeen = keepingSeen ? firstSeen.merging(seen) { old, _ in old } : seen
        guard !orphans.isEmpty else { return }
        Log.info("placing \(orphans.count) running terminals no pane shows", category: .workspace)
        for found in orphans {
            let all = adopters()
            let adopters = all.filter { $0 === window } + all.filter { $0 !== window }
            let recovered = adopters.first { $0.holdsRecoveredWorkspace } ?? adopters.first
            let adopt = { (orphan: LayoutRestore.Orphan, placements: [OrphanPlacement]) in
                placements.contains { placement in adopters.contains { $0.adopt(orphan, into: placement) } }
            }
            if adopt(found, Self.placements(of: found, intoItsTabOnly: intoItsTabOnly, core: core)) { continue }
            if Self.waitsForItsTab(found, core: core) {
                if found.opensAsFloat, adopt(found.reopeningItsGoneTab(into: found.workspace), [.itsTab]) { continue }
                guard !intoItsTabOnly, let into = reopening(found, core: core) else { continue }
                if into.contains(where: { adopt(found.reopeningItsGoneTab(into: $0), [.itsWorkspace]) })
                    || recovered?.adopt(found.reopeningItsGoneTab(into: nil), into: .recoveredWorkspace) == true
                {
                    continue
                }
                Log.warning("no window to reopen a running terminal's gone tab in", category: .workspace)
                continue
            }
            if intoItsTabOnly || found.machineID != nil { continue }
            let placed =
                found.terminal.pane == nil
                ? recovered?.adopt(found, into: .recoveredWorkspace) == true
                : adopters.first?.adopt(found, into: .activeWorkspace) == true
            if !placed { Log.warning("no window to place a running terminal in", category: .workspace) }
        }
    }

    // A split, another machine's new tab or a new workspace takes the key its label gives, so every Mac uses the same one.
    static func placements(of orphan: LayoutRestore.Orphan, intoItsTabOnly: Bool, core: String?) -> [OrphanPlacement] {
        if isAnotherAppsPane(orphan, core: core) { return [] }
        let splits = if case .beside? = orphan.placement, orphan.tab != nil { true } else { false }
        let inItsTab: [OrphanPlacement] = (splits ? [.besidePane] : []) + (orphan.opensAsFloat ? [.itsTab] : [])
        guard !intoItsTabOnly, orphan.machineID == nil || orphan.tab != nil, !waitsForItsTab(orphan, core: core) else {
            return inItsTab
        }
        return inItsTab + [.itsWorkspace] + (orphan.placement == .workspace ? [.newWorkspace] : [])
    }

    // Another app's pane carries no `zen.place`, so it waits for that app's layout write even when its tab is open here.
    private static func isAnotherAppsPane(_ orphan: LayoutRestore.Orphan, core: String?) -> Bool {
        guard orphan.placement == nil, orphan.tab != nil, let core, let startedBy = orphan.startedBy else {
            return false
        }
        return startedBy != core
    }

    // Only `tab` makes a tab under its key. A float, a split or another app's pane waits for the tab its key names to
    // arrive in a layout, since a tab made here under that key would merge its pane into the real one's tree.
    // This app's own pane has no other writer to wait for.
    private static func waitsForItsTab(_ orphan: LayoutRestore.Orphan, core: String?) -> Bool {
        guard orphan.tab != nil else { return false }
        switch orphan.placement {
        case .float?, .beside?: return true
        case nil: return isAnotherAppsPane(orphan, core: core)
        case .tab?, .workspace?: return false
        }
    }

    // Only the Mac a terminal runs on decides its tab is gone, so one Mac picks the workspace and the others join it.
    private func reopening(_ orphan: LayoutRestore.Orphan, core: String?) -> [UUID]? {
        guard orphan.machineID == nil, let key = orphan.tab, let address = orphan.terminal.terminal,
            let since = firstSeen[address]
        else { return nil }
        let layout: LayoutDocument
        switch settling(nil) {
        case .settled(let settled): layout = settled
        case .catchingUp:
            recheckWithBackoff()
            return nil
        case .unknown: return nil
        }
        if !Self.isAnotherAppsPane(orphan, core: core), orphan.opensAsFloat {
            let elsewhere = orphan.parentElsewhere ? (server()?.machines ?? []).map { settling($0.id) } : []
            switch Self.fate(
                ofTab: key, in: orphan.workspace, here: layout, elsewhere: elsewhere,
                parentElsewhere: orphan.parentElsewhere)
            {
            case .held, .unknown: return nil
            case .catchingUp:
                recheckWithBackoff()
                return nil
            case .gone: break
            }
        }
        let due = since.addingTimeInterval(LayoutRecorder.longestWait)
        guard clock.now >= due else {
            recheck(at: due)
            return nil
        }
        let keys = orphan.parentElsewhere ? [] : layout.workspaces.map(\.key)
        return keys.filter { $0 == orphan.workspace } + keys
    }

    enum TabFate: Equatable {
        case held, gone, catchingUp, unknown
    }

    // Only a helper whose parent is on another machine reads past this Mac's document, and it never guesses.
    static func fate(
        ofTab key: UUID, in workspace: UUID?, here: LayoutDocument, elsewhere: [LayoutSync.Settling],
        parentElsewhere: Bool
    ) -> TabFate {
        let settled = [here] + elsewhere.compactMap { if case .settled(let layout) = $0 { layout } else { nil } }
        if settled.contains(where: { $0.workspaces.contains { $0.tabs.contains { $0.key == key } } }) { return .held }
        guard parentElsewhere else { return .gone }
        if settled.contains(where: { $0.workspaces.contains { $0.key == workspace } }) { return .gone }
        return elsewhere.contains(.catchingUp) ? .catchingUp : .unknown
    }

    private func recheck(at due: Date) {
        wantsRecheck = true
        if let recheckDue, recheckDue <= due { return }
        cancelRecheck?()
        recheckDue = due
        cancelRecheck = clock.schedule(after: due.timeIntervalSince(clock.now)) { [weak self] in
            guard let self else { return }
            self.recheckDue = nil
            self.cancelRecheck = nil
            self.recheckWithBackoff()
            self.placeAppeared()
        }
    }

    // Armed until a pass finds nothing waiting, so a failed or refused listing never leaves a terminal waiting for an event.
    private func recheckWithBackoff() {
        guard recheckDue == nil else {
            wantsRecheck = true
            return
        }
        let delay = recheckBackoff
        recheckBackoff = min(delay * 2, Self.longestRecheck)
        recheck(at: clock.now.addingTimeInterval(delay))
    }

    private static let longestRecheck: TimeInterval = 30

    private func stopRechecking() {
        cancelRecheck?()
        cancelRecheck = nil
        recheckDue = nil
        recheckBackoff = LayoutRecorder.settleDelay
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
        guard let machine = TerminalAddress.machine(of: address) else { return resolved }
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

    // A cached layout can lack a Scratch's tab, and a listing leaves out a machine that answers it late.
    private func passMachineTools(_ live: [LiveTerminal], of connected: Set<String>, on server: TerminalServer) {
        for machine in server.machines
        where machine.state == .connected && connected.contains(machine.id) && !toolsPassed.contains(machine.id) {
            switch settling(machine.id) {
            case .settled: break
            case .catchingUp:
                recheckWithBackoff()
                continue
            case .unknown: continue
            }
            let listed = live.filter { TerminalAddress.machine(of: $0.address) == machine.name }
            if listed.isEmpty {
                emptyListings[machine.id, default: 0] += 1
                if emptyListings[machine.id, default: 0] < Self.emptyListingsBeforePass {
                    recheckWithBackoff()
                    continue
                }
            }
            toolsPassed.insert(machine.id)
            let core = core(server)
            let own = listed.filter { terminal in core.map { terminal.labels[ServerLabel.startedBy] == $0 } ?? false }
            let tools = LayoutRestore.tools(among: own)
            adoptScratch(tools.scratchByTab, endingStray: tools.stray, endsUnclaimed: true)
        }
    }

    // Runs after the orphans, which can open a Scratch's tab. A late listing also finds a Scratch a tab opened meanwhile.
    private func adoptScratch(_ scratch: [UUID: [LiveTerminal]], endingStray stray: [String], endsUnclaimed: Bool) {
        var ending = stray
        for (tab, terminals) in scratch {
            for terminal in terminals where !isHeld(terminal.address) {
                if !adopters().contains(where: { $0.adoptScratch(terminal, forTab: tab) }) {
                    ending.append(terminal.address)
                }
            }
        }
        guard endsUnclaimed else { return }
        let server = server()
        for address in ending where server?.isShowing(address) == false {
            Log.info("ending scratch terminal \(address), which no tab took", category: .workspace)
            server?.end(address, by: .agent)
        }
    }
}
