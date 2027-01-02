import AppLog
import Foundation
import ServerKit
import ZenTermCore

/// The app's one connection to zen-server, and the surfaces that show its terminals. Main thread only.
@MainActor
public final class TerminalServer {
    let connection: ServerConnection
    private(set) var links: [ObjectIdentifier: ServerTerminalLink] = [:]
    private var isDetaching = false
    private var foregrounds: [String: TerminalForeground] = [:]
    private var watchEpoch: UInt64 = 0
    private var statusWatchEpoch: [String: UInt64] = [:]
    private var foregroundWatchEpoch: [String: UInt64] = [:]
    private var watchesTerminals = false
    // By `terminalKey`, so a rename while a kill waits still clears its entry.
    private var withheld: Set<String> = []
    // Runs not yet landed and ends not yet answered, which a quit waits out so a closed pane's terminal never survives it.
    private var unsettled = 0
    private var settleWaiters: [UUID: CheckedContinuation<Void, Never>] = [:]
    var inputCutoff = InputCutoff()
    private var lastReconnect: Date?
    private var relaunching = 0
    // By address, every machine's, so a relaunched pane knows its name and parent before its attach.
    private var listedLabels: [String: [String: String]] = [:]
    var labelReadsToDropForTesting = 0
    // By the parent's address, the panes whose `zen.parent` names a terminal no pane here shows yet.
    private var awaitingParent = ParentWaits<ServerTerminalLink>()
    // By the parent pane's token, the panes whose record names a parent pane that has no terminal address yet.
    private var awaitingParentPane = ParentWaits<ServerTerminalLink>()
    private var relaunched: [RelaunchOutcome: Int] = [:]
    private var directStarts = 0
    private var lastDirectStartReason: String?

    /// The diagnostics line counting panes this app ran directly because their server terminal did not start.
    public var directStartsReport: String {
        "- Panes run directly since launch: \(directStarts)" + (lastDirectStartReason.map { " (last: \($0))" } ?? "")
    }

    /// Runs when a surface's terminal address appears or goes away.
    public var onAddressesChanged: (() -> Void)?

    /// Runs with the persistent address of a terminal that ended: its server said so, or this app ended it with its
    /// surface, whether or not its machine answers. A detached surface ends nothing.
    public var onTerminalEnded: ((_ persistentAddress: String) -> Void)?

    /// Every terminal's program status by address, on this machine and every added one, whether or not a surface shows
    /// it. An offline machine's keep their last status. Filled once the connection starts watching, at the first
    /// terminal started, reattached or listed.
    public private(set) var programStatuses: [String: TerminalStatusRecord] = [:]

    /// Runs when `programStatuses` changes.
    public var onProgramStatusesChanged: (() -> Void)?

    /// The addresses of every terminal that holds its machine awake (`zen awake on`), on this machine and every added
    /// one. Filled once the connection starts watching.
    public private(set) var awakeHolds: Set<String> = []

    /// Runs when `awakeHolds` changes.
    public var onAwakeHoldsChanged: (() -> Void)?

    /// Runs when the server may run a terminal no surface shows: one started, restarted or changed labels, or the
    /// connection started.
    public var onTerminalsAppeared: (() -> Void)?

    /// Runs when a document on this machine or an added one moves to a new version, by this app's writes too. Heard
    /// once the connection starts watching, at the first document loaded or terminal started, reattached or listed.
    public var onDocumentChanged: ((DocumentChange) -> Void)?

    /// Runs when document changes may have been missed, so every document is to be reread: at each subscribe, which a
    /// load just before may have raced, and when the server reports it dropped events.
    public var onDocumentsMissed: (() -> Void)?

    /// Every machine the server added, in the order added. Filled by `relaunchTerminals` or once the connection starts
    /// watching.
    public private(set) var machines: [Machine] = []

    /// Whether the server has listed its machines yet, so an empty `machines` means it has none.
    public private(set) var hasListedMachines = false
    private var machinesListedAt: UInt64 = 0

    /// Runs when `machines` changes, and on the server's first list, even an empty one.
    public var onMachinesChanged: (() -> Void)?

    /// `session` nil is the server's default session; `environment` goes to the server process it starts.
    public init(executable: URL, session: String?, environment: [String: String] = [:]) {
        connection = ServerConnection(
            endpoint: ServerEndpoint(executable: executable, session: session, environment: environment))
    }

    /// Runs `config`'s command in a new terminal labeled `labels` and shows it in `surface`. Starts `config` directly
    /// when it names no command or the server cannot run it, unless `requiresServer` is true. A shell whose folder is
    /// gone starts in its machine's home, unless `requiresServer` is true.
    /// `onStart` runs after a terminal starts. A surface terminated later ends its terminal.
    public func start(
        _ surface: TerminalSurface, _ config: TerminalSurfaceConfig, labels: [String: String],
        requiresServer: Bool = false, onStart: (() -> Void)? = nil
    ) {
        start(surface, config, labels: labels, relaunching: false, requiresServer: requiresServer, onStart: onStart)
    }

    private func start(
        _ surface: TerminalSurface, _ config: TerminalSurfaceConfig, labels: [String: String], relaunching: Bool,
        requiresServer: Bool = false, onStart: (() -> Void)?
    ) {
        let pane = Self.pane(labels)
        guard let ghostty = surface as? GhosttySurface, !isDetaching, let command = config.command else {
            if relaunching {
                let served = surface is GhosttySurface
                let detail =
                    isDetaching ? "the app is detaching" : served ? "it names no command" : "its surface is not served"
                settle(config.machine == nil ? .direct : .failed, pane: pane, detail: detail)
            }
            if requiresServer {
                surface.delegate?.surfaceDidFailToStart(surface)
            } else {
                Self.startDirect(surface, config, onStart: onStart)
            }
            return
        }
        let link = ServerTerminalLink(
            surface: ghostty, server: self, pane: pane, token: labels[ServerLabel.pane],
            awaitsRelaunchOutcome: relaunching, inputCutoff: inputCutoff)
        links[ObjectIdentifier(surface)] = link
        if let machine = config.machine {
            return start(
                link, on: machine, running: command, for: config, labels: labels,
                requiresServer: requiresServer, onStart: onStart)
        }
        unsettled += 1
        Task {
            defer { settled() }
            var sentRun: TerminalRunRequest?
            do {
                try await connection.connect()
                watchTerminals()
                let request = runRequest(running: command, for: config, labels: labels)
                sentRun = request
                let terminal = try await run(request, for: config, requiresServer: requiresServer, pane: pane)
                launched(
                    terminal.address, size: (terminal.columns, terminal.rows), in: link, config: config,
                    isReattach: false, fresh: nil, rerun: nil, onStart: onStart)
            } catch {
                if requiresServer {
                    Log.error("\(pane): server terminal did not start: \(error)", category: .surface)
                    failLaunch(link)
                    if let sentRun { await endStrandedRun(of: sentRun, for: link, ghostty) }
                    return
                }
                directStarts += 1
                lastDirectStartReason = error.localizedDescription
                Log.error(
                    "\(pane): server terminal did not start, running the pane directly: \(error)", category: .surface)
                settle(link, .direct, detail: "the server terminal did not start")
                forget(link)
                ghostty.start(config)
                if ghostty.isStarted {
                    onStart?()
                    report(.direct, to: ghostty)
                }
                if let sentRun { await endStrandedRun(of: sentRun, for: link, ghostty) }
            }
        }
    }

