import Foundation

/// One viewer's stream to a server terminal: its output in, keystrokes, size and display facts out.
public final class ServerAttachment: @unchecked Sendable {
    public enum Event: Sendable, Equatable {
        /// Program output. The server gets credit for it once the handler returns.
        case output(Data)
        /// The connection came back and the server repaints the screen in the `output` that follows.
        case reattached
        /// The stream is over: the program ended, the server closed the stream, or a reattach was refused.
        /// No event follows.
        case ended(TerminalEnding)
    }

    public let address: String
    private weak var connection: ServerConnection?
    private let onEvent: @Sendable (Event) -> Void
    private let deliveries = DispatchQueue(label: "zenterm.server.attachment")
    private let lock = NSLock()
    private var boundChannel: UInt32?
    private var grid: (columns: Int, rows: Int)
    private var facts: ViewerDisplay?
    private var isOver = false

    init(
        connection: ServerConnection, address: String, columns: Int, rows: Int, display: ViewerDisplay?,
        onEvent: @escaping @Sendable (Event) -> Void
    ) {
        self.connection = connection
        self.address = address
        self.grid = (columns, rows)
        self.facts = display
        self.onEvent = onEvent
    }

    /// Sends keystrokes or pasted bytes. Dropped while the connection is down.
    public func write(_ bytes: Data) {
        guard let channel else { return }
        for start in stride(from: bytes.startIndex, to: bytes.endIndex, by: ServerFrame.maxPayload) {
            let chunk = bytes[start..<min(start + ServerFrame.maxPayload, bytes.endIndex)]
            connection?.send(ServerFrame(channel: channel, kind: .data, payload: Data(chunk)))
        }
    }

    public func resize(columns: Int, rows: Int) {
        let channel = lock.withLock {
            grid = (columns, rows)
            return boundChannel
        }
        guard let channel else { return }
        connection?.send(.resize(channel, columns: columns, rows: rows))
    }

    /// Tells the server the viewer's colors and cell size, which it answers the program's queries with.
    public func report(_ display: ViewerDisplay) {
        let channel = lock.withLock {
            facts = display
            return boundChannel
        }
        guard let channel, let payload = try? JSONSerialization.data(withJSONObject: display.json) else { return }
        connection?.send(ServerFrame(channel: channel, kind: .facts, payload: payload))
    }

    /// Stops the stream. The program keeps running.
    public func detach() {
        let channel: UInt32? = lock.withLock {
            isOver = true
            defer { boundChannel = nil }
            return boundChannel
        }
        connection?.forget(self, channel: channel)
        if let channel { connection?.send(ServerFrame(channel: channel, kind: .close)) }
    }

    var channel: UInt32? { lock.withLock { boundChannel } }
    var size: (columns: Int, rows: Int) { lock.withLock { grid } }
    var display: ViewerDisplay? { lock.withLock { facts } }

    func bind(_ channel: UInt32, announce: Bool) -> Bool {
        let bound = lock.withLock {
            guard !isOver else { return false }
            boundChannel = channel
            return true
        }
        if bound, announce { deliver(.reattached) }
        return bound
    }

    func sendChanges(sinceSize sent: (columns: Int, rows: Int), display sentDisplay: ViewerDisplay?) {
        let (current, display) = lock.withLock { (grid, facts) }
        if current != sent { resize(columns: current.columns, rows: current.rows) }
        if let display, display != sentDisplay { report(display) }
    }

    func unbind() {
        lock.withLock { boundChannel = nil }
    }

    func receive(_ frame: ServerFrame, on link: ServerLink) {
        switch ServerFrame.Kind(rawValue: frame.kind) {
        case .data:
            let onEvent = onEvent
            deliveries.async {
                onEvent(.output(frame.payload))
                link.send(.credit(frame.channel, bytes: frame.payload.count))
            }
        case .close:
            let ending =
                (try? JSONDecoder().decode(TerminalEnding.self, from: frame.payload))
                ?? TerminalEnding(reason: "closed")
            connection?.end(self, ending)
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

    private func deliver(_ event: Event) {
        let onEvent = onEvent
        deliveries.async { onEvent(event) }
    }
}
