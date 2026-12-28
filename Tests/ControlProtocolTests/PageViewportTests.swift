import ControlProtocol
import Foundation
import Testing
import ZenTermTestSupport

@Suite(.leakChecked)
struct PageViewportTests {
    @Test func aViewportIsTwoWholeNumbersUpToTheLongestSide_orFill() {
        #expect(PageViewport("390x844") == .size(width: 390, height: 844))
        #expect(PageViewport("1x1") == .size(width: 1, height: 1))
        #expect(PageViewport("8192x8192") == .size(width: 8192, height: 8192))
        #expect(PageViewport("fill") == .fill)
        for text in [
            "", "x", "390", "390x", "x844", "0x844", "390x0", "-1x5", "390.5x844", "+390x844", "0390x844", "390X844",
            "390 x 844", "390x844x2", "390x844xa", "8193x1", "1x8193", "Fill",
        ] {
            #expect(PageViewport(text) == nil, "\(text)")
        }
    }

    @Test func onTheWire_aViewportIsAString_andABadOneIsABadRequestWithItsID() throws {
        for (viewport, text) in [(PageViewport.size(width: 768, height: 1024), "768x1024"), (.fill, "fill")] {
            let request = ControlRequest(id: 2, cmd: .pageResize, args: ControlArgs(pane: 41, viewport: viewport))
            let line = try ControlWire.line(request)
            #expect(String(decoding: line, as: UTF8.self).contains(#""viewport":"\#(text)""#))
            #expect(try ControlRequest.decode(line).get() == request)
        }

        let bad = Data(#"{"v":1,"id":7,"cmd":"page.resize","args":{"pane":41,"viewport":"0x5"}}"#.utf8)
        guard case .failure(let rejection) = ControlRequest.decode(bad) else {
            Issue.record("0x5 decoded")
            return
        }
        #expect(rejection.id == 7)
        #expect(rejection.error.code == .badRequest)
    }
}
