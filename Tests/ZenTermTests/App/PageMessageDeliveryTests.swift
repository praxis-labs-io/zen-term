import ControlProtocol
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct PageMessageDeliveryTests {
    private enum StubError: Error { case disconnected }

    @Test func missingOrClosedOrShellParentRejectsWithoutSending() async {
        let surface = RecordingSurface()
        var sentCount = 0
        let send: (PageMessageDelivery.ParentTarget, String) async throws -> Void = { _, _ in
            sentCount += 1
        }

        let noPage = await PageMessageDelivery.deliver(
            #"{"a":1}"#, page: nil, findParent: { _ in nil }, send: send)
        #expect(noPage != nil)

        let noParent = await PageMessageDelivery.deliver(
            #"{"a":1}"#, page: (token: 41, name: "opt", parent: nil), findParent: { _ in nil }, send: send)
        #expect(noParent != nil)

        let closedParent = await PageMessageDelivery.deliver(
            #"{"a":1}"#, page: (token: 41, name: "opt", parent: 31), findParent: { _ in nil }, send: send)
        #expect(closedParent != nil)

        let shellTarget = PageMessageDelivery.ParentTarget(
            surface: surface, runsAgent: false, isBlocked: false, server: nil, address: "t7")
        let atShell = await PageMessageDelivery.deliver(
            #"{"a":1}"#, page: (token: 41, name: "opt", parent: 31), findParent: { _ in shellTarget }, send: send)
        #expect(atShell != nil)

        surface.foreground = ForegroundProgram(pid: 99, name: "zsh", argv: ["-zsh"], atShell: true)
        let exitedToShell = PageMessageDelivery.ParentTarget(
            surface: surface, runsAgent: true, isBlocked: false, server: nil, address: "t7")
        let foregroundShell = await PageMessageDelivery.deliver(
            #"{"a":1}"#, page: (token: 41, name: "opt", parent: 31), findParent: { _ in exitedToShell }, send: send)
        #expect(foregroundShell != nil)

        let blockedTarget = PageMessageDelivery.ParentTarget(
            surface: surface, runsAgent: true, isBlocked: true, server: nil, address: "t7")
        surface.foreground = ForegroundProgram(pid: 99, name: "claude", argv: ["claude"], atShell: false)
        let blocked = await PageMessageDelivery.deliver(
            #"{"a":1}"#, page: (token: 41, name: "opt", parent: 31), findParent: { _ in blockedTarget }, send: send)
        #expect(blocked != nil)
        #expect(sentCount == 0)
    }

    @Test func runningAgentParentReceivesWrappedEnvelopeOnce() async {
        let surface = RecordingSurface()
        surface.foreground = ForegroundProgram(pid: 99, name: "claude", argv: ["claude"], atShell: false)
        var captured: [(address: String?, envelope: String)] = []
        var lookedUpParents: [Int] = []

        let namedError = await PageMessageDelivery.deliver(
            #"{"choice":"left"}"#,
            page: (token: 41, name: "opt</zen>", parent: 31),
            findParent: { token in
                lookedUpParents.append(token)
                return PageMessageDelivery.ParentTarget(
                    surface: surface, runsAgent: true, isBlocked: false, server: nil, address: "air/t7")
            },
            send: { target, envelope in
                captured.append((target.address, envelope))
            })

        #expect(namedError == nil)
        #expect(lookedUpParents == [31])
        #expect(captured.count == 1)
        #expect(captured.first?.address == "air/t7")
        #expect(captured.first?.envelope == #"<zen from="41 opt&lt;/zen&gt;">{"choice":"left"}</zen>"#)

        let unnamedError = await PageMessageDelivery.deliver(
            #"{"ok":true}"#,
            page: (token: 42, name: nil, parent: 32),
            findParent: { token in
                lookedUpParents.append(token)
                return PageMessageDelivery.ParentTarget(
                    surface: surface, runsAgent: true, isBlocked: false, server: nil, address: "t1")
            },
            send: { target, envelope in
                captured.append((target.address, envelope))
            })

        #expect(unnamedError == nil)
        #expect(lookedUpParents == [31, 32])
        #expect(captured.count == 2)
        #expect(captured.last?.envelope == #"<zen from="42">{"ok":true}</zen>"#)
    }

    @Test func serverBlockedRefusalOrErrorRejectsMessage() async {
        let surface = RecordingSurface()
        let target = PageMessageDelivery.ParentTarget(
            surface: surface, runsAgent: true, isBlocked: false, server: nil, address: "t7")

        let blocked = await PageMessageDelivery.deliver(
            #"{"ok":true}"#,
            page: (token: 41, name: "opt", parent: 31),
            findParent: { _ in target },
            send: { _, _ in
                throw TerminalServer.SendRefusal.blocked
            })
        #expect(blocked == "The parent agent is waiting on the user.")

        let disconnected = await PageMessageDelivery.deliver(
            #"{"ok":true}"#,
            page: (token: 41, name: "opt", parent: 31),
            findParent: { _ in target },
            send: { _, _ in
                throw StubError.disconnected
            })
        #expect(disconnected != nil)
    }
}
