import AppKit
import XCTest

@testable import TerminalKit

// Runs against an isolated herdr-core session (its own socket and state), never the user's default core.
class HerdrCoreTestCase: XCTestCase {
    static let settings = ProcessInfo.processInfo.environment
    static let executable = settings["ZENTERM_HC_PATH"] ?? NSHomeDirectory() + "/.local/bin/hc"
    static let stateHome = settings["ZENTERM_HC_STATE_HOME"] ?? "/tmp/zhc"
    static let environment = [
        "HC_SESSION": settings["ZENTERM_HC_SESSION"] ?? "zs",
        "XDG_STATE_HOME": stateHome,
    ].merging(settings["ZENTERM_HC_CONFIG_HOME"].map { ["XDG_CONFIG_HOME": $0] } ?? [:]) { $1 }

    var window: NSWindow!
    var connection: HerdrCoreConnection!
    var surfaces: [GhosttySurface] = []
    var attachments: [HerdrAttachment] = []
    var addresses: [String] = []

    override func setUpWithError() throws {
        try super.setUpWithError()
        try XCTSkipIf(
            !FileManager.default.isExecutableFile(atPath: Self.executable), "hc not installed")
        try FileManager.default.createDirectory(atPath: Self.stateHome, withIntermediateDirectories: true)
        _ = NSApplication.shared
        window = NSWindow(
            contentRect: NSRect(x: 100, y: 100, width: 800, height: 600),
            styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.makeKeyAndOrderFront(nil)
        connection = HerdrCoreConnection(executable: Self.executable, environment: Self.environment)
        var opened: Error??
        connection.open { opened = .some($0) }
        XCTAssertTrue(waitFor { opened != nil }, "hc connect never answered hello")
        if case .some(.some(let error)) = opened { throw error }
    }

    override func tearDown() {
        for attachment in attachments { attachment.detach() }
        for surface in surfaces {
            surface.view.removeFromSuperview()
            surface.terminate()
        }
        for address in addresses { _ = try? rpc("terminal.kill", ["terminal": address]) }
        connection?.close()
        window?.close()
        super.tearDown()
    }

    @discardableResult
    func waitFor(_ timeout: TimeInterval = 20, _ done: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if done() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        return done()
    }

    func settle(_ seconds: TimeInterval) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }

    func rpc(_ method: String, _ params: [String: Any]) throws -> [String: Any] {
        var result: Result<[String: Any], Error>?
        connection.call(method, params) { reply in DispatchQueue.main.async { result = reply } }
        guard waitFor(15, { result != nil }), let result else { throw HerdrCoreConnection.RPCError(body: "timeout") }
        return try result.get()
    }

    func run(_ argv: [String], env: [String: String] = [:], cwd: String? = nil) throws -> String {
        var params: [String: Any] = [
            "argv": argv,
            "name": "zen-spike-\(UUID().uuidString.prefix(8).lowercased())",
            "labels": ["owner": "zen-external-io-spike"], "no_parent": true, "no_notify": true,
            "env": env,
        ]
        if let cwd { params["cwd"] = cwd }
        let reply = try rpc("terminal.run", params)
        let address = try XCTUnwrap(reply["address"] as? String)
        addresses.append(address)
        return address
    }

    func attachedSurface(
        to terminal: String, history: Int = 200, delegate: TerminalSurfaceDelegate? = nil
    ) throws -> (GhosttySurface, HerdrAttachment, TerminalGrid) {
        let surface = GhosttySurface()
        surface.delegate = delegate
        surfaces.append(surface)
        surface.view.frame = NSRect(x: 0, y: 0, width: 780, height: 560)
        window.contentView?.addSubview(surface.view)
        let pending = PendingHost()
        let feed = surface.startExternal(TerminalSurfaceConfig(), host: pending)
        try XCTSkipIf(surface.surfacePtr == nil, "ghostty_surface_new failed")
        let grid = try XCTUnwrap(surface.grid)
        _ = try settledColumns(surface, grid)
        let metrics = try XCTUnwrap(surface.cellMetrics)
        let reply = try rpc(
            "terminal.attach",
            ["terminal": terminal, "cols": metrics.columns, "rows": metrics.rows, "history": history])
        let channel = try XCTUnwrap(reply["channel"] as? Int)
        let attachment = HerdrAttachment(connection: connection, channel: UInt32(channel))
        attachment.feed = feed
        pending.target = attachment
        attachments.append(attachment)
        attachment.start()
        surface.focus()
        surface.setFocused(true)
        return (surface, attachment, grid)
    }

