import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct SSHHostAddressTests {
    private let devbox = SSHHostID(alias: "devbox")

    @Test func anAddressThatOnlyRepeatsTheAliasIsHidden() {
        let center = SSHHostStatusCenter()

        center.setDestination("devbox", host: devbox)

        #expect(center.address(of: devbox) == nil, "the name already says devbox")
    }

    @Test func anAddressThatSaysMoreThanTheAliasIsShown() {
        let center = SSHHostStatusCenter()
        center.setDestination("devbox", host: devbox)

        center.setDestination("drew@10.0.0.12", host: devbox)

        #expect(center.address(of: devbox) == "drew@10.0.0.12")
    }
}