    /// Shows the terminal at `address` in `surface`; `rerun` may restart a program that ended.
    /// `startingFreshWhenGone` allows a new terminal with `config` and `labels` when the terminal is gone.
    /// `onFreshLaunch` receives the config of a replacement.
    public func reattach(
        _ surface: TerminalSurface, to address: String, _ config: TerminalSurfaceConfig, labels: [String: String],
        startingFreshWhenGone: Bool = true, onFreshLaunch: ((TerminalSurfaceConfig) -> Void)? = nil,
        rerun: (() async -> TerminalSurfaceConfig?)? = nil
    ) {
        guard !isDetaching else {
            return Self.startDirect(surface, config, onStart: { onFreshLaunch?(config) })
        }
        let initialStatus = programStatuses[address]?.status
        if let initialStatus { surface.delegate?.surface(surface, programStatusDidChange: initialStatus) }
        guard let ghostty = surface as? GhosttySurface else {
            return Self.startDirect(surface, config, onStart: { onFreshLaunch?(config) })
        }
        let pane = Self.pane(labels)
        relaunching += 1
        let link = ServerTerminalLink(
            surface: ghostty, server: self, pane: pane, token: labels[ServerLabel.pane], awaitsRelaunchOutcome: true,
            inputCutoff: inputCutoff)
        link.reportedPreAttachStatus = initialStatus != nil
        link.address = address
        links[ObjectIdentifier(surface)] = link
        applyMachineState(to: link)
        resolveChildren(of: address, token: labels[ServerLabel.pane])
        if let listed = listedLabels.removeValue(forKey: address) { _ = deliver(listed, at: address, to: link) }
        report(foregrounds[address], to: ghostty)
        let snapshotEpoch = watchEpoch
        Task {
            let lookup: Result<ServerTerminal, Error>
            do {
                try await connection.connect()
                watchTerminals()
                lookup = .success(try await connection.terminal(address))
            } catch {
                lookup = .failure(error)
            }
            switch Self.preAttachCourse(for: lookup) {
            case .attach(let recorded):
                if case .failure(let error) = lookup {
                    Log.warning(
                        "server terminal \(address) not checked, attaching anyway: \(error)", category: .surface)
                }
                if let recorded, recorded.isLive {
                    noteLiveTerminal(recorded, at: address, ifWatchUnchangedSince: snapshotEpoch)
                }
                let fresh =
                    startingFreshWhenGone ? replacement(for: config, labels: labels, onLaunch: onFreshLaunch) : nil
                let rerunning = rerun.map { rerun in
                    { () async -> Replacement? in
                        guard let config = await rerun() else { return nil }
                        return self.replacement(for: config, labels: labels, onLaunch: onFreshLaunch)
                    }
                }
                launched(
                    address, size: recorded.map { ($0.columns, $0.rows) }, in: link, config: config, isReattach: true,
                    fresh: fresh, rerun: rerunning)
            case .startFresh:
                Log.info("\(pane): server terminal \(address) is gone, starting a fresh one", category: .surface)
                guard links[link.key] === link, let surface = link.surface else {
                    return settle(.failed, pane: pane, detail: "its pane closed")
                }
                link.address = nil
                forget(link)
                onAddressesChanged?()
                guard startingFreshWhenGone else {
                    settle(.failed, pane: pane, detail: "\(address) ended before its pane attached")
                    surface.delegate?.surfaceDidExit(surface, code: nil)
                    return
                }
                clearPreAttachAgent(of: link)
                let current = labels.merging(link.relabels) { $1 }
                start(surface, config, labels: current, relaunching: true, onStart: { onFreshLaunch?(config) })
            case .removed:
                clearPreAttachAgent(of: link)
                let rerunConfig = startingFreshWhenGone ? await rerun?() : nil
                guard links[link.key] === link, let surface = link.surface else {
                    return settle(.failed, pane: pane, detail: "its pane closed")
                }
                link.address = nil
                forget(link)
                onAddressesChanged?()
                guard let rerunConfig else {
                    settle(link, .closed, detail: "\(address) ended before it attached")
                    surface.delegate?.surfaceDidExit(surface, code: nil)
                    return
                }
                let current = labels.merging(link.relabels) { $1 }
                start(
                    surface, rerunConfig, labels: current, relaunching: true,
                    onStart: { onFreshLaunch?(rerunConfig) })
            }
        }
    }

    enum PreAttachCourse: Equatable {
        case attach(ServerTerminal?)
        case startFresh
        case removed
    }

    static func preAttachCourse(for lookup: Result<ServerTerminal, Error>) -> PreAttachCourse {
        switch lookup {
        case .success(let recorded):
            return (recorded.isLive || recorded.endedForGood) ? .attach(recorded) : .startFresh
        case .failure(ServerError.refused(kind: "not_found", _, removed: true)):
            return .removed
        case .failure(ServerError.refused(kind: "not_found", _, _)):
            return .startFresh
        case .failure:
            return .attach(nil)
        }
    }

    static func attachRefusalEndedForGood(kind: String, removed: Bool) -> Bool? {
        if kind == "not_found" { return removed }
        return kind == "finished" ? nil : false
    }

    /// Sets `labels` on the terminal `surface` shows, or is starting, keeping its other labels. A replacement of that
    /// terminal takes them too. Nothing for a surface with no server terminal, and a failure is only logged.
    public func label(_ surface: TerminalSurface, _ labels: [String: String]) {
        guard let link = links[ObjectIdentifier(surface)] else { return }
        link.relabels.merge(labels) { $1 }
        addressLanded(link)
    }

    // One sender per link, so an older label never lands after a newer one.
    func addressLanded(_ link: ServerTerminalLink) {
        guard !link.relabels.isEmpty, link.address != nil, !link.isRelabeling else { return }
        link.isRelabeling = true
        Task {
            defer { link.isRelabeling = false }
            var sent: (address: String, labels: [String: String])?
            var attempt = 0
            while let address = link.address, sent?.address != address || sent?.labels != link.relabels {
                let labels = link.relabels
                do {
                    try await connection.label(address, labels)
                    sent = (address, labels)
                } catch let error as ServerError where Self.canResendLabels(after: error) && links[link.key] === link {
                    let delay = attachRetryDelays[min(attempt, attachRetryDelays.count - 1)]
                    attempt += 1
                    try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                    await reconnect(within: delay)
                } catch {
                    return Log.warning("labels of \(address) not set: \(error)", category: .surface)
                }
            }
        }
    }

    /// The live terminals this app's session runs on this machine, and with `onEveryMachine` on every added one too,
    /// with their labels and folders.
    public func liveTerminals(onEveryMachine: Bool = false) async throws -> [LiveTerminal] {
        try await connection.connect()
        watchTerminals()
        let live = Self.live(try await connection.terminals())
        return onEveryMachine ? live : live.filter(\.isOnThisMachine)
    }

    static func live(_ terminals: [ServerTerminal]) -> [LiveTerminal] {
        terminals.filter(\.isLive).map { LiveTerminal(address: $0.address, cwd: $0.cwd, labels: $0.labels) }
    }

    /// The session's running terminals and the ones that ended for good, read from the server's in-memory event
    /// snapshot with no wait on added machines, and its machines. Each live terminal's labels, on this machine and
    /// any already-mirrored one, go to the pane that reattaches to it, before its attach.
    public func relaunchTerminals() async throws -> RelaunchTerminals {
        try await connection.connect()
        watchTerminals()
        let snapshotEpoch = watchEpoch
        let (listed, machines, renames) = try await Self.relaunchSnapshot(
            snapshot: { [connection] in try await connection.watchedSnapshot() },
            machines: { [connection] in
                do {
                    return try await connection.machines()
                } catch {
                    Log.warning(
                        "machines not listed at relaunch, so their copies keep their saved names: \(error)",
                        category: .surface)
                    return nil
                }
            })
        if let machines { machinesChanged(machines, at: connection.streamPosition) }
        for terminal in listed where terminal.isLive {
            noteLiveTerminal(
                terminal, at: renames.renamed(terminal.address) ?? terminal.address,
                ifWatchUnchangedSince: snapshotEpoch)
        }
        let renamed = Self.live(listed).map {
            LiveTerminal(address: renames.renamed($0.address) ?? $0.address, cwd: $0.cwd, labels: $0.labels)
        }
        listedLabels = Dictionary(renamed.map { ($0.address, $0.labels) }) { first, _ in first }
        return RelaunchTerminals(
            live: renamed.filter(\.isOnThisMachine), elsewhere: renamed.filter { !$0.isOnThisMachine },
            endedForGood: Set(listed.filter(\.endedForGood).map { renames.renamed($0.address) ?? $0.address }),
            core: connection.coreID,
            machines: machines.map { _ in self.machines })
    }

