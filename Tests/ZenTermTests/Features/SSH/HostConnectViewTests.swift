import Testing

@testable import ZenTerm

@MainActor
struct HostConnectViewTests {
    @Test func theEmblemIsTheAliasSignature() {
        let host = SSHHostID(alias: "devbox")
        let view = HostConnectView(
            host: host, name: "devbox", status: .online, destination: nil, onConnect: {}, onFocusRequest: {})

        #expect(view.emblemForTesting.litForTesting == HostSignature.cells(of: host))
    }
}
