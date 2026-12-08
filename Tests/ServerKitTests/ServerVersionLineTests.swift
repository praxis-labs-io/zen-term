import Testing
import ZenTermTestSupport

@testable import ServerKit

@Suite(.leakChecked)
struct ServerVersionLineTests {
    @Test func theVersionIsTheWordAfterTheProgramName() {
        #expect(ServerEndpoint.version(inVersionLine: "hc 0.1.22\n") == "0.1.22")
    }

    @Test func aStampedBuildIsNotReadAsTheVersion() {
        #expect(ServerEndpoint.version(inVersionLine: "hc 0.1.22 (build 939036122415-dirty)\n") == "0.1.22")
    }

    @Test func aLineWithNoVersionHasNone() {
        #expect(ServerEndpoint.version(inVersionLine: "hc\n") == nil)
        #expect(ServerEndpoint.version(inVersionLine: "") == nil)
    }
}
