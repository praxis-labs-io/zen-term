import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct ThemeTreeWalkTests {
    private final class RebuildingParent: NSView, ThemeReapplying {
        var child = ThemeReapplyProbe()
        override init(frame: NSRect) {
            super.init(frame: frame)
            addSubview(child)
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
        func reapplyTheme() {
            child.removeFromSuperview()
            child = ThemeReapplyProbe()
            addSubview(child)
        }
    }

    @Test func theWalkSkipsAChildItsParentRebuilt_andCallsASiblingOnce() {
        let root = NSView()
        let parent = RebuildingParent(frame: .zero)
        let sibling = ThemeReapplyProbe()
        root.addSubview(parent)
        root.addSubview(sibling)
        let firstChild = parent.child

        root.reapplyThemeTree()

        #expect(firstChild.reapplied == 0, "the walk recolored a view its parent had already replaced")
        #expect(parent.child.reapplied == 0, "the walk recolored a view built after the walk began")
        #expect(sibling.reapplied == 1)
    }
}
