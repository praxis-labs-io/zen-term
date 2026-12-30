import ControlProtocol
import XCTest

@testable import ZenTerm

@MainActor
final class ControlResizeTests: XCTestCase {
    private func answer(_ args: ControlArgs, cmd: ControlCommand = .paneResize) -> ControlError? {
        var reply: ControlReply?
        ControlResponder(windows: { [] }, keyWindow: { nil }).respond(
            to: ControlRequest(id: 1, cmd: cmd, args: args)
        ) { reply = $0 }
        guard case .failure(let error)? = reply else { return nil }
        return error
    }

    func test_aResizeTakesOneAxis_asAFractionAboveZeroAndAtMostOne_orPointsAboveZero() {
        let pane = ControlAddress.Pane.token(5)
        for args in [
            ControlArgs(pane: pane), ControlArgs(pane: pane, width: .fraction(0.5), height: .fraction(0.5)),
            ControlArgs(pane: pane, width: .fraction(0)), ControlArgs(pane: pane, height: .fraction(1.5)),
            ControlArgs(pane: pane, width: .points(0)),
        ] {
            XCTAssertEqual(answer(args)?.code, .badRequest, "\(args)")
        }
        XCTAssertEqual(answer(ControlArgs(pane: pane, width: .fraction(1)))?.code, .notFound)
        XCTAssertEqual(answer(ControlArgs(pane: pane, width: .points(440)))?.code, .notFound)
    }

    func test_aPageOpensSized_onlyAlongTheSplitItOpens() {
        for args in [
            ControlArgs(address: "localhost", width: .points(440)),
            ControlArgs(address: "localhost", newTab: true, width: .points(440)),
            ControlArgs(dir: .down, address: "localhost", width: .points(440)),
            ControlArgs(dir: .right, address: "localhost", height: .fraction(0.5)),
            ControlArgs(dir: .right, address: "localhost", width: .points(-1)),
        ] {
            XCTAssertEqual(answer(args, cmd: .pageOpen)?.code, .badRequest, "\(args)")
        }
        XCTAssertNotEqual(
            answer(ControlArgs(dir: .right, address: "localhost", width: .points(440)), cmd: .pageOpen)?.code,
            .badRequest)
    }

    func test_aPageWithAViewportOpensInATab_andTakesNoOtherPlacementOrSize() {
        let phone = PageViewport.size(width: 390, height: 844)
        for args in [
            ControlArgs(dir: .right, address: "localhost", viewport: phone),
            ControlArgs(address: "localhost", drawer: .right, viewport: phone),
            ControlArgs(address: "localhost", scratch: true, viewport: phone),
            ControlArgs(address: "localhost", float: true, viewport: phone),
            ControlArgs(dir: .right, address: "localhost", width: .points(440), viewport: phone),
            ControlArgs(dir: .down, address: "localhost", height: .points(440), viewport: phone),
        ] {
            let error = answer(args, cmd: .pageOpen)
            XCTAssertEqual(error?.code, .badRequest, "\(args)")
            XCTAssertEqual(
                error?.message,
                "page.open takes viewport without dir, drawer, scratch, float, width or height: the page keeps its own size."
            )
        }
        XCTAssertNotEqual(
            answer(ControlArgs(address: "localhost", newTab: true, viewport: phone), cmd: .pageOpen)?.code,
            .badRequest)
    }

    func test_aPageResizeNeedsAViewport_andAPage() {
        XCTAssertEqual(answer(ControlArgs(pane: .token(5)), cmd: .pageResize)?.code, .badRequest)
        XCTAssertEqual(
            answer(ControlArgs(pane: .token(5), viewport: .fill), cmd: .pageResize)?.code, .notFound)
    }

    func test_aDrawerPageTakesNoSplitTabFloatOrSize() {
        for args in [
            ControlArgs(dir: .right, address: "localhost", drawer: .right),
            ControlArgs(address: "localhost", newTab: true, drawer: .right),
            ControlArgs(address: "localhost", float: true, drawer: .bottom),
            ControlArgs(address: "localhost", width: .points(440), drawer: .right),
            ControlArgs(address: "localhost", height: .fraction(0.5), drawer: .bottom),
        ] {
            XCTAssertEqual(answer(args, cmd: .pageOpen)?.code, .badRequest, "\(args)")
        }
        XCTAssertNotEqual(
            answer(ControlArgs(force: true, address: "localhost", drawer: .right), cmd: .pageOpen)?.code, .badRequest)
    }

    func test_aFloatPageRefusesOutliveParent_andOtherPlacementsAllowIt() {
        XCTAssertEqual(
            answer(ControlArgs(address: "localhost", float: true, outliveParent: true), cmd: .pageOpen)?.code,
            .badRequest)
        for args in [
            ControlArgs(address: "localhost", newTab: true, outliveParent: true),
            ControlArgs(dir: .right, address: "localhost", outliveParent: true),
            ControlArgs(address: "localhost", drawer: .right, outliveParent: true),
        ] {
            XCTAssertNotEqual(answer(args, cmd: .pageOpen)?.code, .badRequest, "\(args)")
        }
    }

    func test_pageRecordAppliesOutliveParentWhileKeepingNameAndParent() {
        let caller = ControlCaller(pane: 42)
        let outliving = ControlRequest(
            id: 1, cmd: .pageOpen, args: ControlArgs(name: "spec", address: "localhost", outliveParent: true),
            caller: caller)
        XCTAssertEqual(
            ControlResponder.pageRecord(for: outliving),
            PaneRecord(name: "spec", parent: 42, outlivesParent: true))

        let plain = ControlRequest(
            id: 2, cmd: .pageOpen, args: ControlArgs(name: "spec", address: "localhost"), caller: caller)
        XCTAssertEqual(
            ControlResponder.pageRecord(for: plain),
            PaneRecord(name: "spec", parent: 42, outlivesParent: false))
        XCTAssertEqual(
            ControlResponder.pageRecord(for: plain, parentAddress: "id-air/t7"),
            PaneRecord(name: "spec", parent: 42, parentAddress: "id-air/t7"))

        let explicitFalse = ControlRequest(
            id: 3, cmd: .pageOpen, args: ControlArgs(name: "spec", address: "localhost", outliveParent: false),
            caller: caller)
        XCTAssertEqual(
            ControlResponder.pageRecord(for: explicitFalse),
            PaneRecord(name: "spec", parent: 42, outlivesParent: false))
    }

    func test_pageRecordPutsTheNameOnOneLine_andNothingLeftIsNoName() {
        let named = { (name: String) in
            ControlResponder.pageRecord(
                for: ControlRequest(id: 1, cmd: .pageOpen, args: ControlArgs(name: name, address: "localhost"))
            ).name
        }

        XCTAssertEqual(named("sp\r\nec"), "sp ec")
        XCTAssertNil(named("\n\u{1B}"))
    }
}