    // A snapshot carrying machines reads both under one server lock; an older server without them falls back to paired
    // reads so a rename between them never leaves an ended terminal under its old name.
    static func relaunchSnapshot(
        snapshot: () async throws -> ServerSnapshot, machines: () async -> [ServerMachine]?
    ) async throws -> (terminals: [ServerTerminal], machines: [ServerMachine]?, renames: MachineRenames) {
        let initial = try await snapshot()
        if let listedMachines = initial.machines {
            return (initial.terminals, listedMachines, MachineRenames(from: [], to: []))
        }
        let names = { (listed: [ServerMachine]?) in listed.map { $0.map { [$0.id, $0.name] } } }
        var before = await machines()
        var attempt = 1
        while true {
            let snap = try await snapshot()
            if let listedMachines = snap.machines {
                return (snap.terminals, listedMachines, MachineRenames(from: [], to: []))
            }
            let after = await machines()
            guard attempt < relistLimit, names(after) != names(before) else {
                let renames = MachineRenames(
                    from: (before ?? []).map(Machine.init), to: (after ?? []).map(Machine.init))
                return (snap.terminals, after, renames)
            }
            before = after
            attempt += 1
        }
    }

    private static let relistLimit = 3

    /// Which of `addresses` the server ran and has since dropped, so their programs ended. One it cannot check is left
    /// out.
    public func removedTerminals(among addresses: Set<String>) async -> Set<String> {
        let connection = connection
        return await withTaskGroup(of: String?.self) { group in
            for address in addresses {
                group.addTask {
                    do {
                        _ = try await connection.terminal(address)
                    } catch ServerError.refused(kind: "not_found", _, removed: true) {
                        return address
                    } catch {
                        Log.warning(
                            "server terminal \(address) not checked for removal, its pane starts fresh: \(error)",
                            category: .surface)
                    }
                    return nil
                }
            }
            return await group.reduce(into: []) { removed, address in
                if let address { removed.insert(address) }
            }
        }
    }

    /// Which of the terminals `persistentAddresses` name have ended for any reason, asked of each one's own server.
    /// One whose machine is not connected here, or whose server does not know it, is left out.
    public func endedTerminals(among persistentAddresses: Set<String>) async -> Set<String> {
        let connection = connection
        let asked = persistentAddresses.compactMap { persistent in reachableAddress(persistent).map { (persistent, $0) }
        }
        return await withTaskGroup(of: String?.self) { group in
            for (persistent, address) in asked {
                group.addTask {
                    do {
                        return Self.confirmsEnd(.success(try await connection.terminal(address))) ? persistent : nil
                    } catch {
                        if Self.confirmsEnd(.failure(error)) { return persistent }
                        Log.info("server terminal \(address) not known to have ended: \(error)", category: .surface)
                        return nil
                    }
                }
            }
            return await group.reduce(into: []) { ended, persistent in
                if let persistent { ended.insert(persistent) }
            }
        }
    }

    // The server takes a machine's id in place of its name, and dials one that is not connected before it answers.
    func reachableAddress(_ persistentAddress: String) -> String? {
        guard let id = TerminalAddress.machine(of: persistentAddress) else { return nil }
        if id == connection.coreID { return address(labeled: persistentAddress, besideTerminalAt: persistentAddress) }
        return machines.first { $0.id == id }?.state == .connected ? persistentAddress : nil
    }

    nonisolated static func confirmsEnd(_ lookup: Result<ServerTerminal, Error>) -> Bool {
        switch lookup {
        case .success(let terminal): serverSaysEnded(state: terminal.state, refusal: nil, removed: false)
        case .failure(ServerError.refused(let kind, _, let removed)):
            serverSaysEnded(state: nil, refusal: kind, removed: removed)
        case .failure: false
        }
    }

    /// The id of the server's state store, once connected.
    public var coreID: String? {
        connection.coreID
    }

    /// Whether a surface shows, or is starting to show, the terminal at `address`.
    public func isShowing(_ address: String) -> Bool {
        links.values.contains { $0.address == address }
    }

    /// Whether the terminal at `address` is to stay unshown: this app asked it to end and has no answer yet, or it
    /// refused a pane's attach.
    public func isWithheld(_ address: String) -> Bool {
        withheld.contains(terminalKey(address))
    }

    /// Whether `surface` shows a server terminal or is waiting for one.
    public func serves(_ surface: TerminalSurface) -> Bool {
        links[ObjectIdentifier(surface)] != nil
    }

    /// The address of the server terminal `surface` shows, once it runs.
    public func address(of surface: TerminalSurface) -> String? {
        links[ObjectIdentifier(surface)]?.address
    }

    /// Identifies a served terminal by its server's persistent ID and terminal address.
    public func persistentAddress(of surface: TerminalSurface) -> String? {
        address(of: surface).flatMap(persistentAddress(ofTerminalAt:))
    }

    private func persistentAddress(ofTerminalAt address: String) -> String? {
        guard let server = serverID(of: TerminalAddress.machine(of: address)),
            let terminal = address.split(separator: "/", maxSplits: 1).last
        else { return nil }
        return "\(server)/\(terminal)"
    }

    /// The `zen.pane` token of the surface showing, or starting to show, the terminal `persistentAddress` names. Nil
    /// when none does.
    public func paneToken(showing persistentAddress: String) -> Int? {
        guard let address = address(labeled: persistentAddress, besideTerminalAt: persistentAddress) else { return nil }
        return links.values.first { $0.address == address }?.token.flatMap(Int.init)
    }

    /// Waits for a surface's pending server launch, then returns its address if the terminal started.
    public func launchedAddress(of surface: TerminalSurface) async -> String? {
        await links[ObjectIdentifier(surface)]?.waitForAddress()
        return address(of: surface)
    }

    /// Document `name` on machine `on`, or on this machine when nil, with its version.
    public func loadDocument(named name: String, on machine: String? = nil) async throws -> StoredDocument {
        try await connection.connect()
        watchTerminals()
        let document = try await connection.document(named: name, on: machine)
        return StoredDocument(json: document.json, version: document.version)
    }

    /// Writes `json` as document `name` on machine `on`, or on this machine when nil, if it is still at `version`,
    /// and returns the new version. Throws `DocumentConflict` when another writer moved it past `version`.
    public func saveDocument(named name: String, json: Data, version: UInt64, on machine: String? = nil) async throws
        -> UInt64
    {
        try await connection.connect()
        do {
            return try await connection.setDocument(named: name, json: json, version: version, on: machine)
        } catch ServerError.refused(kind: "conflict", _, _) {
            throw DocumentConflict(name: name, machine: machine)
        } catch ServerError.oversized(let bytes) {
            throw DocumentTooLarge(bytes: bytes)
        }
    }

    /// Asks the server to dial added machine `name` now, ahead of its own backoff. The dial never logs in or installs, so
    /// a machine that needs either stays as it is. Throws when the server is unreachable or does not know the name, and
    /// `MachineRefused` when the dial ends with the machine still not connected.
    public func connectMachine(named name: String) async throws {
        try await connection.connect()
        let view = try await connection.connectMachine(named: name)
        if let refused = MachineRefused.unconnected(reported: view) { throw refused }
    }

