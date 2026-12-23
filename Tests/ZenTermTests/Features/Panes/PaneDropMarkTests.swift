import CoreGraphics
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct PaneDropMarkTests {
    private let tab = CGRect(x: 0, y: 0, width: 1000, height: 600)
    private let size = CGSize(width: 120, height: 24)

    private func tag(_ shape: PaneDropMark.Shape) -> CGRect? {
        PaneDropMark(shape: shape, label: "Bottom Drawer").tagFrame(of: size, in: tab)
    }

    @Test func anAreaHoldsItsOwnLabel() {
        #expect(tag(.area(CGRect(x: 0, y: 0, width: 500, height: 600))) == nil)
    }

    @Test func aBottomBarsLabelSitsAboveItsMiddle_clearOfTheBar() throws {
        let bar = CGRect(x: 0, y: 580, width: 1000, height: 20)
        let tag = try #require(tag(.bar(bar, .bottom)))
        #expect(tag.size == size)
        #expect(tag.midX == bar.midX)
        #expect(tag.maxY < bar.minY)
        #expect(tab.contains(tag))
    }

    @Test func aRightBarsLabelSitsLeftOfItsMiddle_clearOfTheBar() throws {
        let bar = CGRect(x: 980, y: 0, width: 20, height: 600)
        let tag = try #require(tag(.bar(bar, .right)))
        #expect(tag.midY == bar.midY)
        #expect(tag.maxX < bar.minX)
        #expect(tab.contains(tag))
    }

    @Test func aLinesLabelSitsOnItsMiddle_andStaysInsideTheTab() throws {
        let divider = try #require(tag(.line(CGRect(x: 499, y: 0, width: 2, height: 600))))
        #expect(divider.midX == 500 && divider.midY == 300)
        for line in [
            CGRect(x: 0, y: 0, width: 2, height: 600), CGRect(x: 998, y: 0, width: 2, height: 600),
            CGRect(x: 0, y: 0, width: 1000, height: 2), CGRect(x: 0, y: 598, width: 1000, height: 2),
        ] {
            let tag = try #require(tag(.line(line)))
            #expect(tab.contains(tag), "the label of the line at \(line) left the tab")
            #expect(tag.minX > tab.minX && tag.maxX < tab.maxX && tag.minY > tab.minY && tag.maxY < tab.maxY)
        }
    }
}
