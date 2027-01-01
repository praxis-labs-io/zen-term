import AppLog
import Foundation

/// The app's one connection to zen-server: RPC on channel 0 and a byte stream per attached terminal.
/// Every call does its I/O off the main thread. A dropped connection reconnects and reattaches what was attached.
public final class ServerConnection: @unchecked Sendable {
    public static let generation: UInt32 = 1

    private struct PendingCall {
        let continuation: CheckedContinuation<Data, Error>
        let onResult: ((Data) -> Void)?
    }

    /// Where the server this connection reaches lives.
    public let endpoint: ServerEndpoint
    private let generation: UInt32
    private let restartsServer: Bool
    private let reconnectDelays: [TimeInterval]
    private let opens = DispatchQueue(label: "zenterm.server.connection.open")
    private let lock = NSLock()
    private var link: ServerLink?
    private var openings: [ObjectIdentifier: ServerLink] = [:]
    private var failure: ServerError?
    private var nextID = 1
    private var pending: [Int: PendingCall] = [:]
    private var attachments: [ObjectIdentifier: ServerAttachment] = [:]
    private var channels: [UInt32: ServerAttachment] = [:]
    private var restarting: Set<ObjectIdentifier> = []
    private var terminalWatch: TerminalWatch?
    private var watchedLink: ServerLink?
    private var watchChannel: UInt32?
    // zen-server opens an event channel before its subscribe reply, so its first frames can arrive ahead of the reply.
    private var earlyWatchFrames: [(frame: ServerFrame, position: UInt64)]?
    private var framesRead: UInt64 = 0
    private var isClosed = false
    private var isStopping = false
    private var linkEndWaiters: [CheckedContinuation<Bool, Never>] = []
    private let executableOf: @Sendable (Int32) -> RunningExecutable
    private var command: Process?
    // The three below are touched only on `opens`.
    private var hasCheckedSkew = false
    private var hasRestarted = false
    private var hasRestartedCore = false
    private var hasConnected = false
    private var core: String?
    private var coreName: String?
    private var machineFacts: ServerMachineFacts?
    private var holdsInput = false
    private let machinePoll: MachinePoll
    private let callTimer: CallTimer

    typealias CallTimer = @Sendable (TimeInterval, @escaping @Sendable () -> Void) -> Void

    /// With `restartsServer` false, `connect` never restarts the session's server: a one-shot client must not end the
    /// panes of an app that runs another build.
    public convenience init(endpoint: ServerEndpoint, restartsServer: Bool = true) {
        self.init(endpoint: endpoint, generation: Self.generation, restartsServer: restartsServer)
    }

    init(
        endpoint: ServerEndpoint, generation: UInt32, restartsServer: Bool = true,
        reconnectDelays: [TimeInterval] = [0.1, 0.25, 0.5, 1, 2, 5],
        executableOf: @escaping @Sendable (Int32) -> RunningExecutable = { RunningExecutable(of: $0) },
        machinePoll: MachinePoll = MachinePoll(),
        callTimer: @escaping CallTimer = { seconds, fire in
            DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { fire() }
        }
    ) {
        self.endpoint = endpoint
        self.generation = generation
        self.restartsServer = restartsServer
        self.reconnectDelays = reconnectDelays
        self.executableOf = executableOf
        self.machinePoll = machinePoll
        self.callTimer = callTimer
    }

    deinit {
        close()
    }

    /// The id of the server's state store from its last hello: new when the store is wiped or turns up on another
    /// machine. Nil before the first connect.
    public var coreID: String? {
        lock.withLock { core }
    }

    /// The name this machine's server calls itself, the hostname unless set, from its last hello. Nil before the first
    /// connect.
    public var machineName: String? {
        lock.withLock { coreName }
    }

    /// How many stream frames this connection has read: an event and an output frame compare in the server's order.
    public var streamPosition: UInt64 {
        lock.withLock { framesRead }
    }

    /// This machine's facts from the server's last hello. Nil before the first connect.
    public var facts: ServerMachineFacts? {
        lock.withLock { machineFacts }
    }

    /// Whether the server's last hello says it holds keys typed into a pane on another machine while that machine's
    /// line is down, and sends them when the pane reattaches. False before the first connect.
    public var holdsInputAcrossMachineDrops: Bool {
        lock.withLock { holdsInput }
    }

    func setHoldsInputForTesting(_ holds: Bool) {
        lock.withLock { holdsInput = holds }
    }

    static func holdsInput(hello: [String: Any]) -> Bool {
        (hello["features"] as? [String])?.contains("held_input") ?? false
    }

    /// Says hello, starting the session's server if none runs; does nothing while connected. Unless `restartsServer` is
    /// false, restarts a server that is not `endpoint.executable`'s or speaks another generation. Throws
    /// `unsupportedGeneration` for a server it cannot speak to, and `launchFailed` when `hc connect` gives no hello in time.
    public func connect() async throws {
        let (connected, stored) = lock.withLock { (link != nil, failure) }
        if let stored { throw stored }
        if connected { return }
        if restartsServer { await onOpens { self.restartIfSkewed() } }
        do {
            _ = try install(try await openLink())
        } catch let error as ServerError {
            guard restartsServer, case .unsupportedGeneration = error else { throw error }
            let restarted = await onOpens { self.restartForGeneration(because: error.localizedDescription) }
            if lock.withLock({ link != nil }) { return }
            guard restarted else { throw error }
            _ = try install(try await openLink())
        }
    }

    // Another launch's restart can put this app's generation out of reach later, and restarting back would end that app's panes.
    private func restartForGeneration(because reason: String) -> Bool {
        guard !lock.withLock({ hasConnected }) else { return false }
        restartOnce(because: reason)
        return hasRestartedCore
    }

