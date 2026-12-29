import CoreGraphics
import Testing
import ZenTermTestSupport

@testable import PageKit

@Suite(.leakChecked)
struct PageElementBoxTests {
    @Test func aBoxBetweenPoints_isDrawnInWholePoints_andCroppedToItsOwnWidth() {
        let box = CGRect(x: 10.25, y: 20, width: 100, height: 40)

        let rect = PageElementBox.viewRect(of: box, in: CGSize(width: 400, height: 300))

        #expect(rect == CGRect(x: 10, y: 20, width: 101, height: 40))
        #expect(PageElementBox.crop(of: box, in: rect, scale: 2) == CGRect(x: 1, y: 0, width: 200, height: 80))
    }

    @Test func aBoxThatEndsJustPastTheView_staysInsideTheViewAndItsImage() {
        let box = CGRect(x: 0, y: 0.4, width: 400, height: 300)

        let rect = PageElementBox.viewRect(of: box, in: CGSize(width: 400, height: 300))

        #expect(rect == CGRect(x: 0, y: 0, width: 400, height: 300))
        #expect(PageElementBox.crop(of: box, in: rect, scale: 2) == CGRect(x: 0, y: 1, width: 800, height: 599))
    }

    @Test func aBoxThinnerThanAPixel_hasNoCrop() {
        let box = CGRect(x: 10.1, y: 0, width: 0.1, height: 20)

        let rect = PageElementBox.viewRect(of: box, in: CGSize(width: 400, height: 300))

        #expect(PageElementBox.crop(of: box, in: rect, scale: 1) == nil)
    }

    @Test func aViewOfAFractionalSize_isDrawnInWholePoints() {
        let box = CGRect(x: 0, y: 0, width: 1400.5, height: 900.5)

        let rect = PageElementBox.viewRect(of: box, in: CGSize(width: 1400.5, height: 900.5))

        #expect(rect == CGRect(x: 0, y: 0, width: 1400, height: 900))
    }
}
