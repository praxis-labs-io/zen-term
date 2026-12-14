import AppLog
import ControlProtocol
import Foundation

/// A `setvim` hold clears when its connection closes, since the kernel closes the fd however nvim dies.
final class NavSocketServer {
    static let prefix = "nav."

    static var socketPath: String { SocketListener.path(prefix: prefix) }

    static func sweepStaleSockets(in directory: String) {
        SocketListener.sweepStaleSockets(prefix: prefix, in: directory)
    }

    static let paneTokenKey = "ZEN_PANE"

    static func env(token: Int) -> [String: String] {
        ["ZEN_SOCK": socketPath, paneTokenKey: String(token)]
    }

    private let apply: (NavCommand) -> Void
    private let recvTimeout: TimeInterval
    private let makeReader: @Sendable () -> UnixSocket.LineReader
    /// Its own queue: a held connection parks a thread for the life of an nvim.
    private let connections = DispatchQueue(
        label: "com.zenterm.nav-connections", qos: .utility, attributes: .concurrent)
    private var listener: SocketListener?

    init(
        placement: SocketListener.Placement = .standard, recvTimeout: TimeInterval = 2,
        makeReader: @escaping @Sendable () -> UnixSocket.LineReader = {
            UnixSocket.LineReader(maxLength: ControlWire.maxLineLength)
        },
        apply: @escaping (NavCommand) -> Void
    ) {
        self.recvTimeout = recvTimeout
        self.makeReader = makeReader
        self.apply = apply
        listener = SocketListener(prefix: Self.prefix, placement: placement, name: "NavSocket", category: .nav) {
            [weak self] conn in self?.acceptOne(conn)
        }
    }

    func start() { listener?.start() }

    var holdsFlavorPath: Bool { listener?.holdsFlavorPath ?? false }

    func stop() { listener?.stop() }

    nonisolated private func acceptOne(_ conn: Int32) {
        Self.setRecvTimeout(recvTimeout, on: conn)
        connections.async { [weak self] in
            guard let self else {
                close(conn)
                return
            }
            self.readConnection(conn)
        }
    }

    nonisolated private static func setRecvTimeout(_ seconds: TimeInterval, on fd: Int32) {
        UnixSocket.setTimeout(SO_RCVTIMEO, to: seconds, on: fd)
    }

    nonisolated private func readConnection(_ fd: Int32) {
        var heldTokens: Set<Int> = []
        defer {
            close(fd)
            for token in heldTokens.sorted() {
                Log.info("NavSocket: connection closed, clearing pane=\(token)", category: .nav)
                DispatchQueue.main.async { [weak self] in
                    self?.apply(.setVim(token: token, presence: .off))
                }
            }
        }
        var reader = makeReader()
        while let line = try? reader.next(from: fd) {
            guard case .setVim(let token, let presence) = dispatch(line) else { continue }
            switch presence {
            case .held:
                Self.setRecvTimeout(0, on: fd)
                heldTokens.insert(token)
            case .off, .latched:
                heldTokens.remove(token)
            }
            if heldTokens.isEmpty { Self.setRecvTimeout(recvTimeout, on: fd) }
        }
    }

    @discardableResult
    nonisolated private func dispatch(_ lineData: Data) -> NavCommand? {
        guard let line = String(data: lineData, encoding: .utf8),
            let command = NavCommand.decode(line)
        else { return nil }
        Log.info("NavSocket: \(command.logLine)", category: .nav)
        DispatchQueue.main.async { [weak self] in self?.apply(command) }
        return command
    }
}