    private func onOpens<Result: Sendable>(_ work: @escaping @Sendable () -> Result) async -> Result {
        await withCheckedContinuation { continuation in opens.async { continuation.resume(returning: work()) } }
    }

    private func restartIfSkewed() {
        guard !hasCheckedSkew, !lock.withLock({ isClosed }) else { return }
        hasCheckedSkew = true
        do {
            let status = try endpoint.status(onLaunch: holdCommand)
            guard let skew = try endpoint.skew(of: status, executableOf: executableOf) else { return }
            restartOnce(because: "\(skew)")
        } catch {
            guard !lock.withLock({ isClosed }) else { return }
            Log.warning(
                "server session \(sessionName) not checked against the bundled server: \(error.localizedDescription)",
                category: .server)
        }
    }

    private func restartOnce(because reason: String) {
        guard !hasRestarted, !lock.withLock({ isClosed }) else { return }
        hasRestarted = true
        do {
            let core = try endpoint.restart(onLaunch: holdCommand)
            hasRestartedCore = true
            Log.info(
                "server session \(sessionName) restarted onto the bundled server, core pid \(core.pid): \(reason)",
                category: .server)
        } catch {
            guard !lock.withLock({ isClosed }) else { return }
            Log.error(
                "server session \(sessionName) did not restart: \(error.localizedDescription)", category: .server)
        }
    }

    private var sessionName: String { endpoint.session ?? "default" }

    private func holdCommand(_ process: Process) {
        let closed = lock.withLock {
            command = process
            return isClosed
        }
        if closed { process.terminate() }
    }

    /// Ends the connection. Pending calls throw `closed`, attachments stop receiving, and programs keep running.
    public func close() {
        let (closing, failed) = lock.withLock {
            isClosed = true
            let closing = [link] + Array(openings.values)
            let failed = pending
            if command?.isRunning == true { command?.terminate() }
            command = nil
            link = nil
            openings = [:]
            pending = [:]
            attachments = [:]
            channels = [:]
            terminalWatch = nil
            watchedLink = nil
            watchChannel = nil
            earlyWatchFrames = nil
            return (closing, failed)
        }
        for call in failed.values { call.continuation.resume(throwing: ServerError.closed) }
        for link in closing { link?.close() }
        for waiter in lock.withLock({ takeLinkEndWaiters() }) { waiter.resume(returning: false) }
    }

