import AppKit
import TerminalKit
import WorktreeKit
import XCTest

@testable import ZenTerm

@MainActor
final class MachineRedialTests: XCTestCase {
    private let wakes = NotificationCenter()
    private var networkUp: (@MainActor () -> Void)?
    private var dialed: [String] = []
    private var finish: [String: @MainActor (Error?) -> Void] = [:]
    private var machines: [TerminalKit.Machine] = [
        .init(id: "1", name: "air", state: .unreachable),
        .init(id: "2", name: "box", state: .connecting),
        .init(id: "3", name: "mini", state: .connected),
        .init(id: "4", name: "pi", state: .needsLogin),
        .init(id: "5", name: "nas", state: .needsUpdate),
    ]
    private var redial: MachineRedial!

    override func setUp() {
        super.setUp()
        redial = MachineRedial(
            machines: { [unowned self] in machines },
            dial: { [unowned self] name, done in
                dialed.append(name)
                finish[name] = done
            },
            wakes: wakes,
            watchNetwork: { [unowned self] onUp in
                networkUp = onUp
                return self
            })
    }

    override func tearDown() {
        redial = nil
        super.tearDown()
    }

    func test_waking_dialsEachUnreachableMachine() {
        wakes.post(name: NSWorkspace.didWakeNotification, object: nil)

        XCTAssertEqual(dialed, ["air"])
    }

    func test_aNetworkChange_dialsEachUnreachableMachine() {
        networkUp?()

        XCTAssertEqual(dialed, ["air"])
    }

    func test_aBackgroundRedial_leavesAMachineThatIsDialingOrNeedsAPerson() {
        machines = machines.filter { $0.state != .unreachable }

        wakes.post(name: NSWorkspace.didWakeNotification, object: nil)
        networkUp?()

        XCTAssertEqual(dialed, [])
    }

    func test_reconnect_dialsTheMachineWhateverItsState() {
        redial.reconnect("mini")

        XCTAssertEqual(dialed, ["mini"])
    }

    func test_aDialAskedForMidDial_runsOnceThatDialEnds() {
        wakes.post(name: NSWorkspace.didWakeNotification, object: nil)
        networkUp?()
        redial.reconnect("air")
        XCTAssertEqual(dialed, ["air"])

        finish["air"]?(nil)
        XCTAssertEqual(dialed, ["air", "air"])

        finish["air"]?(nil)
        XCTAssertEqual(dialed, ["air", "air"])
    }

    private struct Refused: Error {}

    func test_aReconnect_hearsHowTheDialsItJoinedEnded() {
        var heard: [String] = []
        redial.reconnect("air") { heard.append($0 == nil ? "ok" : "failed") }
        redial.reconnect("air") { heard.append($0 == nil ? "second ok" : "second failed") }

        finish["air"]?(nil)
        XCTAssertEqual(heard, [], "the second ask runs another dial, and both wait for it")
        finish["air"]?(Refused())

        XCTAssertEqual(heard, ["failed", "second failed"])
        finish["air"] = nil
        redial.reconnect("air")
        finish["air"]?(nil)
        XCTAssertEqual(heard.count, 2, "a reconnect that heard its end hears nothing more")
    }
}