    /// This Mac's port carrying loopback `host:port` on added machine `machine`, by its name or id, over its shared ssh
    /// login. Throws `MachineRefused` with the server's reason, such as a machine reached through a command, which has
    /// no ssh login.
    public func forward(_ host: String, port: Int, on machine: String) async throws -> Int {
        try await connection.connect()
        do {
            return try await connection.forward(host, port: port, on: machine)
        } catch ServerError.refused(let kind, let message, _) {
            throw MachineRefused(kind: kind, message: message)
        }
    }

    /// Ends the forward `forward(_:port:on:)` added.
    public func unforward(_ host: String, port: Int, on machine: String) async throws {
        try await connection.connect()
        try await connection.unforward(host, port: port, on: machine)
    }

    /// Stops every stream and leaves every terminal running. A surface terminated after this detaches, never ends.
    public func detachAll() {
        isDetaching = true
        for link in links.values {
            link.finishWaitingForAddress()
            link.isDetached = link.surface.map { $0.closer == nil } ?? false
            link.end()?.detach()
        }
        links = [:]
    }

    /// Stops the streams of `surfaces` and leaves their terminals running. A surface terminated after this never ends
    /// its terminal. Every other surface, and every later start or reattach, works as before.
    public func detach(_ surfaces: [TerminalSurface]) {
        for surface in surfaces {
            guard let link = links.removeValue(forKey: ObjectIdentifier(surface)) else { continue }
            link.finishWaitingForAddress()
            link.isDetached = true
            link.end()?.detach()
        }
    }

    /// Detaches every surface and closes the connection for good: it never reconnects, so a stopped server stays
    /// stopped. Every later call throws.
    public func close() {
        detachAll()
        connection.close()
    }

    /// Stops this session's server over the open connection and closes it for good, as `ServerConnection.stopServer`
    /// does. Every later call throws.
    public func stopServer(within timeout: TimeInterval) async throws {
        detachAll()
        try await connection.stopServer(within: timeout)
    }

    /// Stops `session`'s server through `executable`, and returns once it has exited or at once when none runs.
    /// Blocks the calling thread. Throws when `hc server stop` fails.
    public nonisolated static func stop(executable: URL, session: String?, environment: [String: String]) throws {
        try ServerEndpoint(executable: executable, session: session, environment: environment).stop()
    }

    /// What a diagnostics export says about `session`'s server, as `ServerEndpoint.statusReport` gives it.
    /// Blocks the calling thread.
    public nonisolated static func statusReport(executable: URL, session: String?, environment: [String: String])
        -> String
    {
        ServerEndpoint(executable: executable, session: session, environment: environment).statusReport()
    }

    // This Mac's server inherited the app's environment when the app started it, so the app's environment is this Mac's.
    func runRequest(running command: String, for config: TerminalSurfaceConfig, labels: [String: String])
        -> TerminalRunRequest
    {
        var request: TerminalRunRequest
        if let machine = config.machine {
            request = Self.request(
                running: command, for: config, labels: labels, on: facts(on: machine), thisMac: nil)
            request.on = machine
        } else {
            request = Self.request(
                running: command, for: config, labels: labels, on: facts(on: nil),
                thisMac: ProcessInfo.processInfo.environment)
        }
        let parentLink = labels[ServerLabel.parent].flatMap { token in links.values.first { $0.token == token } }
        request.labels[ServerLabel.parent] = parentLink?.address.flatMap {
            Self.parentLabel(of: $0, forChildOn: request.on, id: serverID(of:))
        }
        if let parentLink, parentLink.state == .connected, let parent = parentLink.address { request.setParent(parent) }
        request.outlivesParent = labels[ServerLabel.outlivesParent] == "true"
        request.labels[ServerLabel.startedBy] = connection.coreID
        return request
    }

    private func facts(on machine: String?) -> MachineFacts {
        guard let machine else { return .thisMac(reported: connection.facts) }
        return listed(machine)?.facts ?? MachineFacts(home: nil, shell: nil, integration: nil)
    }

    private func run(
        _ request: TerminalRunRequest, for config: TerminalSurfaceConfig, requiresServer: Bool, pane: String
    ) async throws -> ServerTerminal {
        try await Self.run(
            request, orAt: facts(on: config.machine).home, whenShell: !requiresServer && Self.isShell(config),
            pane: pane, via: connection.run)
    }

    // Another machine's shell cannot run here, so its pane has no direct fallback and its surface can start first:
    // the run then carries the laid-out size, and the first prompt never draws at the server's default grid.
    private func start(
        _ link: ServerTerminalLink, on machine: String, running command: String, for config: TerminalSurfaceConfig,
        labels: [String: String], requiresServer: Bool, onStart: (() -> Void)?
    ) {
        guard let surface = link.surface else {
            settle(link, .failed, detail: "its pane closed before it ran")
            return forget(link)
        }
        var external = config
        external.command = nil
        external.args = []
        link.feed = surface.startExternal(external, host: link, scrollbackLimitBytes: Self.scrollbackLimitBytes)
        unsettled += 1
        Task {
            await link.awaitLaidOutSize(within: Self.layoutWait)
            var request: TerminalRunRequest?
            let terminal: ServerTerminal
            do {
                try await connection.connect()
                watchTerminals()
                if listed(machine) == nil {
                    machinesChanged(try await connection.machines(), at: connection.streamPosition)
                }
                var sized = runRequest(running: command, for: config, labels: labels)
                if let size = link.size ?? surface.laidOutGridSize {
                    (sized.columns, sized.rows) = (size.columns, size.rows)
                }
                request = sized
                terminal = try await run(sized, for: config, requiresServer: requiresServer, pane: link.pane)
            } catch {
                let name = listed(machine)?.name ?? machine
                Log.error("\(link.pane): no terminal started on \(name): \(error)", category: .surface)
                if let request { await endStrandedRun(of: request, for: link, surface) }
                settle(link, .failed, detail: "no terminal started on \(name)")
                if requiresServer { failLaunch(link) } else { await unstarted(link, on: name, error) }
                return settled()
            }
            defer { settled() }
            guard links[link.key] === link, surface.isStarted, surface.closer == nil else {
                settle(link, .failed, detail: "its pane closed before \(terminal.address) attached")
                forget(link)
                if !link.isDetached { endOwned(terminal.address, by: closer(of: link, surface)) }
                return
            }
            link.address = terminal.address
            onStart?()
            resolveChildren(of: terminal.address, token: link.token)
            onAddressesChanged?()
            report(foregrounds[terminal.address], to: surface)
            await attach(
                terminal.address, to: link, recorded: (terminal.columns, terminal.rows), isReattach: false, fresh: nil,
                rerun: nil)
        }
    }

    private func failLaunch(_ link: ServerTerminalLink) {
        guard links[link.key] === link, let surface = link.surface else { return }
        link.end()
        forget(link)
        surface.delegate?.surfaceDidFailToStart(surface)
    }

    // A closed pane would hide why, so the pane stays open with the error, as a program that ended early leaves its text.
    private func unstarted(_ link: ServerTerminalLink, on machine: String, _ error: Error) async {
        guard links[link.key] === link, let surface = link.surface else { return }
        await link.show(Data("No terminal started on \(machine): \(error.localizedDescription)\r\n".utf8))
        guard links[link.key] === link else { return }
        link.end()
        forget(link)
        if surface.linkState != .connected { report(.connected, to: surface) }
    }

    // Another machine's shell cannot run on this Mac, so its pane ends instead of starting here.
    static func startDirect(
        _ surface: TerminalSurface, _ config: TerminalSurfaceConfig, onStart: (() -> Void)? = nil
    ) {
        if let machine = config.machine {
            Log.error("a pane on \(machine) cannot start without the server", category: .surface)
            surface.delegate?.surfaceDidExit(surface, code: nil)
            return
        }
        surface.start(config)
        if surface.isStarted { onStart?() }
    }

