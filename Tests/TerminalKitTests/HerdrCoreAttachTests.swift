import AppKit
import XCTest

@testable import TerminalKit

// Runs against an isolated herdr-core session (its own socket and state), never the user's default core.
final class HerdrCoreAttachTests: XCTestCase {
    private static let settings = ProcessInfo.processInfo.environment
    private static let executable = settings["ZENTERM_HC_PATH"] ?? NSHomeDirectory() + "/.local/bin/hc"
    private static let stateHome = settings["ZENTERM_HC_STATE_HOME"] ?? "/tmp/zhc"
    private static let environment = [
        "HC_SESSION": settings["ZENTERM_HC_SESSION"] ?? "zs",
        "XDG_STATE_HOME": stateHome,
    ].merging(settings["ZENTERM_HC_CONFIG_HOME"].map { ["XDG_CONFIG_HOME": $0] } ?? [:]) { $1 }
    private static let program = """
        printf 'READY %s\\n' $$
        while read line; do
          case $line in
            size) echo "SIZE:$(stty size)" ;;
            query) stty raw -echo min 0 time 20; printf 'Q\\033[c\\033]11;?\\033\\\\'
              H=$(head -c 400 | od -An -tx1 | tr -d ' \\n'); stty sane
              printf '\\nGOT DA1:%s OSC11:%s\\n' "$(echo $H | grep -o 1b5b3f | wc -l | tr -d ' ')" \
                "$(echo $H | grep -o 1b5d31313b | wc -l | tr -d ' ')" ;;
            status) stty raw -echo min 0 time 20; printf '\\033]7501;?\\007'
              H=$(head -c 400 | od -An -tx1 | tr -d ' \\n'); stty sane
              printf '\\nGOT 7501:%s\\n' "$(echo $H | grep -o 1b5d373530313b | wc -l | tr -d ' ')"
              printf '\\033]7501;state=blocked:app=claude-code:kind=permission\\007' ;;
            alt) printf '\\033[?1049h\\033[2J\\033[HALTSCREEN %s\\n' $$ ;;
            *) echo "GOT:$line" ;;
          esac
        done
        """

