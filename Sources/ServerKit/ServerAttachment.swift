import AppLog
import Foundation

/// One viewer's stream to a server terminal: its output in, keystrokes, size and display facts out.
public final class ServerAttachment: @unchecked Sendable {
    public enum Event: Sendable, Equatable {
        /// Program output, at the connection's `streamPosition` when it arrived. The server gets credit for it once the
        /// handler returns.
        case output(Data, at: UInt64)
        /// The terminal's grid changed, or this is its grid before the first paint. The repaint at this size follows
        /// in later `output`.
        case sized(columns: Int, rows: Int)
        /// The viewer that sets the terminal's size changed.
        case sizedBy(SizeSetter)
        /// The stream went down: the connection dropped, or the server cannot reach the terminal for now. Input is
        /// held until `reattached`.
        case detached
        /// The connection came back and the server repaints the screen in the `output` that follows.
        case reattached
        /// The stream is over: the program ended, the server closed the stream, or a reattach was refused.
        /// No event follows.
        case ended(TerminalEnding)
    }

    // Past any paste a person makes, so input held through a drop arrives whole; a pane holds at most this much.
    static let heldInputLimit = 1 << 20

    public let address: String
    private weak var connection: ServerConnection?
    private let onEvent: @Sendable (Event) -> Void
    private let deliveries = DispatchQueue(label: "zenterm.server.attachment")
    private let writes = DispatchQueue(label: "zenterm.server.attachment.writes")
    private var heldInput = Data()
    private var droppedHeldInput = false
    private let lock = NSLock()
    private var boundChannel: UInt32?
    private var grid: (columns: Int, rows: Int)
    private var facts: ViewerDisplay?
    private var focusWanted: Bool?
    private var focusSent: Bool?
    private var shownWanted: Bool
    private var shownSent: Bool?
    private var isOver = false
    private var programID: Int?

    init(
        connection: ServerConnection, address: String, columns: Int, rows: Int, display: ViewerDisplay?,
        shown: Bool, onEvent: @escaping @Sendable (Event) -> Void
    ) {
        self.connection = connection
        self.address = address
        self.grid = (columns, rows)
        self.facts = display
        self.shownWanted = shown
        self.onEvent = onEvent
    }

    /// Sends keystrokes or pasted bytes in order. While the connection is down they are held, up to the last
    /// 1 MiB, and sent once the stream reattaches. Input to a program the server replaced is dropped.
    public func write(_ bytes: Data) {
        let writtenFor: Int?? = lock.withLock { isOver ? nil : .some(programID) }
        guard let writtenFor else { return }
        writes.async { [self] in
            if let writtenFor, lock.withLock({ programID }) != writtenFor { return }
            heldInput.append(bytes)
            sendHeldInput(on: channel)
            guard heldInput.count > Self.heldInputLimit else { return }
            heldInput = Data(heldInput.suffix(Self.heldInputLimit))
            if !droppedHeldInput {
                droppedHeldInput = true
                Log.warning(
                    "dropped input to \(address) past the 1 MiB held while its stream was down",
                    category: .server)
            }
        }
    }

    /// Sends keystrokes on the stream open when they were typed, behind any held, or drops them: for typing the server
    /// holds itself while a pane's machine is not connected, which must never be held here and sent past its cap.
    public func sendOrDrop(_ bytes: Data) {
        let typed: (channel: UInt32, program: Int?)? = lock.withLock {
            guard !isOver, let boundChannel else { return nil }
            return (boundChannel, programID)
        }
        guard let typed else { return }
        writes.async { [self] in
            let current = lock.withLock { (channel: boundChannel, program: programID) }
            guard heldInput.isEmpty, current.channel == typed.channel, current.program == typed.program,
                let connection
            else { return }
            _ = send(bytes, on: typed.channel, via: connection)
        }
    }

    public func resize(columns: Int, rows: Int) {
        lock.withLock { grid = (columns, rows) }
        writes.async { [self] in
            guard let channel else { return }
            connection?.send(.resize(channel, columns: columns, rows: rows))
        }
    }

    /// Sends the viewer's reply to one of the program's queries, apart from keystrokes. Dropped while the
    /// connection is down.
    public func answer(_ bytes: Data) {
        guard !bytes.isEmpty, lock.withLock({ !isOver }) else { return }
        writes.async { [self] in
            guard let channel else { return }
            connection?.send(ServerFrame(channel: channel, kind: .automaticInput, payload: bytes))
        }
    }

    /// Tells the server the viewer gained or lost focus. Each reattach sends the latest focus again.
    public func focus(_ focused: Bool) {
        let wanted = lock.withLock {
            guard !isOver else { return false }
            focusWanted = focused
            return true
        }
        guard wanted else { return }
        writes.async { [self] in sendFocus(on: channel) }
    }

    /// Tells the server whether the terminal is on this viewer's screen. A hidden viewer never sets the terminal's
    /// size. Each reattach sends the latest.
    public func show(_ shown: Bool) {
        let wanted = lock.withLock {
            guard !isOver else { return false }
            shownWanted = shown
            return true
        }
        guard wanted else { return }
        writes.async { [self] in sendShown(on: channel) }
    }

    /// Tells the server the viewer's colors and cell size, which it answers the program's queries with.
    public func report(_ display: ViewerDisplay) {
        let changed = lock.withLock {
            defer { facts = display }
            return facts != display
        }
        if changed { sendFacts(display) }
    }