    // Only a pane that runs its own restart shell saves that shell's integration variables for the restart.
    static func request(
        running command: String, for config: TerminalSurfaceConfig, labels: [String: String], on machine: MachineFacts,
        thisMac: [String: String]?
    ) -> TerminalRunRequest {
        let argv = [command] + config.args
        let launch = shellIntegrationLaunch(
            argv: argv, on: machine, thisMachine: thisMac, appBin: ShellIntegrationLaunch.executableDirectory)
        let environment = launch.environment.merging(config.environment) { $1 }
        return TerminalRunRequest(
            argv: launch.argv, cwd: config.workingDirectory?.path, environment: environment, labels: labels,
            keep: config.restartsWhenLost,
            restartShell: config.restartsWhenLost ? config.restartShell.map { $0 == argv ? launch.argv : $0 } : nil)
    }

    // A kept run the server gave up waiting on still starts once its holder answers, and no pane would show it.
    private func endStrandedRun(of request: TerminalRunRequest, for link: ServerTerminalLink, _ surface: GhosttySurface)
        async
    {
        guard !request.labels.isEmpty, (try? await connection.connect()) != nil,
            let running = try? await connection.terminals(labels: request.labels)
        else { return }
        for terminal in running where !isShowing(terminal.address) {
            Log.info("ending \(terminal.address), which started after its pane could not attach", category: .surface)
            end(terminal.address, by: closer(of: link, surface))
        }
    }

    private typealias Replacement = (request: TerminalRunRequest, didStart: () -> Void)

    private func replacement(
        for config: TerminalSurfaceConfig, labels: [String: String],
        onLaunch: ((TerminalSurfaceConfig) -> Void)?
    ) -> Replacement? {
        guard let command = config.command else { return nil }
        return (runRequest(running: command, for: config, labels: labels), { onLaunch?(config) })
    }

    // A terminal this app just ran ends with its pane's failure; one it reattached to outlived the last app, and is kept.
    private func launched(
        _ address: String, size recorded: (columns: Int, rows: Int)?, in link: ServerTerminalLink,
        config: TerminalSurfaceConfig, isReattach: Bool, fresh: Replacement?,
        rerun: (() async -> Replacement?)?, onStart: (() -> Void)? = nil
    ) {
        guard links[link.key] === link, let surface = link.surface, surface.closer == nil else {
            settle(link, .failed, detail: "its pane closed before \(address) attached")
            forget(link)
            if !link.isDetached { endOwned(address, by: closer(of: link, link.surface)) }
            return
        }
        link.address = address
        applyMachineState(to: link)
        resolveChildren(of: address, token: link.token)
        onAddressesChanged?()
        var external = config
        external.command = nil
        external.args = []
        link.feed = surface.startExternal(external, host: link, scrollbackLimitBytes: Self.scrollbackLimitBytes)
        guard surface.isStarted else {
            settle(link, .failed, detail: "its surface did not start for \(address)")
            forget(link)
            if !isReattach { end(address, by: .agent) }
            return
        }
        onStart?()
        report(foregrounds[address], to: surface)
        Task {
            await attach(address, to: link, recorded: recorded, isReattach: isReattach, fresh: fresh, rerun: rerun)
        }
    }

    // ZenTerm Server's 10 MiB history default: a pane scrolls back as far as its terminal keeps, across a reattach.
    static let scrollbackLimitBytes = 10 * 1024 * 1024

    // A new program's first moments, and a reattached program's past, both arrive as history.
    static let attachHistory = 10_000

    // An attach that fails while the link is down retries at the last delay for as long as the pane is open; any other failure gives up after these.
    var attachRetryDelays: [TimeInterval] = [0.25, 0.5, 1, 2, 4]

    // Outlasts the connection's reconnect backoff, so a pane closed while the link is down still ends its program.
    private static let killRetryDelays: [TimeInterval] = [0.25, 0.5, 1, 2, 4, 8, 15]

    // A surface reports its laid-out size about 25 ms after birth; past this it falls back to a size it can trust.
    private static let layoutWait: TimeInterval = 0.1

    // Each re-attach repaints the whole history, so one during a resize drag waits for the size to settle.
    private static let resizeSettle: TimeInterval = 0.05

    // The server paints at the attach size with hard line breaks, so an attach at any other size splits wider lines.
    private func attach(
        _ address: String, to link: ServerTerminalLink, recorded: (columns: Int, rows: Int)?, isReattach: Bool,
        fresh: Replacement?, rerun: (() async -> Replacement?)?
    ) async {
        var address = address
        var target = terminalKey(address)
        var recorded = recorded
        var isReattach = isReattach
        let began = Date()
        await link.awaitLaidOutSize(within: Self.layoutWait)
        let sizeWaitTimedOut = link.size == nil
        var delays = attachRetryDelays[...]
        var linkDownAttempt = 0
        while true {
            let size = link.size ?? link.surface?.laidOutGridSize ?? recorded ?? (80, 24)
            let attempt = link.beginAttempt()
            let onEvent: @Sendable (ServerAttachment.Event) -> Void = { [weak link] event in
                link?.receive(event, from: attempt)
            }
            do {
                let attachment = try await connection.attach(
                    target, columns: size.columns, rows: size.rows, history: Self.attachHistory,
                    display: link.display, shown: link.shown, onEvent: onEvent)
                switch link.bind(attachment, attachedAt: size, attempt: attempt) {
                case .bound:
                    let line =
                        "\(link.pane) attached \(address) at \(size.columns)x\(size.rows)"
                        + (sizeWaitTimedOut ? ", size wait timed out" : "")
                        + ", in \(Int(Date().timeIntervalSince(began) * 1000)) ms"
                    Log.info(line, category: .surface)
                    settle(link, isReattach ? .reattached : .fresh, detail: address)
                    if isReattach { await reloadLabels(of: address, in: link) }
                    return
                case .ended:
                    settle(link, .failed, detail: "its pane closed while \(address) attached")
                    return attachment.detach()
                case .resized:
                    attachment.detach()
                    try? await Task.sleep(nanoseconds: UInt64(Self.resizeSettle * 1_000_000_000))
                }
            } catch ServerError.refused(let kind, _, let removed)
                where isReattach && link.awaitsRelaunchOutcome && fresh != nil && Self.goneKinds.contains(kind)
            {
                var request = fresh
                let endedForGood: Bool
                if let known = Self.attachRefusalEndedForGood(kind: kind, removed: removed) {
                    endedForGood = known
                } else {
                    do {
                        endedForGood = try await connection.terminal(target).endedForGood
                    } catch let error as ServerError where Self.isWaitedOut(error) {
                        await waitOutLinkDown(link, attempt: &linkDownAttempt)
                        continue
                    } catch {
                        endedForGood = false
                    }
                }
                if endedForGood {
                    clearPreAttachAgent(of: link)
                    request = await rerun?()
                    guard links[link.key] === link else {
                        return settle(link, .failed, detail: "its pane closed while \(address) attached")
                    }
                    if request == nil {
                        settle(link, .closed, detail: "\(address) ended before it attached")
                        if kind == "not_found" { return ended(link, TerminalEnding(reason: "removed")) }
                        return await finishedBeforeAttach(target, in: link)
                    }
                }
                clearPreAttachAgent(of: link)
                guard let request, let terminal = await run(request, inPlaceOf: address, in: link) else { return }
                address = terminal.address
                target = terminalKey(address)
                recorded = (terminal.columns, terminal.rows)
                isReattach = false
                delays = attachRetryDelays[...]
            } catch ServerError.refused(kind: "finished", _, _) {
                settle(link, isReattach ? .closed : .failed, detail: "\(address) ended before it attached")
                return await finishedBeforeAttach(target, in: link)
            } catch ServerError.refused(kind: "not_found", _, removed: true) {
                settle(link, isReattach ? .closed : .failed, detail: "\(address) ended before it attached")
                return ended(link, TerminalEnding(reason: "removed"))
            } catch let error as ServerError where Self.isWaitedOut(error) {
                guard links[link.key] === link else {
                    return settle(link, .failed, detail: "its pane closed while \(address) attached")
                }
                await waitOutLinkDown(link, attempt: &linkDownAttempt)
            } catch {
                guard links[link.key] === link else {
                    return settle(link, .failed, detail: "its pane closed while \(address) attached")
                }
                guard let delay = delays.popFirst() else {
                    settle(link, .failed, detail: "\(address) did not attach")
                    Log.warning("\(link.pane): server terminal \(address) did not attach: \(error)", category: .surface)
                    if isReattach { withheld.insert(target) } else { end(target, by: .agent) }
                    return ended(link, TerminalEnding(reason: "unattached"))
                }
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            }
        }
    }