    private var window: NSWindow!
    private var connection: HerdrCoreConnection!
    private var surfaces: [GhosttySurface] = []
    private var attachments: [HerdrAttachment] = []
    private var address: String?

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
        if let address { _ = try? rpc("terminal.kill", ["terminal": address]) }
        connection?.close()
        window?.close()
        super.tearDown()
    }

    @discardableResult
    private func waitFor(_ timeout: TimeInterval = 20, _ done: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if done() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        return done()
    }

    private func rpc(_ method: String, _ params: [String: Any]) throws -> [String: Any] {
        var result: Result<[String: Any], Error>?
        connection.call(method, params) { reply in DispatchQueue.main.async { result = reply } }
        guard waitFor(15, { result != nil }), let result else { throw HerdrCoreConnection.RPCError(body: "timeout") }
        return try result.get()
    }

    private func attachedSurface(to terminal: String) throws -> (GhosttySurface, HerdrAttachment, TerminalGrid) {
        let surface = GhosttySurface()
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
            ["terminal": terminal, "cols": metrics.columns, "rows": metrics.rows, "history": 200])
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

    private func screen(_ grid: TerminalGrid) -> [String] {
        (0..<grid.rowCount).compactMap { index in
            grid.row(index).map { row in
                row.cells.map { $0.text.isEmpty ? " " : $0.text }.joined().trimmingCharacters(in: .whitespaces)
            }
        }
    }

    private func awaitLine(_ grid: TerminalGrid, _ match: (String) -> Bool) -> String? {
        var found: String?
        waitFor {
            found = self.screen(grid).last(where: match)
            return found != nil
        }
        return found
    }

    private static let keyCodes: [Character: UInt16] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12,
        "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "o": 31, "u": 32, "i": 34, "p": 35, "l": 37, "j": 38,
        "k": 40, "n": 45, "m": 46, "\r": 36,
    ]

    private func type(_ text: String) throws {
        for character in text {
            let code = try XCTUnwrap(Self.keyCodes[character])
            for type: NSEvent.EventType in [.keyDown, .keyUp] {
                let event = try XCTUnwrap(
                    NSEvent.keyEvent(
                        with: type, location: .zero, modifierFlags: [], timestamp: 0,
                        windowNumber: window.windowNumber, context: nil, characters: String(character),
                        charactersIgnoringModifiers: String(character), isARepeat: false, keyCode: code))
                window.sendEvent(event)
            }
        }
    }

    private func runProgram() throws -> String {
        let reply = try rpc(
            "terminal.run",
            [
                "argv": ["/bin/sh", "-c", Self.program],
                "name": "zen-spike-\(UUID().uuidString.prefix(8).lowercased())",
                "labels": ["owner": "zen-external-io-spike"], "no_parent": true, "no_notify": true,
            ])
        let address = try XCTUnwrap(reply["address"] as? String)
        self.address = address
        return address
    }

    func test_aCoreTerminalTypesRendersResizesAndAnswersQueriesOnce() throws {
        let terminal = try runProgram()
        let (surface, attachment, grid) = try attachedSurface(to: terminal)
        XCTAssertNotNil(awaitLine(grid) { $0.hasPrefix("READY ") }, "\(screen(grid))")

        try type("hello\r")
        XCTAssertNotNil(awaitLine(grid) { $0 == "GOT:hello" }, "\(screen(grid).filter { !$0.isEmpty })")

        surface.view.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
        let after = try XCTUnwrap(
            waitFor { attachment.resizes.last.map { $0.columns < 60 } == true } ? attachment.resizes.last : nil)
        XCTAssertEqual(after.columns, surface.cellMetrics?.columns)
        try type("size\r")
        XCTAssertNotNil(
            awaitLine(grid) { $0 == "SIZE:\(after.rows) \(after.columns)" },
            "\(attachment.resizes) \(screen(grid).filter { !$0.isEmpty })")
        let facts = try rpc("terminal.get", ["terminal": terminal])
        XCTAssertEqual(facts["cols"] as? Int, after.columns)

        let before = attachment.writes.count
        try type("query\r")
        let answers = try XCTUnwrap(awaitLine(grid) { $0.hasPrefix("GOT DA1:") }, "\(screen(grid))")
        let ours = String(decoding: attachment.writes.dropFirst(before), as: UTF8.self)
        print("SPIKE queries: program received [\(answers)], this surface wrote \(ours.debugDescription)")
        XCTAssertEqual(answers, "GOT DA1:1 OSC11:1", "each query must reach the program answered exactly once")
    }

    func test_whoAnswersTheProgramStatusQueryAndWhereItsReportGoes() throws {
        let terminal = try runProgram()
        let (surface, _, grid) = try attachedSurface(to: terminal)
        let spy = StatusSpy()
        surface.delegate = spy
        XCTAssertNotNil(awaitLine(grid) { $0.hasPrefix("READY ") })

        try type("status\r")
        let answers = try XCTUnwrap(awaitLine(grid) { $0.hasPrefix("GOT 7501:") }, "\(screen(grid))")
        var facts: [String: Any] = [:]
        waitFor(5) {
            facts = (try? self.rpc("terminal.get", ["terminal": terminal])) ?? [:]
            return facts["status"] is [String: Any] && !spy.statuses.isEmpty
        }
        print("SPIKE 7501: program got [\(answers)], core status \(facts["status"] ?? "nil")")
        print("SPIKE 7501: surface saw \(spy.statuses)")
        XCTAssertEqual(answers, "GOT 7501:1", "the support query is answered exactly once")
    }

    func test_aFreshSurfaceReattachesAndTheProgramAndScreenSurvive() throws {
        let terminal = try runProgram()
        let (first, firstAttachment, firstGrid) = try attachedSurface(to: terminal)
        let ready = try XCTUnwrap(awaitLine(firstGrid) { $0.hasPrefix("READY ") })
        let pid = String(ready.dropFirst("READY ".count))
        try type("before\r")
        XCTAssertNotNil(awaitLine(firstGrid) { $0 == "GOT:before" })

        firstAttachment.detach()
        attachments.removeAll { $0 === firstAttachment }
        first.view.removeFromSuperview()
        first.terminate()

        let alive = try rpc("terminal.get", ["terminal": terminal])
        XCTAssertEqual(alive["state"] as? String, "live")
        XCTAssertEqual((alive["pid"] as? Int).map(String.init), pid)

        let (_, _, grid) = try attachedSurface(to: terminal)
        XCTAssertNotNil(awaitLine(grid) { $0 == "GOT:before" }, "replay lost the screen: \(screen(grid))")
        try type("after\r")
        XCTAssertNotNil(awaitLine(grid) { $0 == "GOT:after" }, "the same program answers after reattach")

        try type("alt\r")
        XCTAssertNotNil(awaitLine(grid) { $0 == "ALTSCREEN \(pid)" })
        attachments.last?.detach()
        attachments.removeLast()
        surfaces.last?.view.removeFromSuperview()
        surfaces.last?.terminate()

        let (_, _, altGrid) = try attachedSurface(to: terminal)
        XCTAssertNotNil(awaitLine(altGrid) { $0 == "ALTSCREEN \(pid)" }, "alt screen replay: \(screen(altGrid))")
        XCTAssertNil(screen(altGrid).first { $0 == "GOT:before" }, "the alternate screen shows, not the main one")
        try type("x\r")
        XCTAssertNotNil(awaitLine(altGrid) { $0 == "GOT:x" })
    }
}

// Holds a surface's writes and resizes until its attach channel exists.
private final class PendingHost: ExternalTerminalIO, @unchecked Sendable {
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

private final class StatusSpy: TerminalSurfaceDelegate {
    var statuses: [TerminalProgramStatus?] = []
    func surface(_ s: TerminalSurface, programStatusDidChange status: TerminalProgramStatus?) {
        statuses.append(status)
    }
}