    /// Stops the stream after the input already written. The program keeps running.
    public func detach() {
        let channel: UInt32? = lock.withLock {
            isOver = true
            defer { boundChannel = nil }
            return boundChannel
        }
        connection?.forget(self, channel: channel)
        guard let channel else { return }
        writes.async { [self] in
            sendHeldInput(on: channel)
            connection?.send(ServerFrame(channel: channel, kind: .close))
        }
    }

    var channel: UInt32? { lock.withLock { boundChannel } }

    /// False from a dropped stream until it reattaches.
    public var isStreamUp: Bool { channel != nil }
    /// Whether this attachment's server holds keys typed while the pane's machine is not connected.
    public var holdsInputAcrossMachineDrops: Bool { connection?.holdsInputAcrossMachineDrops ?? false }
    var heldInputForTesting: Data { writes.sync { heldInput } }
    var size: (columns: Int, rows: Int) { lock.withLock { grid } }
    var display: ViewerDisplay? { lock.withLock { facts } }
    var isShown: Bool { lock.withLock { shownWanted } }

    func bind(_ channel: UInt32, program: Int?, announce: Bool) -> Bool {
        let (bound, replaced) = lock.withLock {
            guard !isOver else { return (false, false) }
            boundChannel = channel
            let replaced = program != nil && programID != nil && program != programID
            if let program { programID = program }
            return (true, replaced)
        }
        if bound, announce { deliver(.reattached) }
        if bound {
            writes.async { [self] in
                if replaced { heldInput = Data() }
                focusSent = nil
                sendHeldInput(on: channel)
            }
        }
        return bound
    }

    func sendChanges(
        sinceSize sent: (columns: Int, rows: Int), display sentDisplay: ViewerDisplay?, shown sentShown: Bool
    ) {
        let (current, display) = lock.withLock { (grid, facts) }
        if current != sent { resize(columns: current.columns, rows: current.rows) }
        if let display, display != sentDisplay { sendFacts(display) }
        writes.async { [self] in
            shownSent = sentShown
            sendShown(on: channel)
            sendFocus(on: channel)
        }
    }

    func unbind() {
        lock.withLock { boundChannel = nil }
    }

    func announceDetached() {
        if lock.withLock({ !isOver }) { deliver(.detached) }
    }

    func receive(_ frame: ServerFrame, at position: UInt64, on link: ServerLink) {
        switch ServerFrame.Kind(rawValue: frame.kind) {
        case .data:
            let onEvent = onEvent
            deliveries.async {
                onEvent(.output(frame.payload, at: position))
                link.send(.credit(frame.channel, bytes: frame.payload.count))
            }
        case .resize:
            guard frame.payload.count == 4 else { return }
            let bytes = [UInt8](frame.payload)
            let columns = Int(bytes[0]) | Int(bytes[1]) << 8
            let rows = Int(bytes[2]) | Int(bytes[3]) << 8
            deliver(.sized(columns: columns, rows: rows))
        case .sizedBy:
            let owner = (try? JSONSerialization.jsonObject(with: frame.payload)) as? [String: Any]
            guard let owner else { return }
            if let machine = owner["machine"] as? String {
                deliver(.sizedBy(.machine(machine)))
            } else if owner["machine"] is NSNull {
                deliver(.sizedBy(.unknownMachine))
            } else {
                deliver(.sizedBy(owner["nobody"] as? Bool == true ? .nobody : .thisViewer))
            }
        case .close:
            let ending =
                (try? JSONDecoder().decode(TerminalEnding.self, from: frame.payload))
                ?? TerminalEnding(reason: "closed")
            connection?.streamClosed(self, channel: frame.channel, ending)
        default:
            break
        }
    }

    func finish(_ ending: TerminalEnding) {
        let finishes = lock.withLock {
            defer {
                isOver = true
                boundChannel = nil
            }
            return !isOver
        }
        if finishes { deliver(.ended(ending)) }
    }

    private func sendHeldInput(on channel: UInt32?) {
        guard let channel, let connection else { return }
        heldInput = Data(heldInput.dropFirst(send(heldInput, on: channel, via: connection)))
        if heldInput.isEmpty { droppedHeldInput = false }
    }

    private func send(_ bytes: Data, on channel: UInt32, via connection: ServerConnection) -> Int {
        var sent = 0
        while sent < bytes.count {
            let chunk = Data(bytes.dropFirst(sent).prefix(ServerFrame.maxPayload))
            guard connection.send(ServerFrame(channel: channel, kind: .data, payload: chunk)) else { break }
            sent += chunk.count
        }
        return sent
    }

    private func sendFacts(_ display: ViewerDisplay) {
        guard let payload = try? JSONSerialization.data(withJSONObject: display.json) else { return }
        writes.async { [self] in
            guard let channel else { return }
            connection?.send(ServerFrame(channel: channel, kind: .facts, payload: payload))
        }
    }

    // Runs on `writes`, which alone touches `focusSent`.
    private func sendFocus(on channel: UInt32?) {
        guard let channel, let wanted = lock.withLock({ focusWanted }), wanted != focusSent else { return }
        let frame = ServerFrame(channel: channel, kind: .focus, payload: Data([wanted ? 1 : 0]))
        if connection?.send(frame) == true { focusSent = wanted }
    }

    // Runs on `writes`, which alone touches `shownSent`.
    private func sendShown(on channel: UInt32?) {
        guard let channel, let wanted = lock.withLock({ isOver ? nil : shownWanted }), wanted != shownSent else {
            return
        }
        let frame = ServerFrame(channel: channel, kind: .shown, payload: Data([wanted ? 1 : 0]))
        if connection?.send(frame) == true { shownSent = wanted }
    }

    private func deliver(_ event: Event) {
        let onEvent = onEvent
        deliveries.async { onEvent(event) }
    }
}