    private static let goneKinds: Set<String> = ["finished", "not_found"]

    // The app's `zen.parent` is a pane token. The server's is the parent's address as the child's machine names it
    // when they share a machine, and otherwise its machine's server id, which a rename keeps, and its terminal.
    static func parentLabel(of parent: String, forChildOn child: String?, id: (String?) -> String?) -> String? {
        let machine = TerminalAddress.machine(of: parent)
        let terminal = machine.map { String(parent.dropFirst($0.count + 1)) } ?? parent
        if machine == child { return terminal }
        return id(machine).map { "\($0)/\(terminal)" }
    }

    /// The address here of the terminal a `zen.parent` or `zen.place` label on the terminal at `child` names: bare
    /// beside it, or its machine's server id and its terminal across machines. Nil for a server id no machine has here.
    public func address(labeled label: String, besideTerminalAt child: String) -> String? {
        TerminalAddress.labeled(label, besideTerminalAt: child, name: machineName(ofServer:))
    }

    private func serverID(of machine: String?) -> String? {
        guard let machine else { return connection.coreID }
        return listed(machine)?.id
    }

    private func machineName(ofServer id: String) -> String?? {
        if id == connection.coreID { return .some(nil) }
        return listed(id).map { .some($0.name) } ?? nil
    }

    // Returns the labels the pane asks its terminal to take, as the server holds them.
    private func deliver(
        _ labels: [String: String], at address: String, to link: ServerTerminalLink
    ) -> [String: String] {
        guard let surface = link.surface, let delegate = surface.delegate else { return [:] }
        var shown = labels
        let parent = labels[ServerLabel.parent].flatMap { self.address(labeled: $0, besideTerminalAt: address) }
        shown[ServerLabel.parent] = parent.flatMap { parent in links.values.first { $0.address == parent }?.token }
        awaitingParent.set(link, waitingOn: shown[ServerLabel.parent] == nil ? parent : nil, labels: labels)
        var missing = delegate.surface(surface, reattachedWithLabels: shown)
        let token = missing[ServerLabel.parent]
        missing[ServerLabel.parent] = token.flatMap { token in links.values.first { $0.token == token }?.address }
            .flatMap { Self.parentLabel(of: $0, forChildOn: TerminalAddress.machine(of: address), id: serverID(of:)) }
        awaitingParentPane.set(link, waitingOn: missing[ServerLabel.parent] == nil ? token : nil, labels: labels)
        if token != nil, missing[ServerLabel.parent] == nil { return [:] }
        return missing
    }

    private func resolveChildren(of address: String, token: String?) {
        for (child, labels) in awaitingParent.take(address) where links[child.key] === child {
            if let at = child.address { _ = deliver(labels, at: at, to: child) }
        }
        let waiting = token.map { awaitingParentPane.take($0) } ?? []
        for (child, _) in waiting where links[child.key] === child {
            if let at = child.address { Task { await reloadLabels(of: at, in: child) } }
        }
    }

    // After the attach, since another machine's terminal can be out of reach until long after the relaunch.
    private func reloadLabels(of address: String, in link: ServerTerminalLink) async {
        var attempt = 0
        while links[link.key] === link, link.address == address {
            do {
                if labelReadsToDropForTesting > 0 {
                    labelReadsToDropForTesting -= 1
                    throw ServerError.disconnected
                }
                let labels = try await connection.terminal(address).labels
                let missing = deliver(labels, at: address, to: link)
                guard !missing.isEmpty else { return }
                try await connection.label(address, missing)
                _ = deliver(labels.merging(missing) { $1 }, at: address, to: link)
                return
            } catch let error as ServerError where Self.isWaitedOut(error) {
                let delay = attachRetryDelays[min(attempt, attachRetryDelays.count - 1)]
                attempt += 1
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                await reconnect(within: delay)
            } catch {
                return Log.warning("labels of \(address) not read or set: \(error)", category: .surface)
            }
        }
    }

    // The pane's surface already started on the external backend, so it cannot fall back to running directly.
    private func run(_ replacement: Replacement, inPlaceOf gone: String, in link: ServerTerminalLink) async
        -> ServerTerminal?
    {
        Log.info("\(link.pane): server terminal \(gone) is gone, starting a fresh one", category: .surface)
        let request = replacement.request
        var delays = attachRetryDelays[...]
        var linkDownAttempt = 0
        while true {
            guard links[link.key] === link else {
                settle(link, .failed, detail: "its pane closed while \(gone) attached")
                return nil
            }
            do {
                let terminal: ServerTerminal
                let stranded = try await strandedRun(of: request)
                if let stranded {
                    terminal = stranded
                } else {
                    terminal = try await connection.run(request)
                }
                guard links[link.key] === link, let surface = link.surface else {
                    settle(link, .failed, detail: "its pane closed before \(terminal.address) attached")
                    if !link.isDetached { endOwned(terminal.address, by: closer(of: link, link.surface)) }
                    return nil
                }
                link.dropUnsentInput()
                link.address = terminal.address
                if stranded == nil { replacement.didStart() }
                resolveChildren(of: terminal.address, token: link.token)
                onAddressesChanged?()
                report(foregrounds[terminal.address], to: surface)
                return terminal
            } catch let error as ServerError where Self.isLinkDown(error) {
                await waitOutLinkDown(link, attempt: &linkDownAttempt)
            } catch ServerError.refused(kind: "unavailable", _, _) where !delays.isEmpty {
                let delay = delays.removeFirst()
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            } catch {
                settle(link, .failed, detail: "no fresh terminal started in place of \(gone): \(error)")
                Log.warning(
                    "\(link.pane): no fresh server terminal started in place of \(gone): \(error)", category: .surface)
                ended(link, TerminalEnding(reason: "unattached"))
                return nil
            }
        }
    }

    // A run whose reply the link dropped still started its terminal, and running again would start a second one.
    private func strandedRun(of request: TerminalRunRequest) async throws -> ServerTerminal? {
        guard let pane = request.labels[ServerLabel.pane] else { return nil }
        return try await connection.terminals(labels: [ServerLabel.pane: pane]).first {
            $0.isLive && !isShowing($0.address)
        }
    }

    private func waitOutLinkDown(_ link: ServerTerminalLink, attempt: inout Int) async {
        link.linkDropped()
        let delays = attachRetryDelays
        let delay = delays[min(attempt, delays.count - 1)]
        attempt += 1
        try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
        await reconnect(within: delay)
    }

