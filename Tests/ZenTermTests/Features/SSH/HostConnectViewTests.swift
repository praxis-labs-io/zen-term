import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct HostConnectViewTests {
    @Test func theEmblemIsTheAliasSignature() {
        let host = SSHHostID(alias: "devbox")
        let view = HostConnectView(
            host: host, name: "devbox", status: .online, destination: nil, onConnect: {}, onFocusRequest: {})

        #expect(view.emblemForTesting.litForTesting == MachineSignature.cells(of: host.alias))
    }

    private func connectView() -> HostConnectView {
        HostConnectView(
            host: SSHHostID(alias: "devbox"), name: "devbox", status: .online, destination: nil, onConnect: {},
            onFocusRequest: {})
    }

    @Test func aLongPromptShowsWholeWithoutItsUserAtHostPrefix() {
        let view = connectView()
        let prompt =
            "(me@devbox) Enter the six digit code from the authenticator app on your phone to finish signing in"

        view.setLogin(
            HostConnectView.Login(
                question: MachineLoginQuestion(prompt: MachineLoginPrompt.parse(prompt), isRetry: false), output: []))

        #expect(view.messageLabelForTesting.stringValue == String(prompt.dropFirst("(me@devbox) ".count)))
    }

    @Test func anAddressLineHidesAgainOnceItHasNothingToSay() {
        let view = connectView()
        view.setDestination("drew@10.0.0.12")
        #expect(view.destinationForTesting == "drew@10.0.0.12")

        view.setDestination(nil)

        #expect(view.destinationForTesting == nil)
    }
}
