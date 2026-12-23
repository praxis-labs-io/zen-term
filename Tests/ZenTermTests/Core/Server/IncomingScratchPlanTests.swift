import Foundation
import LayoutKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct IncomingScratchPlanTests {
    private static func page(_ token: Int, url: String = "about:blank", agentID: String? = nil)
        -> LayoutDocument.Terminal
    {
        LayoutDocument.Terminal(cwd: nil, page: LayoutDocument.Page(url: url, token: token, agentID: agentID))
    }

    private static func tab(
        _ panes: [LayoutDocument.Terminal], scratch: LayoutDocument.Terminal? = nil
    ) -> LayoutDocument.Tab {
        LayoutDocument.Tab(
            key: UUID(), name: nil,
            panes: panes.dropFirst().reduce(.leaf(panes[0])) {
                .split(axis: .vertical, ratio: 0.5, a: $0, b: .leaf($1))
            }, drawers: LayoutDocument.Drawers(), scratch: scratch, floats: [])
    }

    @Test func aTerminalStaysWhenUnchangedOrWhenTheDocumentOmitsScratch() {
        let same = LayoutDocument.Terminal(cwd: nil, terminal: "t2")
        let withSame = Self.tab([.init(cwd: nil, terminal: "t1")], scratch: same)
        let without = Self.tab([.init(cwd: nil, terminal: "t1")], scratch: nil)

        #expect(
            IncomingScratchPlan(current: .terminal(address: "t2"), listed: withSame, inTransit: false, wasShown: false)
                .action == .keep)
        #expect(
            IncomingScratchPlan(current: .terminal(address: "t2"), listed: without, inTransit: false, wasShown: false)
                .action == .keep)
        #expect(
            IncomingScratchPlan(current: .terminal(address: nil), listed: withSame, inTransit: false, wasShown: false)
                .action == .keep)
    }

    @Test func aSwappedTerminalReplacesAndRevealsOnlyWhenWasShown() {
        let incoming = LayoutDocument.Terminal(cwd: nil, terminal: "t3")
        let listed = Self.tab([.init(cwd: nil, terminal: "t1")], scratch: incoming)

        #expect(
            IncomingScratchPlan(current: .terminal(address: "t2"), listed: listed, inTransit: true, wasShown: false)
                .action == .replace(endsCurrent: true, arrival: .direct(incoming), reveals: false))
        #expect(
            IncomingScratchPlan(current: .terminal(address: "t2"), listed: listed, inTransit: true, wasShown: true)
                .action == .replace(endsCurrent: true, arrival: .direct(incoming), reveals: true))
    }

    @Test func anEmptyScratchAdoptsAnUnambiguousAddress_andSkipsMissingOrDuplicatedOnes() {
        let fresh = LayoutDocument.Terminal(cwd: nil, terminal: "t9")
        let unique = Self.tab([.init(cwd: nil, terminal: "t1")], scratch: fresh)
        #expect(
            IncomingScratchPlan(current: nil, listed: unique, inTransit: false, wasShown: false).action
                == .replace(endsCurrent: false, arrival: .adopting(fresh), reveals: false))

        let noAddress = Self.tab([.init(cwd: nil, terminal: "t1")], scratch: LayoutDocument.Terminal(cwd: "/tmp"))
        #expect(IncomingScratchPlan(current: nil, listed: noAddress, inTransit: false, wasShown: true).action == .keep)

        let duplicate = Self.tab(
            [.init(cwd: nil, terminal: "t1")], scratch: LayoutDocument.Terminal(cwd: nil, terminal: "t1"))
        #expect(IncomingScratchPlan(current: nil, listed: duplicate, inTransit: false, wasShown: true).action == .keep)
    }

    @Test func aPageFollowsSameTokenAndAgent_clearsWhenDropped_andReplacesATerminal() {
        let page = Self.page(7, url: "https://example.com", agentID: "a1")
        let listed = Self.tab([.init(cwd: nil, terminal: "t1")], scratch: page)
        let dropped = Self.tab([.init(cwd: nil, terminal: "t1")], scratch: nil)

        #expect(
            IncomingScratchPlan(
                current: .page(token: 7, agentID: "a1"), listed: listed, inTransit: false, wasShown: true
            )
            .action == .followPage(page))
        #expect(
            IncomingScratchPlan(
                current: .page(token: 7, agentID: "a2"), listed: listed, inTransit: false, wasShown: true
            )
            .action == .replace(endsCurrent: true, arrival: .direct(page), reveals: true))
        #expect(
            IncomingScratchPlan(
                current: .page(token: 7, agentID: "a1"), listed: dropped, inTransit: false, wasShown: true
            )
            .action == .replace(endsCurrent: true, arrival: nil, reveals: false))
        #expect(
            IncomingScratchPlan(current: .terminal(address: "t2"), listed: listed, inTransit: false, wasShown: false)
                .action == .replace(endsCurrent: true, arrival: .direct(page), reveals: false))
        #expect(
            IncomingScratchPlan(current: nil, listed: listed, inTransit: false, wasShown: false).action
                == .replace(endsCurrent: false, arrival: .direct(page), reveals: false))
    }
}