    // A program that ends before its pane attaches leaves its text, which the pane shows above its ending.
    private func finishedBeforeAttach(_ address: String, in link: ServerTerminalLink) async {
        let read = try? await connection.read(address, lines: Self.attachHistory).text
        let left = read.map { String($0.reversed().drop { $0.isWhitespace }.reversed()) }
        let record = try? await connection.terminal(address)
        guard links[link.key] === link else { return }
        if let left, !left.isEmpty { await link.show(Data(left.replacingOccurrences(of: "\n", with: "\r\n").utf8)) }
        ended(link, record?.ending(or: "finished") ?? TerminalEnding(reason: "finished"))
    }

    // Every waiting pane's attach loop lands here, so one connect per delay serves them all.
    private func reconnect(within delay: TimeInterval) async {
        let now = Date()
        if let last = lastReconnect, now.timeIntervalSince(last) < delay { return }
        lastReconnect = now
        try? await connection.connect()
    }

    // A lost link, and a kept terminal the server is still starting a program in.
    private static func isWaitedOut(_ error: ServerError) -> Bool {
        if case .refused(kind: "unavailable", _, _) = error { return true }
        return isLinkDown(error)
    }

    // Setting a label twice changes nothing, so one whose answer never came is sent again.
    static func canResendLabels(after error: ServerError) -> Bool {
        if case .timedOut = error { return true }
        return isWaitedOut(error)
    }

    private static func isLinkDown(_ error: ServerError) -> Bool {
        switch error {
        case .disconnected, .launchFailed: return true
        default: return false
        }
    }

    func linkForTesting(of surface: TerminalSurface) -> ServerTerminalLink? { links[ObjectIdentifier(surface)] }

    func linkStateChanged(_ link: ServerTerminalLink, _ state: TerminalLinkState) {
        guard links[link.key] === link, let surface = link.surface else { return }
        report(state, to: surface)
    }

    func sizeOwnerChanged(_ link: ServerTerminalLink, to setter: SizeSetter?) {
        guard links[link.key] === link, let surface = link.surface else { return }
        let owner: TerminalSizeOwner? =
            switch setter {
            case .machine(let id):
                switch machineName(ofServer: id) {
                case .some(.some(let name)): .machine(name)
                case .some(.none): .anotherWindow
                case .none: .anotherMachine
                }
            case .unknownMachine: .anotherMachine
            case .thisViewer, .nobody, nil: nil
            }
        guard surface.sizeOwner != owner else { return }
        surface.sizeOwner = owner
        surface.delegate?.surface(surface, sizeOwnerDidChange: owner)
    }

    private func report(_ state: TerminalLinkState, to surface: GhosttySurface) {
        surface.linkState = state
        surface.delegate?.surface(surface, linkStateDidChange: state)
    }

    func terminated(_ link: ServerTerminalLink, by closer: TerminalCloser) {
        link.closer = closer
        let attachment = link.end()
        attachment?.detach()
        forget(link)
        guard !isDetaching, !link.isDetached, let address = link.address else { return }
        end(address, by: closer)
        terminalEnded(address)
    }

    func terminalEnded(_ address: String) {
        guard let persistent = persistentAddress(ofTerminalAt: address) else { return }
        onTerminalEnded?(persistent)
    }

    func ended(_ link: ServerTerminalLink, _ ending: TerminalEnding) {
        guard links[link.key] === link, let surface = link.surface else { return }
        link.end()
        link.address = nil
        forget(link)
        onAddressesChanged?()
        report(nil, to: surface)
        if surface.linkState != .connected { report(.connected, to: surface) }
        surface.delegate?.surfaceDidExit(surface, code: ending.exitCode)
    }

