import PaneKit
import XCTest

@testable import ZenTerm

@MainActor
final class NavRegistryTests: XCTestCase {
    private func makeRegistry() -> NavRegistry { NavRegistry() }

    private func recording(_ registry: NavRegistry) -> NavRegistry {
        registry.recordsIssuedTokens = true
        return registry
    }

    func test_mintToken_isMonotonic() {
        let registry = makeRegistry()
        let a = registry.mintToken()
        let b = registry.mintToken()
        let c = registry.mintToken()
        XCTAssertEqual([b, c], [a + 1, a + 2])
    }

    func test_aRestoredToken_isKept_andLaterMintsStartAboveIt() {
        let registry = makeRegistry()
        let first = registry.mintToken()

        let restored = registry.mintToken(restoring: first + 40)

        XCTAssertEqual(restored, first + 40)
        XCTAssertEqual(registry.mintToken(), first + 41)
    }

    func test_aRestoredTokenALivePaneHolds_getsAFreshOne() {
        let registry = makeRegistry()
        let live = registry.mintToken()
        registry.register(token: live) { _ in }

        let restored = registry.mintToken(restoring: live)

        XCTAssertNotEqual(restored, live)
        XCTAssertGreaterThan(restored, live)
    }

    func test_aRelaunchedRegistry_mintsAboveEveryTokenTheLastOneIssued() throws {
        let suite = "zenterm-nav-tokens-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let before = recording(NavRegistry(defaults: defaults, flavor: "app"))
        let stale = (0..<3).map { _ in before.mintToken() }

        let relaunched = recording(NavRegistry(defaults: defaults, flavor: "app"))

        XCTAssertFalse(stale.contains { relaunched.isLive(token: $0) })
        XCTAssertGreaterThan(relaunched.mintToken(), try XCTUnwrap(stale.max()))
        XCTAssertEqual(
            defaults.integer(forKey: NavRegistry.highestIssuedTokenKey(flavor: "app")), try XCTUnwrap(stale.max()) + 1)
    }

    func test_aSecondInstanceOfTheFlavor_neverLowersTheStoredHighestToken() throws {
        let suite = "zenterm-nav-tokens-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = recording(NavRegistry(defaults: defaults, flavor: "app"))
        let second = NavRegistry(defaults: defaults, flavor: "app")
        let issued = (0..<10).map { _ in first.mintToken() }

        _ = second.mintToken()

        XCTAssertGreaterThan(
            recording(NavRegistry(defaults: defaults, flavor: "app")).mintToken(), try XCTUnwrap(issued.max()))
    }

    func test_aRegistryNotRecording_leavesTheStoredHighestTokenAlone() throws {
        let suite = "zenterm-nav-tokens-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(40, forKey: NavRegistry.highestIssuedTokenKey(flavor: "app"))
        let pidPathInstance = NavRegistry(defaults: defaults, flavor: "app")

        XCTAssertEqual(pidPathInstance.mintToken(), 41)
        XCTAssertEqual(defaults.integer(forKey: NavRegistry.highestIssuedTokenKey(flavor: "app")), 40)
    }

    func test_eachFlavor_countsItsOwnTokens() throws {
        let suite = "zenterm-nav-tokens-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let app = recording(NavRegistry(defaults: defaults, flavor: "app"))
        _ = (0..<5).map { _ in app.mintToken() }

        XCTAssertEqual(NavRegistry(defaults: defaults, flavor: "dev-app").mintToken(), 1)
    }

    func test_route_invokesRegisteredClosure() {
        let registry = makeRegistry()
        let token = registry.mintToken()
        var received: Direction?
        registry.register(token: token) { received = $0 }

        registry.route(focus: token, .right)

        XCTAssertEqual(received, .right)
    }

    func test_route_unknownTokenIsNoOp() {
        let registry = makeRegistry()
        registry.route(focus: 999, .left)
    }

    func test_unregister_stopsRouting() {
        let registry = makeRegistry()
        let token = registry.mintToken()
        var calls = 0
        registry.register(token: token) { _ in calls += 1 }

        registry.unregister(token: token)
        registry.route(focus: token, .up)

        XCTAssertEqual(calls, 0)
    }

    func test_setVim_togglesFlag() {
        let registry = makeRegistry()
        let token = registry.mintToken()
        XCTAssertFalse(registry.isVim(token: token))

        registry.setVim(token: token, true)
        XCTAssertTrue(registry.isVim(token: token))

        registry.setVim(token: token, false)
        XCTAssertFalse(registry.isVim(token: token))
    }

    func test_unregister_clearsVimFlag() {
        let registry = makeRegistry()
        let token = registry.mintToken()
        registry.setVim(token: token, true)

        registry.unregister(token: token)

        XCTAssertFalse(registry.isVim(token: token))
    }
}
