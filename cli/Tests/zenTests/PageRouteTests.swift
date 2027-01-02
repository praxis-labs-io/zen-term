import ControlProtocol
import XCTest

@testable import zen

final class PageRouteTests: XCTestCase {
    private let relay = AppRelay(server: MachineServer.resolve(environment: [:]), terminal: "t1", core: "mac")
    private let shown = ControlClient(path: "/app.sock", caller: ControlCaller(pane: 4, cwd: "/"))
    private let unshown = ControlClient(path: "/app.sock", caller: nil)

    func test_inAPaneAnotherMacStarted_thatMacsAppAnswersBeforeThisMachinesOwn() async throws {
        let route = try await PageRoute.choose(found: unshown, named: false) { [relay] in relay }
        guard case .relay(let picked) = route else {
            return XCTFail("expected the relay, got \(String(describing: route))")
        }
        XCTAssertEqual(picked.core, "mac")
    }

    func test_anAppThatShowsThisPane_orThatWasNamed_answersWithoutTheRelay() async throws {
        for (client, named) in [(shown, false), (unshown, true)] {
            let route = try await PageRoute.choose(found: client, named: named) {
                XCTFail("the relay was looked up")
                return nil
            }
            guard case .app = route else { return XCTFail("expected the app, got \(String(describing: route))") }
        }
    }

    func test_withNoRelay_theAppFoundAnswers_andWithNeitherNothingDoes() async throws {
        guard case .app = try await PageRoute.choose(found: unshown, named: false, relay: { nil }) else {
            return XCTFail("expected the app")
        }
        let none = try await PageRoute.choose(found: nil, named: false, relay: { nil })
        XCTAssertNil(none)
    }
}