    private func watchTerminals() {
        guard !watchesTerminals else { return }
        watchesTerminals = true
        connection.watchTerminals(
            ServerConnection.TerminalWatchHandlers(
                onForeground: { [weak self] address, foreground in
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated { self?.foregroundChanged(address, foreground, fromWatch: true) }
                    }
                },
                onStatus: { [weak self] address, status in
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated { self?.statusChanged(address, status, fromWatch: true) }
                    }
                },
                onAwake: { [weak self] address, held in
                    DispatchQueue.main.async { MainActor.assumeIsolated { self?.awakeChanged(address, held) } }
                },
                onFinished: { [weak self] address in
                    DispatchQueue.main.async { MainActor.assumeIsolated { self?.terminalEnded(address) } }
                },
                onLabels: { [weak self] address, labels in
                    DispatchQueue.main.async { MainActor.assumeIsolated { self?.labelsChanged(address, labels) } }
                },
                onAppearance: { [weak self] in
                    DispatchQueue.main.async { MainActor.assumeIsolated { self?.onTerminalsAppeared?() } }
                },
                onDocument: { [weak self] change in
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated { self?.onDocumentChanged?(DocumentChange(change)) }
                    }
                },
                onMissed: { [weak self] in
                    DispatchQueue.main.async { MainActor.assumeIsolated { self?.onDocumentsMissed?() } }
                },
                onMachines: { [weak self] machines, position in
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated { self?.machinesChanged(machines, at: position) }
                    }
                }))
    }

    func machinesChanged(_ listed: [ServerMachine], at position: UInt64) {
        let machines = listed.map(Machine.init)
        guard self.machines != machines || !hasListedMachines else { return }
        hasListedMachines = true
        let renames = MachineRenames(from: self.machines, to: machines)
        self.machines = machines
        machinesListedAt = position
        follow(renames)
        for link in links.values {
            applyMachineState(to: link)
            if let owner = link.sizeOwner { sizeOwnerChanged(link, to: owner) }
        }
        onMachinesChanged?()
        if !renames.isEmpty { onAddressesChanged?() }
    }

    // The server ends the old address and announces the new one before the rename, so the new one's foreground is
    // cached but never reached the link, which still had the old address.
    private func follow(_ renames: MachineRenames) {
        guard !renames.isEmpty else { return }
        foregrounds = renames.renamingKeys(foregrounds)
        programStatuses = renames.renamingKeys(programStatuses)
        statusWatchEpoch = renames.renamingKeys(statusWatchEpoch)
        foregroundWatchEpoch = renames.renamingKeys(foregroundWatchEpoch)
        awaitingParent.renameParents { renames.renamed($0) }
        for link in links.values {
            guard let address = link.address.flatMap(renames.renamed) else { continue }
            link.address = address
            if let surface = link.surface { report(foregrounds[address], to: surface) }
            reportPreAttachStatus(at: address, to: link)
        }
    }

    func foregroundForTesting(_ address: String) -> TerminalForeground? { foregrounds[address] }

    private func applyMachineState(to link: ServerTerminalLink) {
        switch link.address.flatMap({ Self.paneMachineState(for: $0, in: machines) }) {
        case .wentOffline(let machine): link.machineWentOffline(machine, at: machinesListedAt)
        case .cameBack: link.machineCameBack()
        case nil: break
        }
    }

    enum PaneMachineState: Equatable {
        case wentOffline(String)
        case cameBack
    }

    // Connecting changes nothing: a pane stays offline until its machine connects.
    static func paneMachineState(for address: String, in machines: [Machine]) -> PaneMachineState? {
        guard let name = TerminalAddress.machine(of: address) else { return nil }
        switch machines.first(where: { $0.name == name })?.state {
        case let state? where state.isOffline: return .wentOffline(name)
        case .connected: return .cameBack
        default: return nil
        }
    }

    func noteLiveTerminal(_ terminal: ServerTerminal, at address: String, ifWatchUnchangedSince snapshotEpoch: UInt64) {
        if let foreground = terminal.foreground, (foregroundWatchEpoch[address] ?? 0) <= snapshotEpoch {
            foregroundChanged(address, foreground)
        }
        if (statusWatchEpoch[address] ?? 0) <= snapshotEpoch {
            let status =
                terminal.status != nil || terminal.turn > 0
                ? ServerProgramStatus(report: terminal.status, turn: terminal.turn) : nil
            statusChanged(address, status)
        }
    }

    func statusChanged(_ address: String, _ status: ServerProgramStatus?, fromWatch: Bool = false) {
        if fromWatch {
            watchEpoch += 1
            statusWatchEpoch[address] = watchEpoch
        }
        let record = status.map(TerminalStatusRecord.init)
        guard programStatuses[address] != record else { return }
        programStatuses[address] = record
        for link in links.values where link.address == address {
            reportPreAttachStatus(at: address, to: link)
        }
        onProgramStatusesChanged?()
    }

    private func reportPreAttachStatus(at address: String, to link: ServerTerminalLink) {
        guard !link.isStreamUp, let surface = link.surface else { return }
        if let status = programStatuses[address]?.status {
            link.reportedPreAttachStatus = true
            surface.delegate?.surface(surface, programStatusDidChange: status)
        } else if link.reportedPreAttachStatus {
            surface.delegate?.surface(surface, programStatusDidChange: nil)
            if foregrounds[address]?.shell == true { clearPreAttachAgent(of: link) }
        }
    }

    private func clearPreAttachAgent(of link: ServerTerminalLink) {
        guard link.reportedPreAttachStatus, let surface = link.surface else { return }
        link.reportedPreAttachStatus = false
        surface.delegate?.surface(surface, programStatusDidChange: nil)
        surface.delegate?.surface(surface, commandDidFinish: TerminalCommandResult(exitCode: 0, duration: 0))
    }

    func labelsChanged(_ address: String, _ labels: [String: String]) {
        for link in links.values where link.address == address {
            if let surface = link.surface { surface.delegate?.surface(surface, labelsDidChange: labels) }
        }
    }

    func awakeChanged(_ address: String, _ held: Bool) {
        guard awakeHolds.contains(address) != held else { return }
        if held { awakeHolds.insert(address) } else { awakeHolds.remove(address) }
        onAwakeHoldsChanged?()
    }

    func foregroundChanged(_ address: String, _ foreground: TerminalForeground?, fromWatch: Bool = false) {
        if fromWatch {
            watchEpoch += 1
            foregroundWatchEpoch[address] = watchEpoch
        }
        foregrounds[address] = foreground
        for link in links.values where link.address == address {
            if let surface = link.surface { report(foreground, to: surface) }
            if !link.isStreamUp, foreground?.shell == true, programStatuses[address]?.status == nil {
                clearPreAttachAgent(of: link)
            }
        }
    }

    private func report(_ foreground: TerminalForeground?, to surface: GhosttySurface) {
        surface.reportForeground(foreground.map(ForegroundProgram.init))
    }

    func interrupt(_ address: String, _ done: @escaping (Bool) -> Void) {
        Task { [connection] in
            do {
                try await connection.interrupt(address, caller: nil)
                done(true)
            } catch {
                Log.warning("server terminal \(address) not interrupted: \(error)", category: .surface)
                done(false)
            }
        }
    }

    private static func pane(_ labels: [String: String]) -> String {
        labels[ServerLabel.pane].map { "pane \($0)" } ?? "a terminal with no pane"
    }

    private func settle(_ link: ServerTerminalLink, _ outcome: RelaunchOutcome, detail: String) {
        guard link.awaitsRelaunchOutcome else { return }
        link.awaitsRelaunchOutcome = false
        settle(outcome, pane: link.pane, detail: detail)
    }

    private func settle(_ outcome: RelaunchOutcome, pane: String, detail: String) {
        relaunching -= 1
        relaunched[outcome, default: 0] += 1
        Log.info("relaunch: \(pane) \(outcome.rawValue): \(detail)", category: .surface)
        guard relaunching == 0 else { return }
        let summary = RelaunchOutcome.allCases.map { "\(relaunched[$0, default: 0]) \($0.rawValue)" }
        Log.info("relaunch: \(summary.joined(separator: ", "))", category: .surface)
        relaunched = [:]
    }

    private enum RelaunchOutcome: String, CaseIterable {
        case reattached
        case fresh = "started fresh"
        case direct = "ran directly"
        case closed
        case failed
    }

    // A pane closed before its surface started never reached its link, so the surface holds who closed it.
    private func closer(of link: ServerTerminalLink, _ surface: GhosttySurface?) -> TerminalCloser {
        link.closer ?? surface?.closer ?? .agent
    }

    private func forget(_ link: ServerTerminalLink) {
        link.finishWaitingForAddress()
        if links[link.key] === link { links[link.key] = nil }
    }

    /// Ends the program of the terminal at `address`, telling its server whether a person closed it. Does nothing
    /// after `detachAll`.
    public func end(_ address: String, by closer: TerminalCloser) {
        guard !isDetaching else { return }
        endOwned(address, by: closer)
    }

    // A pane closed before a detach still owns the terminal its late run starts, so that one ends after the detach too.
    private func endOwned(_ address: String, by closer: TerminalCloser) {
        let key = terminalKey(address)
        withheld.insert(key)
        unsettled += 1
        Task {
            if await (killForTesting ?? kill)(key, closer) { withheld.remove(key) }
            settled()
        }
    }

    private func settled() {
        unsettled -= 1
        guard unsettled == 0 else { return }
        let waiters = settleWaiters
        settleWaiters = [:]
        for waiter in waiters.values { waiter.resume() }
    }

    /// Returns once every run this app started has landed and every terminal it is ending has answered, or after
    /// `timeout`, whichever is first.
    public func settleEnds(within timeout: TimeInterval) async {
        guard unsettled > 0 else { return }
        let id = UUID()
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            settleWaiters[id] = done
            Task {
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                settleWaiters.removeValue(forKey: id)?.resume()
            }
        }
    }

    var killForTesting: ((String, TerminalCloser) async -> Bool)?

    // A run names its machine by id, or by name from a caller that has only the name.
    private func listed(_ machine: String) -> Machine? { machines.first { $0.id == machine || $0.name == machine } }

    // Another machine's terminal by that machine's id, which a rename keeps and the server takes in place of its name.
    func terminalKey(_ address: String) -> String {
        guard let slash = address.firstIndex(of: "/"),
            let machine = machines.first(where: { $0.name == address[..<slash] })
        else { return address }
        return machine.id + address[slash...]
    }

    /// Ends the program of every live terminal of this session on this machine for good, kept ones included, also
    /// after `detachAll`. Returns once the server answered for each, or after `timeout`, when some may still run.
    public func endEveryTerminal(by closer: TerminalCloser, within timeout: TimeInterval) async {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            var isDone = false
            func finish() {
                guard !isDone else { return }
                isDone = true
                done.resume()
            }
            Task {
                if let live = try? await liveTerminals() {
                    await withTaskGroup(of: Void.self) { group in
                        for terminal in live { group.addTask { _ = await self.kill(terminal.address, closer) } }
                    }
                }
                finish()
            }
            Task {
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                finish()
            }
        }
    }

    // False when no server ended it, so the program may still run.
    private func kill(_ address: String, _ closer: TerminalCloser) async -> Bool {
        var delays = Self.killRetryDelays[...]
        while true {
            do {
                _ = try await connection.kill(address, caller: nil, byUser: closer == .user)
                return true
            } catch {
                let course = Self.killCourse(after: error)
                if course == .ended { return true }
                guard course == .retry, let delay = delays.popFirst() else {
                    Log.warning("server terminal \(address) not ended: \(error)", category: .surface)
                    return false
                }
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            }
        }
    }

    enum KillCourse {
        case ended
        case retry
        case mayStillRun
    }

    // `unavailable` is a terminal the server knows and cannot reach, so its program was not told to end.
    static func killCourse(after error: Error) -> KillCourse {
        switch error {
        case ServerError.disconnected, ServerError.refused(kind: "unavailable", _, _): .retry
        case ServerError.refused: .ended
        default: .mayStillRun
        }
    }
}
