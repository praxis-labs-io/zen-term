import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct HiddenWindowTests {
    private static func hidden(
        isVisible: Bool = false, isLocked: Bool = false, isAppHidden: Bool = false, isMinimized: Bool = false,
        isOnActiveSpace: Bool = true
    ) -> HiddenWindow? {
        HiddenWindow(
            isVisible: isVisible, isLocked: isLocked, isAppHidden: isAppHidden, isMinimized: isMinimized,
            isOnActiveSpace: isOnActiveSpace)
    }

    @Test func aWindowMacOSDrawsIsNotHidden_whateverElseItReports() {
        #expect(Self.hidden(isVisible: true, isOnActiveSpace: false) == nil)
    }

    @Test func aHiddenWindowNamesTheReasonThePersonCanUndoFirst() {
        #expect(Self.hidden() == .covered)
        #expect(Self.hidden(isOnActiveSpace: false) == .otherSpace)
        #expect(Self.hidden(isMinimized: true, isOnActiveSpace: false) == .minimized)
        #expect(Self.hidden(isAppHidden: true, isMinimized: true) == .appHidden)
        #expect(Self.hidden(isLocked: true, isAppHidden: true) == .locked)
    }
}
