import AppKit
import XCTest

@testable import TerminalKit

final class HerdrCoreAttachTests: HerdrCoreTestCase {
    private static let program = """
        printf 'READY %s\\n' $$
        while read line; do
          case $line in
            size) echo "SIZE:$(stty size)" ;;
            query) stty raw -echo min 0 time 20; printf 'Q\\033[c\\033]11;?\\033\\\\'
              H=$(head -c 400 | od -An -tx1 | tr -d ' \\n'); stty sane
              printf '\\nGOT DA1:%s OSC11:%s\\n' "$(echo $H | grep -o 1b5b3f | wc -l | tr -d ' ')" \
                "$(echo $H | grep -o 1b5d31313b | wc -l | tr -d ' ')" ;;
            status) stty raw -echo min 0 time 20; printf '\\033]7501;?\\007'
              H=$(head -c 400 | od -An -tx1 | tr -d ' \\n'); stty sane
              printf '\\nGOT 7501:%s\\n' "$(echo $H | grep -o 1b5d373530313b | wc -l | tr -d ' ')"
              printf '\\033]7501;state=blocked:app=claude-code:kind=permission\\007' ;;
            alt) printf '\\033[?1049h\\033[2J\\033[HALTSCREEN %s\\n' $$ ;;
            *) echo "GOT:$line" ;;
          esac
        done
        """

    private func runProgram() throws -> String {
        try run(["/bin/sh", "-c", Self.program])
    }

    func test_aCoreTerminalTypesRendersResizesAndAnswersQueriesOnce() throws {
        let terminal = try runProgram()
        let (surface, attachment, grid) = try attachedSurface(to: terminal)
        XCTAssertNotNil(awaitLine(grid) { $0.hasPrefix("READY ") }, "\(screen(grid))")

        try type("hello\r")
        XCTAssertNotNil(awaitLine(grid) { $0 == "GOT:hello" }, "\(screen(grid).filter { !$0.isEmpty })")

        surface.view.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
        let after = try XCTUnwrap(
            waitFor { attachment.resizes.last.map { $0.columns < 60 } == true } ? attachment.resizes.last : nil)
        XCTAssertEqual(after.columns, surface.cellMetrics?.columns)
        try type("size\r")
        XCTAssertNotNil(
            awaitLine(grid) { $0 == "SIZE:\(after.rows) \(after.columns)" },
            "\(attachment.resizes) \(screen(grid).filter { !$0.isEmpty })")
        let facts = try rpc("terminal.get", ["terminal": terminal])
        XCTAssertEqual(facts["cols"] as? Int, after.columns)

        let before = attachment.writes.count
        try type("query\r")
        let answers = try XCTUnwrap(awaitLine(grid) { $0.hasPrefix("GOT DA1:") }, "\(screen(grid))")
        let ours = String(decoding: attachment.writes.dropFirst(before), as: UTF8.self)
        print("SPIKE queries: program received [\(answers)], this surface wrote \(ours.debugDescription)")
        XCTAssertEqual(answers, "GOT DA1:1 OSC11:1", "each query must reach the program answered exactly once")
    }

    func test_whoAnswersTheProgramStatusQueryAndWhereItsReportGoes() throws {
        let terminal = try runProgram()
        let (surface, _, grid) = try attachedSurface(to: terminal)
        let spy = SurfaceSpy()
        surface.delegate = spy
        XCTAssertNotNil(awaitLine(grid) { $0.hasPrefix("READY ") })

        try type("status\r")
        let answers = try XCTUnwrap(awaitLine(grid) { $0.hasPrefix("GOT 7501:") }, "\(screen(grid))")
        var facts: [String: Any] = [:]
        waitFor(5) {
            facts = (try? self.rpc("terminal.get", ["terminal": terminal])) ?? [:]
            return facts["status"] is [String: Any] && !spy.statuses.isEmpty
        }
        print("SPIKE 7501: program got [\(answers)], core status \(facts["status"] ?? "nil")")
        print("SPIKE 7501: surface saw \(spy.statuses)")
        XCTAssertEqual(answers, "GOT 7501:1", "the support query is answered exactly once")
    }

    func test_aFreshSurfaceReattachesAndTheProgramAndScreenSurvive() throws {
        let terminal = try runProgram()
        let (first, firstAttachment, firstGrid) = try attachedSurface(to: terminal)
        let ready = try XCTUnwrap(awaitLine(firstGrid) { $0.hasPrefix("READY ") })
        let pid = String(ready.dropFirst("READY ".count))
        try type("before\r")
        XCTAssertNotNil(awaitLine(firstGrid) { $0 == "GOT:before" })

        firstAttachment.detach()
        attachments.removeAll { $0 === firstAttachment }
        first.view.removeFromSuperview()
        first.terminate()

        let alive = try rpc("terminal.get", ["terminal": terminal])
        XCTAssertEqual(alive["state"] as? String, "live")
        XCTAssertEqual((alive["pid"] as? Int).map(String.init), pid)

        let (_, _, grid) = try attachedSurface(to: terminal)
        XCTAssertNotNil(awaitLine(grid) { $0 == "GOT:before" }, "replay lost the screen: \(screen(grid))")
        try type("after\r")
        XCTAssertNotNil(awaitLine(grid) { $0 == "GOT:after" }, "the same program answers after reattach")

        try type("alt\r")
        XCTAssertNotNil(awaitLine(grid) { $0 == "ALTSCREEN \(pid)" })
        attachments.last?.detach()
        attachments.removeLast()
        surfaces.last?.view.removeFromSuperview()
        surfaces.last?.terminate()

        let (_, _, altGrid) = try attachedSurface(to: terminal)
        XCTAssertNotNil(awaitLine(altGrid) { $0 == "ALTSCREEN \(pid)" }, "alt screen replay: \(screen(altGrid))")
        XCTAssertNil(screen(altGrid).first { $0 == "GOT:before" }, "the alternate screen shows, not the main one")
        try type("x\r")
        XCTAssertNotNil(awaitLine(altGrid) { $0 == "GOT:x" })
    }
}