    /// Stops the session's server over this connection, waits for it to exit, then closes the connection for good.
    /// Needs `hc` only to connect. Throws `closed` on a closed connection, what `connect` throws, or `stopFailed`
    /// when the server refuses the stop or has not exited within `timeout`, counted from the call.
    public func stopServer(within timeout: TimeInterval) async throws {
        guard !lock.withLock({ isClosed }) else { throw ServerError.closed }
        let deadline = DispatchWorkItem { [weak self] in self?.close() }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: deadline)
        defer {
            deadline.cancel()
            close()
        }
        let expired = ServerError.stopFailed(detail: "the server did not exit within \(timeout) seconds")
        do {
            try await connect()
        } catch ServerError.closed {
            throw expired
        }
        lock.withLock { isStopping = true }
        do {
            _ = try await call("server.stop", [:])
        } catch ServerError.closed {
            throw expired
        } catch {
            lock.withLock { isStopping = false }
            throw ServerError.stopFailed(detail: "\(error)")
        }
        guard await linkEnd() else { throw expired }
    }

    /// Runs the request's program and answers with its terminal, and with how its first task went when it had one.
    public func run(_ request: TerminalRunRequest) async throws -> ServerTerminal {
        try await call("terminal.run", request.params, as: ServerTerminal.self)
    }

    /// Live terminals carrying every one of `labels`, and with `includingFinished` the finished ones the server
    /// still holds a record of.
    public func terminals(labels: [String: String] = [:], includingFinished: Bool = false) async throws
        -> [ServerTerminal]
    {
        struct Listing: Decodable { let terminals: [ServerTerminal] }
        let params: [String: Any] = ["labels": labels, "all": includingFinished]
        return try await call("terminal.list", params, as: Listing.self).terminals
    }

    /// Every terminal the server's event snapshot holds: its own, and each added machine's as last seen, which
    /// `terminals()` leaves out while that machine is not connected. Closes the subscription it opens to read them.
    public func watchedTerminals() async throws -> [ServerTerminal] {
        try await watchedSnapshot().terminals
    }

    /// The server's in-memory event snapshot: its own live and finished terminals, each added machine's last-seen
    /// terminals, and the added machines when the server includes them. Closes the subscription it opens to read them.
    public func watchedSnapshot() async throws -> ServerSnapshot {
        let reply = try await call("events.subscribe", [:]) { [weak self] result in
            guard let reply = try? JSONSerialization.jsonObject(with: result) as? [String: Any],
                let channel = (reply["channel"] as? NSNumber)?.uint32Value
            else { return }
            self?.send(ServerFrame(channel: channel, kind: .close))
        }
        return try ServerSnapshot.decode(from: reply)
    }

    public func terminal(_ address: String) async throws -> ServerTerminal {
        try await call("terminal.get", ["terminal": address], as: ServerTerminal.self)
    }

    /// Sets `labels` on the terminal at `address`, keeping its other labels. An empty value removes that label.
    public func label(_ address: String, _ labels: [String: String]) async throws {
        _ = try await call("terminal.label", ["terminal": address, "labels": labels])
    }

    /// The terminal's screen and up to `lines` of history above it as plain text, also after its program ended.
    /// With `lines`, `fullScreen` when a full-screen program is showing, which leaves blank rows it did not draw on.
    public func read(_ address: String, lines: Int) async throws -> (text: String, fullScreen: Bool) {
        struct Read: Decodable { let text: String, how: String? }
        let read = try await call("terminal.read", ["terminal": address, "lines": lines], as: Read.self)
        return (read.text, lines > 0 && (read.how == "stitched" || read.how == "screen"))
    }

    /// The terminal's text from the row its last task or send with Enter went in on. `truncated` when that row is no
    /// longer readable, so the text starts at the oldest row kept or the screen showing.
    public func readSinceTask(_ address: String) async throws -> (text: String, truncated: Bool) {
        struct Read: Decodable { let text: String, truncated: Bool? }
        let read = try await call("terminal.read", ["terminal": address, "since": "task"], as: Read.self)
        return (read.text, read.truncated == true)
    }

    /// Pastes the request's text into the terminal at `address`. Answers `queued` when the server holds it for a
    /// person, and with a wait, how the turn it started ended.
    public func send(_ request: TerminalSendRequest, to address: String) async throws -> (
        queued: Bool, wait: ServerWait?
    ) {
        struct Sent: Decodable { let queued: Bool?, wait: ServerWait? }
        let sent = try await call("terminal.send", request.params(to: address), as: Sent.self)
        return (sent.queued == true, sent.wait)
    }

    /// Presses `keys`, named as `enter`, `esc` or `ctrl+c`, in the terminal at `address`. Refuses a program blocked
    /// on its person unless `force`, or unless `caller` is its parent and it asks a question.
    public func press(_ keys: [String], in address: String, force: Bool, caller: String?) async throws {
        var params: [String: Any] = ["terminal": address, "keys": keys, "force": force]
        params["caller"] = caller
        _ = try await call("terminal.keys", params)
    }

    /// Waits up to `seconds` until the terminal at `address` stops working, exits or prints `output`, or with
    /// `children` (`any` or `all`), on the children of `address`, by default the caller's. A message to `caller` ends
    /// it too.
    /// `fromStart` matches `output` against what the program printed before the wait began too.
    public func wait(
        on address: String?, children: String? = nil, output: String? = nil, fromStart: Bool = false,
        anyMessage: Bool = false, seconds: Int, caller: String?
    ) async throws -> ServerWait {
        var params: [String: Any] = ["timeout": Double(seconds)]
        params["terminal"] = address
        params["children"] = children
        params["output"] = output
        if fromStart { params["from_start"] = true }
        if anyMessage { params["any_message"] = true }
        params["caller"] = caller
        return try await call("terminal.wait", params, as: ServerWait.self)
    }

    /// Ends the terminal's program (hangup, then terminate, then kill) and returns its final record. When `caller` is
    /// its parent, the server counts the exit as seen, so the parent's `--children any` wait does not answer with it.
    /// `byUser`: a person closed its pane, so the record and the parent's note say the user ended it.
    public func kill(_ address: String, caller: String?, byUser: Bool) async throws -> ServerTerminal {
        var params: [String: Any] = ["terminal": address, "by_user": byUser]
        params["caller"] = caller
        return try await call("terminal.kill", params, as: ServerTerminal.self)
    }

    /// Lets the live terminal at `address` keep running after its parent's program ends, and returns its record. It
    /// stays its parent's child. A server older than the call refuses `unknown_method`, or `needs_update` for an added
    /// machine's.
    public func outliveParent(_ address: String) async throws -> ServerTerminal {
        try await call("terminal.outlive_parent", ["terminal": address], as: ServerTerminal.self)
    }

    /// Ends the live terminal at `address` when its parent's program ends, which undoes `outliveParent`, and returns its
    /// record. Refuses `unavailable` when it has no running parent, and as `outliveParent` does on an older server.
    public func endWithParent(_ address: String) async throws -> ServerTerminal {
        try await call("terminal.end_with_parent", ["terminal": address], as: ServerTerminal.self)
    }

    /// Tells the server a person quit the app the terminal's program launched, so an exit within its window records
    /// `quit`. Returns the terminal's record. Throws `finished` when the program already ended.
    public func userQuit(_ address: String) async throws -> ServerTerminal {
        try await call("terminal.user_quit", ["terminal": address], as: ServerTerminal.self)
    }

    /// Holds the terminal's machine from idle sleep while it runs, for `seconds` when given, and answers what holds
    /// that machine awake. Throws `refused` below the battery stop and on any machine but a Mac.
    public func holdAwake(_ address: String, for seconds: Int?) async throws -> ServerAwake {
        var params: [String: Any] = ["terminal": address]
        params["duration"] = seconds
        return try await call("awake.on", params, as: ServerAwake.self)
    }

    /// Ends the terminal's hold and answers what still holds its machine awake.
    public func endAwake(_ address: String) async throws -> ServerAwake {
        try await call("awake.off", ["terminal": address], as: ServerAwake.self)
    }

    /// Ends every hold on machine `machine` (nil: the server's own) and answers what still holds it awake.
    public func endAwake(on machine: String?) async throws -> ServerAwake {
        var params: [String: Any] = [:]
        params["on"] = machine
        return try await call("awake.off", params, as: ServerAwake.self)
    }

    /// What holds machine `machine` (nil: the server's own) awake.
    public func awake(on machine: String?) async throws -> ServerAwake {
        var params: [String: Any] = [:]
        params["on"] = machine
        return try await call("awake.status", params, as: ServerAwake.self)
    }

    /// The machines this server has added, with their state and facts.
    @concurrent
    public func machines() async throws -> [ServerMachine] {
        let reply = try await machineList()
        return ServerMachine.list(((try? JSONSerialization.jsonObject(with: reply)) as? [String: Any])?["machines"])
    }

    /// Tells the server, through `app.register`, that this app takes control calls on `socket`, so a terminal on another
    /// machine reaches it through `app.call`.
    @concurrent
    public func registerApp(socket: String) async throws {
        _ = try await call("app.register", ["socket": socket])
    }

    /// The `app.call` reply: the control response line the app at `on` (nil: this server's) wrote for `request`, a
    /// control request as JSON, from the terminal `caller` names here. Waits `timeout` seconds for the app.
    @concurrent
    public func callApp(_ request: Data, from caller: String, on core: String, timeout: TimeInterval) async throws
        -> Data
    {
        struct Relayed: Decodable { let reply: String }
        let object = try JSONSerialization.jsonObject(with: request)
        let params: [String: Any] = ["request": object, "caller": caller, "on": core, "timeout": timeout]
        return Data(try await call("app.call", params, as: Relayed.self).reply.utf8)
    }

    /// The `machine.list` reply as the server sent it: `machines`, each with its state and facts.
    @concurrent
    public func machineList() async throws -> Data {
        try await call("machine.list", [:])
    }

    /// The text of the file at `path` on machine `machine` (nil: the server's own). A relative path starts in that
    /// machine's home when it is another, else in the server's folder.
    @concurrent
    public func readFile(_ path: String, on machine: String?) async throws -> String {
        struct Read: Decodable { let text: String }
        var params: [String: Any] = ["path": path]
        if let machine { params["on"] = machine }
        return try await call("file.read", params, as: Read.self).text
    }

    /// The URL that serves `folder`, an absolute folder on machine `machine` (nil: the server's own), over http on that
    /// machine's 127.0.0.1, ending in `/`. Serving a folder already served answers its URL again.
    @concurrent
    public func serveFolder(_ folder: String, on machine: String?) async throws -> URL {
        struct Served: Decodable { let url: String }
        var params: [String: Any] = ["folder": folder]
        if let machine { params["on"] = machine }
        let served = try await call("folder.serve", params, as: Served.self).url
        guard let url = URL(string: served) else { throw ServerError.malformedReply("folder.serve: \(served)") }
        return url
    }

    /// Waits through `folder.watch` for the files of `folder`, served on machine `machine` (nil: the server's own), to
    /// change from `since`, up to `timeout` seconds. Answers the folder's stamp, at once when `since` is nil, and
    /// whether it changed. Throws `not_found` once the folder is no longer served.
    @concurrent
    public func watchFolder(_ folder: String, on machine: String?, since: String?, timeout: TimeInterval) async throws
        -> (stamp: String, changed: Bool)
    {
        struct Watched: Decodable {
            let stamp: String
            let changed: Bool
        }
        var params: [String: Any] = ["folder": folder, "timeout": timeout]
        if let machine { params["on"] = machine }
        if let since { params["since"] = since }
        let watched = try await call("folder.watch", params, as: Watched.self)
        return (watched.stamp, watched.changed)
    }

    /// Stops serving `folder` on machine `machine` (nil: the server's own), closing its port.
    @concurrent
    public func stopServing(_ folder: String, on machine: String?) async throws {
        var params: [String: Any] = ["folder": folder]
        if let machine { params["on"] = machine }
        _ = try await call("folder.stop", params)
    }

    /// Writes `data` to a file named `name` beside the terminal at `address`, on its machine, and returns its path
    /// there. Types nothing. The server takes 8 MB at most.
    @concurrent
    public func put(_ data: Data, named name: String, beside address: String) async throws -> String {
        struct Put: Decodable { let path: String }
        let params: [String: Any] = ["terminal": address, "name": name, "data": data.base64EncodedString()]
        return try await call("terminal.put", params, as: Put.self).path
    }

    /// Runs `argv` without a terminal in `folder` (nil: that machine's home) on machine `machine` (nil: the server's
    /// own), ending it after `timeout` seconds. A nonzero exit or a timeout is a result, not a throw.
    @concurrent
    public func exec(_ argv: [String], in folder: String?, on machine: String?, timeout: TimeInterval) async throws
        -> ServerExecResult
    {
        var params: [String: Any] = ["argv": argv, "timeout": timeout]
        if let folder { params["cwd"] = folder }
        if let machine { params["on"] = machine }
        return try await call("machine.exec", params, as: ServerExecResult.self)
    }

    /// Dials added machine `machine` now unless its line is up, and returns once that dial ends or the server's machine
    /// timeout passes, with the machine's view as JSON: its `state` and the dial's `why`. The dial is ssh in batch mode: it
    /// never logs in or installs. Throws when no machine has the name.
    public func connectMachine(named machine: String) async throws -> Data {
        try await call("machine.connect", ["machine": machine])
    }

    /// This Mac's port carrying loopback `host:port` on added machine `machine` (its name or id), over that machine's
    /// shared ssh login. Throws `ServerError.refused` with `no_login` for a machine with no ssh login to carry it, and
    /// `needs_login` when opening one needs a person.
    @concurrent
    public func forward(_ host: String, port: Int, on machine: String) async throws -> Int {
        struct Forwarded: Decodable { let port: Int }
        let params: [String: Any] = ["machine": machine, "host": host, "port": port]
        return try await call("machine.forward", params, as: Forwarded.self).port
    }

    /// Ends the forward `forward(_:port:on:)` added for `host:port` on `machine`.
    @concurrent
    public func unforward(_ host: String, port: Int, on machine: String) async throws {
        _ = try await call("machine.unforward", ["machine": machine, "host": host, "port": port])
    }

    /// Sends the terminal's program the server's stop key: Esc to one that reports status, else Ctrl-C. Answers
    /// at once instead of watching for an effect. When `caller` is its parent, an exit the key causes sends no note.
    public func interrupt(_ address: String, caller: String?) async throws {
        var params: [String: Any] = ["terminal": address, "timeout": 0]
        params["caller"] = caller
        _ = try await call("terminal.interrupt", params)
    }

    /// Document `name` on machine `on`, or on this server when nil.
    @concurrent
    public func document(named name: String, on machine: String? = nil) async throws -> ServerDocument {
        let data = try await call("doc.get", Self.document(["name": name], on: machine))
        guard let result = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let version = (result["version"] as? NSNumber)?.uint64Value
        else { throw ServerError.malformedReply(String(decoding: data, as: UTF8.self)) }
        let value = result["value"].flatMap { $0 is NSNull ? nil : $0 }
        let json = try value.map { try JSONSerialization.data(withJSONObject: $0, options: .fragmentsAllowed) }
        return ServerDocument(json: json, version: version)
    }

    /// Writes `json` (nil deletes it) to machine `on`, or this server when nil, if the document is still at `version`,
    /// and returns the new version. A stale version throws `refused` with kind `conflict`.
    @concurrent
    public func setDocument(named name: String, json: Data?, version: UInt64, on machine: String? = nil) async throws
        -> UInt64
    {
        struct Written: Decodable { let version: UInt64 }
        let value = try json.map { try JSONSerialization.jsonObject(with: $0, options: .fragmentsAllowed) } ?? NSNull()
        let params = Self.document(["name": name, "value": value, "version": version], on: machine)
        return try await call("doc.set", params, as: Written.self).version
    }

    private static func document(_ params: [String: Any], on machine: String?) -> [String: Any] {
        guard let machine else { return params }
        return params.merging(["on": machine]) { $1 }
    }

    /// Attaches to a terminal at the viewer's grid size. The first `output` event paints the current screen, after
    /// `history` lines of scrollback. Events arrive in order on a queue of the attachment's own. A viewer attached
    /// with `shown` false never sets the terminal's size until `ServerAttachment.show(true)`.
    public func attach(
        _ address: String, columns: Int, rows: Int, history: Int = 0, display: ViewerDisplay? = nil,
        shown: Bool = true, onEvent: @escaping @Sendable (ServerAttachment.Event) -> Void
    ) async throws -> ServerAttachment {
        let attachment = ServerAttachment(
            connection: self, address: address, columns: columns, rows: rows, display: display, shown: shown,
            onEvent: onEvent)
        try await openChannel(for: attachment, history: history, announce: false)
        return attachment
    }

    /// What `watchTerminals` hands each change to, in order on a queue of its own.
    public struct TerminalWatchHandlers: Sendable {
        /// A terminal's foreground as the server reports it, nil once it has none.
        public var onForeground: @Sendable (_ address: String, _ foreground: TerminalForeground?) -> Void
        /// A terminal's program status, nil once it is gone, lost its program, or never reported or ended a turn.
        public var onStatus: @Sendable (_ address: String, _ status: ServerProgramStatus?) -> Void
        /// Whether a terminal holds its machine awake (`zen awake on`), whenever that changes. False once it is gone.
        public var onAwake: @Sendable (_ address: String, _ held: Bool) -> Void
        /// A terminal's program ended for any reason. Its server never restarts it at that address.
        public var onFinished: @Sendable (_ address: String) -> Void
        /// All of a terminal's labels, when one changes, when it starts or restarts, and when this connection or its
        /// machine's comes back.
        public var onLabels: @Sendable (_ address: String, _ labels: [String: String]) -> Void
        /// A terminal started, restarted or changed labels, or a connection started.
        public var onAppearance: @Sendable () -> Void
        /// A document on this server or an added machine moved to a new version.
        public var onDocument: @Sendable (ServerDocumentChange) -> Void
        /// Events may have been lost, so every document is to be reread: the server sent `missed`, or the watch
        /// subscribed, which a document read just before may have raced.
        public var onMissed: @Sendable () -> Void
        /// Every added machine and its state, in the order added, whenever one changes, with the `streamPosition`
        /// it arrived at. A server that sends no `machine` events is polled with `machine.list` instead.
        public var onMachines: @Sendable (_ machines: [ServerMachine], _ position: UInt64) -> Void

        public init(
            onForeground: @escaping @Sendable (String, TerminalForeground?) -> Void = { _, _ in },
            onStatus: @escaping @Sendable (String, ServerProgramStatus?) -> Void = { _, _ in },
            onAwake: @escaping @Sendable (String, Bool) -> Void = { _, _ in },
            onFinished: @escaping @Sendable (String) -> Void = { _ in },
            onLabels: @escaping @Sendable (String, [String: String]) -> Void = { _, _ in },
            onAppearance: @escaping @Sendable () -> Void = {},
            onDocument: @escaping @Sendable (ServerDocumentChange) -> Void = { _ in },
            onMissed: @escaping @Sendable () -> Void = {},
            onMachines: @escaping @Sendable ([ServerMachine], UInt64) -> Void = { _, _ in }
        ) {
            self.onForeground = onForeground
            self.onStatus = onStatus
            self.onAwake = onAwake
            self.onFinished = onFinished
            self.onLabels = onLabels
            self.onAppearance = onAppearance
            self.onDocument = onDocument
            self.onMissed = onMissed
            self.onMachines = onMachines
        }
    }

    /// Hands `handlers` every terminal's foreground and program status as the server reports them. Each connection,
    /// the first included, starts with every live terminal's, and clears any terminal it no longer lists.
    public func watchTerminals(_ handlers: TerminalWatchHandlers) {
        let (link, replaced): (ServerLink?, UInt32?) = lock.withLock {
            guard !isClosed else { return (nil, nil) }
            defer {
                terminalWatch = TerminalWatch(handlers)
                watchedLink = nil
                watchChannel = nil
            }
            return (self.link, watchChannel)
        }
        if let replaced { send(ServerFrame(channel: replaced, kind: .close)) }
        guard let link else { return }
        Task { await watch(on: link) }
    }

    @discardableResult
    func send(_ frame: ServerFrame) -> Bool {
        guard let link = lock.withLock({ link }) else { return false }
        link.send(frame)
        return true
    }

    func forget(_ attachment: ServerAttachment, channel: UInt32?) {
        lock.withLock {
            attachments[ObjectIdentifier(attachment)] = nil
            if let channel, channels[channel] === attachment { channels[channel] = nil }
        }
    }

    func streamClosed(_ attachment: ServerAttachment, channel: UInt32, _ ending: TerminalEnding) {
        let held = lock.withLock {
            if channels[channel] === attachment { channels[channel] = nil }
            guard attachments[ObjectIdentifier(attachment)] === attachment else { return false }
            attachment.unbind()
            return true
        }
        guard held else {
            attachment.finish(ending)
            return
        }
        Task { [weak self] in
            guard let self else { return }
            let lookup: Result<Bool, Error>
            do {
                lookup = .success(try await terminal(attachment.address).isLive)
            } catch {
                lookup = .failure(error)
            }
            switch Self.course(afterStreamClosed: lookup) {
            case .reattach:
                attachment.announceDetached()
                await awaitRestart(attachment)
            case .leave:
                return
            case .end:
                end(attachment, ending)
            }
        }
    }

    enum StreamClosedCourse: Equatable { case reattach, leave, end }

    // An offline machine answers `unavailable` for its terminals, which still run there and come back with its line.
    static func course(afterStreamClosed lookup: Result<Bool, Error>) -> StreamClosedCourse {
        switch lookup {
        case .success(true): .reattach
        case .success(false): .end
        case .failure(ServerError.disconnected), .failure(ServerError.closed): .leave
        case .failure(ServerError.refused("unavailable", _, _)): .reattach
        case .failure: .end
        }
    }

    static func refusal(_ error: [String: Any]) -> ServerError {
        let data = error["data"] as? [String: Any]
        return .refused(
            kind: data?["kind"] as? String ?? "unknown", message: error["message"] as? String ?? "",
            removed: data?["removed"] as? Bool ?? false)
    }

    private func openChannel(
        for attachment: ServerAttachment, history: Int, announce: Bool, on expected: ServerLink? = nil
    ) async throws {
        let size = attachment.size
        let display = attachment.display
        let shown = attachment.isShown
        var params: [String: Any] = [
            "terminal": attachment.address, "cols": size.columns, "rows": size.rows, "history": history,
            "shown": shown, "resize_notifications": true, "size_owner": true,
        ]
        params["display"] = display?.json
        _ = try await call("terminal.attach", params, on: expected) { [weak self] result in
            guard let self,
                let reply = try? JSONSerialization.jsonObject(with: result) as? [String: Any],
                let channel = (reply["channel"] as? NSNumber)?.uint32Value
            else { return }
            let program = ((reply["terminal"] as? [String: Any])?["pid"] as? NSNumber)?.intValue
            bind(attachment, to: channel, program: program, announce: announce)
            attachment.sendChanges(sinceSize: size, display: display, shown: shown)
        }
    }

    private func bind(_ attachment: ServerAttachment, to channel: UInt32, program: Int?, announce: Bool) {
        let bound = lock.withLock {
            guard !isClosed, attachment.channel == nil, attachment.bind(channel, program: program, announce: announce)
            else {
                return false
            }
            attachments[ObjectIdentifier(attachment)] = attachment
            channels[channel] = attachment
            return true
        }
        if !bound { send(ServerFrame(channel: channel, kind: .close)) }
    }

    @concurrent
    private func call<Result: Decodable>(_ method: String, _ params: [String: Any], as type: Result.Type)
        async throws -> Result
    {
        let data = try await call(method, params)
        do {
            return try JSONDecoder().decode(Result.self, from: data)
        } catch {
            throw ServerError.malformedReply("\(method): \(error)")
        }
    }

    @concurrent
    private func call(
        _ method: String, _ params: [String: Any], on expected: ServerLink? = nil,
        onResult: ((Data) -> Void)? = nil
    ) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            lock.lock()
            guard !isClosed, failure == nil, let link, expected == nil || link === expected else {
                let error = isClosed ? ServerError.closed : failure ?? ServerError.disconnected
                lock.unlock()
                continuation.resume(throwing: error)
                return
            }
            let id = nextID
            nextID += 1
            let request: [String: Any] = ["jsonrpc": "2.0", "id": id, "method": method, "params": params]
            guard JSONSerialization.isValidJSONObject(request),
                let body = try? JSONSerialization.data(withJSONObject: request)
            else {
                lock.unlock()
                continuation.resume(throwing: ServerError.malformedReply("\(method): params are not JSON"))
                return
            }
            guard body.count <= ServerFrame.maxPayload else {
                lock.unlock()
                continuation.resume(throwing: ServerError.oversized(bytes: body.count))
                return
            }
            pending[id] = PendingCall(continuation: continuation, onResult: onResult)
            lock.unlock()
            let seconds = ServerCallDeadline.seconds(for: method, params)
            let expired = ServerError.timedOut(method: method, seconds: seconds)
            callTimer(seconds) { [weak self] in self?.expire(id, expired) }
            link.send(ServerFrame(channel: 0, kind: .data, payload: body))
        }
    }

    private func expire(_ id: Int, _ error: ServerError) {
        lock.withLock { pending.removeValue(forKey: id) }?.continuation.resume(throwing: error)
    }

    private func openLink() async throws -> Opened {
        let link = ServerLink(endpoint: endpoint)
        let generation = generation
        let started = lock.withLock {
            guard !isClosed else { return false }
            openings[ObjectIdentifier(link)] = link
            return true
        }
        guard started else { throw ServerError.closed }
        let began = Date()
        let session = endpoint.session ?? "default"
        let reached: Reached
        do {
            reached = try await withCheckedThrowingContinuation {
                (continuation: CheckedContinuation<Reached, Error>) in
                opens.async {
                    do {
                        let hello = try link.open(generation: generation)
                        let version = hello["version"] as? String ?? "unknown"
                        let elapsed = Int(Date().timeIntervalSince(began) * 1000)
                        continuation.resume(
                            returning: Reached(
                                line: "server session \(session) reached, version \(version), in \(elapsed) ms",
                                core: (hello["core"] as? [String: Any])?["id"] as? String,
                                name: (hello["core"] as? [String: Any])?["name"] as? String,
                                facts: ServerMachineFacts(json: hello),
                                pollsMachines: MachinePoll.isNeeded(hello: hello),
                                holdsInput: Self.holdsInput(hello: hello)))
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
        } catch {
            link.close()
            let closed = lock.withLock {
                openings[ObjectIdentifier(link)] = nil
                return isClosed
            }
            throw closed ? ServerError.closed : error
        }
        lock.withLock { openings[ObjectIdentifier(link)] = nil }
        return Opened(link: link, reached: reached)
    }

    private struct Reached {
        let line: String
        let core: String?
        let name: String?
        let facts: ServerMachineFacts
        let pollsMachines: Bool
        let holdsInput: Bool
    }

    private struct Opened {
        let link: ServerLink
        let reached: Reached
    }

    private func install(_ opened: Opened) throws -> ServerLink {
        let link = opened.link
        let current: ServerLink? = try lock.withLock {
            guard !isClosed else { throw ServerError.closed }
            if let existing = self.link { return existing }
            self.link = link
            core = opened.reached.core
            coreName = opened.reached.name
            machineFacts = opened.reached.facts
            holdsInput = opened.reached.holdsInput
            hasConnected = true
            return nil
        }
        if let current {
            link.close()
            return current
        }
        Log.info(opened.reached.line, category: .server)
        Thread.detachNewThread { [weak self] in
            link.readFrames { frame in self?.receive(frame, on: link) }
            self?.linkEnded(link)
        }
        Task { [weak self] in await self?.watch(on: link) }
        if opened.reached.pollsMachines {
            Task { [machinePoll] in
                await machinePoll.run { [weak self] in await self?.pollMachines(on: link) == true }
            }
        }
        return link
    }

    // A failed list is not logged: the link dropping ends the poll, and a list that keeps failing would log every pass.
    private func pollMachines(on link: ServerLink) async -> Bool {
        let (isCurrent, watch) = lock.withLock { (self.link === link && !isClosed, terminalWatch) }
        guard isCurrent else { return false }
        if let watch, let reply = try? await call("machine.list", [:], on: link) {
            watch.polled(reply, at: streamPosition)
        }
        return true
    }

    private func watch(on link: ServerLink) async {
        let watch: TerminalWatch? = lock.withLock {
            guard let terminalWatch, watchedLink !== link, self.link === link else { return nil }
            watchedLink = link
            earlyWatchFrames = []
            return terminalWatch
        }
        guard let watch else { return }
        do {
            _ = try await call("events.subscribe", [:], on: link) { [weak self] result in
                guard let self,
                    let reply = try? JSONSerialization.jsonObject(with: result) as? [String: Any],
                    let channel = (reply["channel"] as? NSNumber)?.uint32Value
                else { return }
                subscribed(watch, on: link, channel: channel, reply: result)
            }
        } catch {
            lock.withLock {
                earlyWatchFrames = nil
                if watchedLink === link { watchedLink = nil }
            }
            Log.warning("terminal watch did not start: \(error)", category: .server)
            if case ServerError.timedOut = error { await self.watch(on: link) }
        }
    }

    // Runs on the link's reader thread, so no frame is received between taking the early frames and replaying them.
    private func subscribed(_ watch: TerminalWatch, on link: ServerLink, channel: UInt32, reply: Data) {
        let early: [(frame: ServerFrame, position: UInt64)]? = lock.withLock {
            defer { earlyWatchFrames = nil }
            guard terminalWatch === watch, self.link === link else { return nil }
            watchChannel = channel
            return (earlyWatchFrames ?? []).filter { $0.frame.channel == channel }
        }
        guard let early else {
            link.send(ServerFrame(channel: channel, kind: .close))
            return
        }
        watch.subscribed(reply, at: streamPosition)
        for (frame, position) in early {
            guard frame.kind != ServerFrame.Kind.close.rawValue else { return watchChannelClosed(on: link) }
            deliver(frame, at: position, to: watch, on: link)
        }
    }

    private func watchChannelClosed(on link: ServerLink) {
        lock.withLock {
            watchChannel = nil
            watchedLink = nil
        }
        Task { [weak self] in await self?.watch(on: link) }
    }

    private func deliver(_ frame: ServerFrame, at position: UInt64, to watch: TerminalWatch, on link: ServerLink) {
        guard frame.kind == ServerFrame.Kind.data.rawValue else { return }
        let credit = ServerFrame.credit(frame.channel, bytes: frame.payload.count)
        watch.receive(frame.payload, at: position) { link.send(credit) }
    }

    private func receive(_ frame: ServerFrame, on link: ServerLink) {
        guard frame.channel != 0 else {
            if frame.kind == ServerFrame.Kind.data.rawValue { reply(frame.payload, on: link) }
            return
        }
        let isClose = frame.kind == ServerFrame.Kind.close.rawValue
        let (attachment, watch, closesWatch, position): (ServerAttachment?, TerminalWatch?, Bool, UInt64) =
            lock.withLock {
                framesRead &+= 1
                guard frame.channel == watchChannel else {
                    let attachment = channels[frame.channel]
                    if attachment == nil { earlyWatchFrames?.append((frame, framesRead)) }
                    return (attachment, nil, false, framesRead)
                }
                return (nil, terminalWatch, isClose, framesRead)
            }
        attachment?.receive(frame, at: position, on: link)
        if closesWatch { return watchChannelClosed(on: link) }
        if let watch { deliver(frame, at: position, to: watch, on: link) }
    }

    private func reply(_ payload: Data, on link: ServerLink) {
        guard let message = try? JSONSerialization.jsonObject(with: payload) as? [String: Any],
            let id = (message["id"] as? NSNumber)?.intValue
        else { return }
        guard let call = lock.withLock({ pending.removeValue(forKey: id) }) else {
            return closeLateChannel(message, on: link)
        }
        if let error = message["error"] as? [String: Any] {
            call.continuation.resume(throwing: Self.refusal(error))
            return
        }
        guard
            let result = try? JSONSerialization.data(
                withJSONObject: message["result"] ?? NSNull(), options: .fragmentsAllowed)
        else {
            call.continuation.resume(throwing: ServerError.malformedReply(String(decoding: payload, as: UTF8.self)))
            return
        }
        call.onResult?(result)
        call.continuation.resume(returning: result)
    }

    // A call that timed out before its channel opened leaves the server streaming to a channel nothing reads.
    private func closeLateChannel(_ message: [String: Any], on link: ServerLink) {
        guard let result = message["result"] as? [String: Any],
            let channel = (result["channel"] as? NSNumber)?.uint32Value
        else { return }
        link.send(ServerFrame(channel: channel, kind: .close))
    }

    private func linkEnded(_ link: ServerLink) {
        let ended: (failed: [PendingCall], dropped: [ServerAttachment], reconnects: Bool)? = lock.withLock {
            guard self.link === link else { return nil }
            self.link = nil
            let failed = Array(pending.values)
            pending = [:]
            channels = [:]
            watchChannel = nil
            earlyWatchFrames = nil
            return (failed, Array(attachments.values), !isClosed && !isStopping)
        }
        link.close()
        guard let ended else { return }
        for waiter in lock.withLock({ takeLinkEndWaiters() }) { waiter.resume(returning: true) }
        if ended.reconnects {
            Log.warning("server session \(endpoint.session ?? "default") link dropped, reconnecting", category: .server)
        }
        for call in ended.failed { call.continuation.resume(throwing: ServerError.disconnected) }
        for attachment in ended.dropped {
            attachment.unbind()
            attachment.announceDetached()
        }
        guard ended.reconnects else { return }
        Task { [weak self] in
            var attempt = 0
            while let delay = await self?.reconnect(attempt: attempt) {
                attempt += 1
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            }
        }
    }

    private func linkEnd() async -> Bool {
        await withCheckedContinuation { (waiter: CheckedContinuation<Bool, Never>) in
            let ended: Bool? = lock.withLock {
                if isClosed { return false }
                if link == nil { return true }
                linkEndWaiters.append(waiter)
                return nil
            }
            if let ended { waiter.resume(returning: ended) }
        }
    }

    private func takeLinkEndWaiters() -> [CheckedContinuation<Bool, Never>] {
        defer { linkEndWaiters = [] }
        return linkEndWaiters
    }

    private func reconnect(attempt: Int) async -> TimeInterval? {
        guard !lock.withLock({ isClosed }) else { return nil }
        do {
            let link = try install(try await openLink())
            await reattachAll(on: link)
            return nil
        } catch ServerError.closed {
            return nil
        } catch let error as ServerError {
            if case .unsupportedGeneration = error {
                lock.withLock { failure = error }
                endAll(TerminalEnding(reason: "unsupported_generation"))
                return nil
            }
        } catch {}
        return reconnectDelays[min(attempt, reconnectDelays.count - 1)]
    }

    private func reattachAll(on link: ServerLink) async {
        let waiting = lock.withLock { attachments.filter { !restarting.contains($0.key) }.map(\.value) }
        for attachment in waiting {
            guard lock.withLock({ self.link === link }) else { return }
            do {
                try await openChannel(for: attachment, history: 0, announce: true, on: link)
            } catch ServerError.refused("unavailable", _, _), ServerError.timedOut {
                Task { [weak self] in await self?.awaitRestart(attachment) }
            } catch ServerError.refused(let kind, _, _) {
                await endRefused(attachment, kind)
            } catch {}
        }
    }

    private func awaitRestart(_ attachment: ServerAttachment) async {
        let key = ObjectIdentifier(attachment)
        guard lock.withLock({ restarting.insert(key).inserted }) else { return }
        defer { lock.withLock { _ = restarting.remove(key) } }
        var attempt = 0
        while lock.withLock({ !isClosed && attachments[key] === attachment }), attachment.channel == nil {
            do {
                try await openChannel(for: attachment, history: 0, announce: true)
                return
            } catch ServerError.refused("unavailable", _, _) {
            } catch ServerError.refused(let kind, _, _) {
                await endRefused(attachment, kind)
                return
            } catch {}
            let delay = reconnectDelays[min(attempt, reconnectDelays.count - 1)]
            attempt += 1
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
        }
    }

    private func endRefused(_ attachment: ServerAttachment, _ kind: String) async {
        let record = try? await terminal(attachment.address)
        end(attachment, record?.ending(or: kind) ?? TerminalEnding(reason: kind))
    }

    private func end(_ attachment: ServerAttachment, _ ending: TerminalEnding) {
        forget(attachment, channel: attachment.channel)
        attachment.finish(ending)
    }

    private func endAll(_ ending: TerminalEnding) {
        for attachment in lock.withLock({ Array(attachments.values) }) { end(attachment, ending) }
    }
}
