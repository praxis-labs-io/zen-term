import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct PaneGeometryTests {
    @Test func aFloatsChrome_isItsCard_theOverlaysChildThatHoldsTheContent() throws {
        let content = NSView()
        let overlay = SurfaceFloatOverlay(
            content: content, widthFraction: 0.5, heightFraction: 0.5, contentInset: 0, cornerRadius: 0,
            onDismiss: {})

        let chrome = try #require(PaneGeometry.chrome(of: content))

        #expect(chrome.superview === overlay)
        #expect(content.isDescendant(of: chrome))
    }

    @Test func aFrameInAnUnflippedView_isMeasuredFromTheTop() {
        let target = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let child = NSView(frame: NSRect(x: 10, y: 200, width: 50, height: 60))
        target.addSubview(child)

        #expect(PaneGeometry.flipped(child, in: target) == CGRect(x: 10, y: 40, width: 50, height: 60))
    }
}
