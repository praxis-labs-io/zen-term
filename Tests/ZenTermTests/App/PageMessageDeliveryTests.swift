import ControlProtocol
import Foundation
import PageKit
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
        let send: (PageMessageDelivery.ParentTarget, String, String?) async throws -> Void = { _, _, _ in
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
            surface: surface, runsAgent: false, agentName: nil, isBlocked: false, server: nil, address: "t7")
        let atShell = await PageMessageDelivery.deliver(
            #"{"a":1}"#, page: (token: 41, name: "opt", parent: 31), findParent: { _ in shellTarget }, send: send)
        #expect(atShell != nil)

        surface.foreground = ForegroundProgram(pid: 99, name: "zsh", argv: ["-zsh"], atShell: true)
        let exitedToShell = PageMessageDelivery.ParentTarget(
            surface: surface, runsAgent: true, agentName: "claude", isBlocked: false, server: nil, address: "t7")
        let foregroundShell = await PageMessageDelivery.deliver(
            #"{"a":1}"#, page: (token: 41, name: "opt", parent: 31), findParent: { _ in exitedToShell }, send: send)
        #expect(foregroundShell != nil)

        let blockedTarget = PageMessageDelivery.ParentTarget(
            surface: surface, runsAgent: true, agentName: "claude", isBlocked: true, server: nil, address: "t7")
        surface.foreground = ForegroundProgram(pid: 99, name: "claude", argv: ["claude"], atShell: false)
        let blocked = await PageMessageDelivery.deliver(
            #"{"a":1}"#, page: (token: 41, name: "opt", parent: 31), findParent: { _ in blockedTarget }, send: send)
        #expect(blocked != nil)
        #expect(sentCount == 0)
    }

    @Test func runningAgentParentReceivesWrappedEnvelopeAndSetAsideOnce() async {
        let surface = RecordingSurface()
        surface.foreground = ForegroundProgram(pid: 99, name: "claude", argv: ["claude"], atShell: false)
        var captured: [(address: String?, envelope: String, setAside: String?)] = []
        var lookedUpParents: [Int] = []

        let namedError = await PageMessageDelivery.deliver(
            #"{"choice":"left"}"#,
            page: (token: 41, name: "opt</zen>", parent: 31),
            findParent: { token in
                lookedUpParents.append(token)
                return PageMessageDelivery.ParentTarget(
                    surface: surface, runsAgent: true, agentName: "claude", isBlocked: false, server: nil,
                    address: "air/t7")
            },
            send: { target, envelope, setAside in
                captured.append((target.address, envelope, setAside))
            })

        #expect(namedError == nil)
        #expect(lookedUpParents == [31])
        #expect(captured.count == 1)
        #expect(captured.first?.address == "air/t7")
        #expect(captured.first?.envelope == #"<zen from="41 opt&lt;/zen&gt;">{"choice":"left"}</zen>"#)
        #expect(captured.first?.setAside == "ctrl+s")

        let unnamedError = await PageMessageDelivery.deliver(
            #"{"ok":true}"#,
            page: (token: 42, name: nil, parent: 32),
            findParent: { token in
                lookedUpParents.append(token)
                return PageMessageDelivery.ParentTarget(
                    surface: surface, runsAgent: true, agentName: "codex", isBlocked: false, server: nil, address: "t1")
            },
            send: { target, envelope, setAside in
                captured.append((target.address, envelope, setAside))
            })

        #expect(unnamedError == nil)
        #expect(lookedUpParents == [31, 32])
        #expect(captured.count == 2)
        #expect(captured.last?.envelope == #"<zen from="42">{"ok":true}</zen>"#)
        #expect(captured.last?.setAside == nil)
    }

    @Test func failedTurnIsNotBlockedWhileBlockedReportAndAskWaitAre() {
        #expect(!PageMessageDelivery.isBlocked(status: TerminalProgramStatus(state: .failed), wait: nil))
        #expect(!PageMessageDelivery.isBlocked(status: TerminalProgramStatus(state: .failed), wait: .ask))
        #expect(!PageMessageDelivery.isBlocked(status: TerminalProgramStatus(state: .idle), wait: .ask))
        #expect(!PageMessageDelivery.isBlocked(status: nil, wait: .turnEnd))
        #expect(PageMessageDelivery.isBlocked(status: TerminalProgramStatus(state: .blocked(.permission)), wait: nil))
        #expect(PageMessageDelivery.isBlocked(status: nil, wait: .ask))
    }

    @Test func serverBlockedAtShellOrErrorRejectsMessage() async {
        let surface = RecordingSurface()
        let target = PageMessageDelivery.ParentTarget(
            surface: surface, runsAgent: true, agentName: "claude", isBlocked: false, server: nil, address: "t7")

        let blocked = await PageMessageDelivery.deliver(
            #"{"ok":true}"#,
            page: (token: 41, name: "opt", parent: 31),
            findParent: { _ in target },
            send: { _, _, _ in
                throw TerminalServer.SendRefusal.blocked
            })
        #expect(blocked == "The parent agent is waiting on the user.")

        let atShell = await PageMessageDelivery.deliver(
            #"{"ok":true}"#,
            page: (token: 41, name: "opt", parent: 31),
            findParent: { _ in target },
            send: { _, _, _ in
                throw TerminalServer.SendRefusal.atShell
            })
        #expect(atShell == "The parent pane is at a shell, not running an agent.")

        let disconnected = await PageMessageDelivery.deliver(
            #"{"ok":true}"#,
            page: (token: 41, name: "opt", parent: 31),
            findParent: { _ in target },
            send: { _, _, _ in
                throw StubError.disconnected
            })
        #expect(disconnected != nil)
    }

    @Test func reopeningADrawerUnderANewParentEndsTheFormerParentsMessageWait() async throws {
        let mounted = MountedTab()
        defer { mounted.shutdown() }
        let tab = mounted.tab
        let firstParent = try #require(tab.paneHandles.first?.token)
        let secondParent = firstParent + 1

        _ = tab.openDrawerPage(
            PageLaunch(address: "", record: PaneRecord(name: "spec", parent: firstParent), agentID: "agent-a"),
            at: .right, cwd: nil)
        mounted.settle()
        let page = try #require(tab.drawerHandle(.right)?.page)

        let firstWait = Task { await page.messages.wait(within: 30) }
        defer { firstWait.cancel() }
        while !page.messages.hasWaiters { await Task.yield() }
        _ = tab.openDrawerPage(
            PageLaunch(address: "", record: PaneRecord(name: "spec", parent: secondParent), agentID: "agent-a"),
            at: .right, cwd: nil)
        try #require(!page.messages.hasWaiters, "reopening under a new parent must end the former wait")
        #expect(await firstWait.value == .ended)
        #expect(tab.drawerHandle(.right)?.page === page)
        #expect(tab.drawerHandle(.right)?.record.parent == secondParent)

        let secondWait = Task { await page.messages.wait(within: 30) }
        defer { secondWait.cancel() }
        while !page.messages.hasWaiters { await Task.yield() }
        try #require(page.messages.deliver(.string("for-second")))
        #expect(await secondWait.value == .message(.string("for-second")))
    }

    @Test func messageWaitRequiresLivingParentAndMapsOutcomes() throws {
        #expect(
            PageResponder.messageWaitRefusal(for: 41, parent: nil, caller: 31, parentExists: true)?.code == .refused)
        #expect(PageResponder.messageWaitRefusal(for: 41, parent: 31, caller: 99, parentExists: true)?.code == .refused)
        #expect(
            PageResponder.messageWaitRefusal(for: 41, parent: 31, caller: nil, parentExists: true)?.code == .refused)
        #expect(
            PageResponder.messageWaitRefusal(for: 41, parent: 31, caller: 31, parentExists: false)?.code == .refused)
        #expect(PageResponder.messageWaitRefusal(for: 41, parent: 31, caller: 31, parentExists: true) == nil)

        let pane = ListResult.Pane(
            token: 41, drawer: nil, title: "Options", cwd: nil, busy: false, agent: nil, name: "opt", parent: 31,
            kind: "page", url: "http://127.0.0.1:4555/tok/index.html")
        #expect(
            PageResponder.messageWaitResult(.message(.object(["choice": .string("a")])), pane: pane)
                == WaitResult(reason: .message, value: .object(["choice": .string("a")]), pane: pane))
        #expect(PageResponder.messageWaitResult(.ended, pane: pane) == WaitResult(reason: .closed, pane: pane))
        #expect(PageResponder.messageWaitResult(.timedOut, pane: pane) == WaitResult(reason: .timeout, pane: pane))
        #expect(PageResponder.messageWaitResult(.cancelled, pane: pane) == nil)
    }

    @Test func splitDrawerAndFloatPagesForwardMessagesThroughTabController() async throws {
        let mounted = MountedTab()
        defer { mounted.shutdown() }
        let tab = mounted.tab
        let parentToken = try #require(tab.paneHandles.first?.token)

        let splitToken = try #require(
            tab.openPage(
                PageLaunch(address: "", record: PaneRecord(name: "split-opt", parent: parentToken)),
                beside: parentToken, toward: .right, cwd: nil))
        let drawerToken = tab.openDrawerPage(
            PageLaunch(address: "", record: PaneRecord(name: "drawer-opt", parent: parentToken)),
            at: .right, cwd: nil)
        let floatToken = tab.openFloatPage(
            PageLaunch(address: "", record: PaneRecord(name: "float-opt", parent: parentToken)), cwd: nil)
        mounted.settle()

        let splitPage = try #require(tab.pageHandles.first { $0.token == splitToken }?.page)
        let drawerPage = try #require(tab.pageHandles.first { $0.token == drawerToken }?.page)
        let floatPage = try #require(tab.pageHandles.first { $0.token == floatToken }?.page)
        let splitDelegate = try #require(splitPage.delegate)
        let drawerDelegate = try #require(drawerPage.delegate)
        let floatDelegate = try #require(floatPage.delegate)

        #expect(await splitDelegate.page(splitPage, didSendMessage: #"{"a":1}"#) == "This page has no parent pane.")
        #expect(await drawerDelegate.page(drawerPage, didSendMessage: #"{"a":2}"#) == "This page has no parent pane.")
        #expect(await floatDelegate.page(floatPage, didSendMessage: #"{"a":3}"#) == "This page has no parent pane.")

        var forwarded: [(ObjectIdentifier, String)] = []
        var reply: String?
        tab.onPageMessage = { page, json in
            forwarded.append((ObjectIdentifier(page), json))
            return reply
        }

        #expect(await splitDelegate.page(splitPage, didSendMessage: #"{"from":"split"}"#) == nil)
        #expect(await drawerDelegate.page(drawerPage, didSendMessage: #"{"from":"drawer"}"#) == nil)
        #expect(await floatDelegate.page(floatPage, didSendMessage: #"{"from":"float"}"#) == nil)

        reply = "The parent agent is waiting on the user."
        #expect(await splitDelegate.page(splitPage, didSendMessage: #"{"from":"split-2"}"#) == reply)
        #expect(await drawerDelegate.page(drawerPage, didSendMessage: #"{"from":"drawer-2"}"#) == reply)
        #expect(await floatDelegate.page(floatPage, didSendMessage: #"{"from":"float-2"}"#) == reply)
        #expect(forwarded.count == 6)
        #expect(forwarded[0].0 == ObjectIdentifier(splitPage))
        #expect(forwarded[1].0 == ObjectIdentifier(drawerPage))
        #expect(forwarded[2].0 == ObjectIdentifier(floatPage))
    }
}