    func detachAll() {
        for attachment in attachments { attachment.detach() }
        attachments.removeAll()
        for surface in surfaces {
            surface.view.removeFromSuperview()
            surface.terminate()
        }
        surfaces.removeAll()
    }

    func screen(_ grid: TerminalGrid) -> [String] {
        (0..<grid.rowCount).compactMap { index in
            grid.row(index).map { row in
                row.cells.map { $0.text.isEmpty ? " " : $0.text }.joined().trimmingCharacters(in: .whitespaces)
            }
        }
    }

    func awaitLine(_ grid: TerminalGrid, timeout: TimeInterval = 20, _ match: (String) -> Bool) -> String? {
        var found: String?
        waitFor(timeout) {
            found = self.screen(grid).last(where: match)
            return found != nil
        }
        return found
    }

    func rowIndex(_ grid: TerminalGrid, _ match: (String) -> Bool) -> Int? {
        screen(grid).lastIndex(where: match)
    }

    private static let keyCodes: [Character: UInt16] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12,
        "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "o": 31, "u": 32, "i": 34, "p": 35, "l": 37, "j": 38,
        "k": 40, "n": 45, "m": 46, "\r": 36, " ": 49, "1": 18, "2": 19, "3": 20, "4": 21, "5": 23, "6": 22,
        "7": 26, "8": 28, "9": 25, "0": 29, "-": 27, "/": 44, ".": 47,
    ]

    func type(_ text: String) throws {
        for character in text {
            try press(Self.keyCodes[character], characters: String(character))
        }
    }

    func pressUpArrow() throws { try press(126, characters: "\u{F700}", flags: [.function, .numericPad]) }

    func pressEscape() throws { try press(53, characters: "\u{1b}") }

    private func press(_ code: UInt16?, characters: String, flags: NSEvent.ModifierFlags = []) throws {
        let code = try XCTUnwrap(code, "no key code for \(characters.debugDescription)")
        for type: NSEvent.EventType in [.keyDown, .keyUp] {
            let event = try XCTUnwrap(
                NSEvent.keyEvent(
                    with: type, location: .zero, modifierFlags: flags, timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, characters: characters,
                    charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
            window.sendEvent(event)
        }
    }

    func writes(after start: Int, of attachment: HerdrAttachment, timeout: TimeInterval = 3) -> String {
        waitFor(timeout) { attachment.writes.count > start }
        settle(0.2)
        return String(decoding: attachment.writes.dropFirst(start), as: UTF8.self)
    }
}

// Holds a surface's writes and resizes until its attach channel exists.
final class PendingHost: ExternalTerminalIO, @unchecked Sendable {
    private let lock = NSLock()
    private var held: [(ExternalTerminalIO) -> Void] = []
    private var attached: ExternalTerminalIO?

    var target: ExternalTerminalIO? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return attached
        }
        set {
            lock.lock()
            attached = newValue
            let pending = held
            held = []
            lock.unlock()
            if let newValue { pending.forEach { $0(newValue) } }
        }
    }

    private func deliver(_ action: @escaping (ExternalTerminalIO) -> Void) {
        lock.lock()
        guard let attached else {
            held.append(action)
            lock.unlock()
            return
        }
        lock.unlock()
        action(attached)
    }

    func surfaceWrote(_ bytes: Data) { deliver { $0.surfaceWrote(bytes) } }
    func surfaceResized(columns: Int, rows: Int) { deliver { $0.surfaceResized(columns: columns, rows: rows) } }
}

// Everything a surface reports through its delegate.
final class SurfaceSpy: TerminalSurfaceDelegate {
    var statuses: [TerminalProgramStatus?] = []
    var titles: [String] = []
    var cwds: [URL] = []
    var finished: [TerminalCommandResult] = []
    var links: [String?] = []
    var exits: [Int32?] = []

    func surface(_ s: TerminalSurface, programStatusDidChange status: TerminalProgramStatus?) {
        statuses.append(status)
    }
    func surface(_ s: TerminalSurface, titleDidChange title: String) { titles.append(title) }
    func surface(_ s: TerminalSurface, cwdDidChange url: URL) { cwds.append(url) }
    func surface(_ s: TerminalSurface, commandDidFinish result: TerminalCommandResult) { finished.append(result) }
    func surface(_ s: TerminalSurface, hoveredLinkDidChange url: String?) { links.append(url) }
    func surfaceDidExit(_ s: TerminalSurface, code: Int32?) { exits.append(code) }
}
