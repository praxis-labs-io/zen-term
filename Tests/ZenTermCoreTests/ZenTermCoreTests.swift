import Testing
import ZenTermCore
import ZenTermTestSupport

@Suite(.leakChecked)
struct ZenTermCoreTests {
    @Test func coreVersionRoundTripsAcrossUniFFI() {
        #expect(coreVersion() == "0.1.0")
    }
}
