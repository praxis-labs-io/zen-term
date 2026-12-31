import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct ShowcaseWindowTests {
    @Test func tabStepsFromTheNearestStopAroundTheFocusedView() {
        let outer = NSView()
        let nested = NSView()
        let content = NSView()
        outer.addSubview(nested)
        nested.addSubview(content)
        let stops = [NSView(), outer, NSView()]
        let current = ShowcaseWindow.containingStop(of: content, in: stops)
        #expect(KeyboardFocus.step(from: current, delta: 1, count: stops.count, wrap: true) == 2)
        #expect(KeyboardFocus.step(from: current, delta: -1, count: stops.count, wrap: true) == 0)
        #expect(ShowcaseWindow.containingStop(of: content, in: stops + [nested]) == 3)
        #expect(ShowcaseWindow.containingStop(of: content, in: [stops[0], stops[2]]) == nil)
    }
}
