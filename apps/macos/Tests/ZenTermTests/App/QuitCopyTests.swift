import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct QuitCopyTests {
    @Test func countsTabsAndWindowsInEveryCombination() {
        func message(_ tabs: Int, _ windows: Int) -> String? {
            guard case .message(let text) = CloseWarning.quit(tabCount: tabs, windowCount: windows, naming: []).body
            else { return nil }
            return text
        }
        #expect(message(1, 1) == "Quitting will close your tab and stop everything running in it.")
        #expect(message(3, 1) == "Quitting will close all 3 tabs and stop everything running in them.")
        #expect(message(0, 1) == "Quitting will close the window and stop everything running in it.")
        #expect(message(1, 2) == "Quitting will close 1 tab in 2 windows and stop everything running in them.")
        #expect(message(4, 2) == "Quitting will close 4 tabs in 2 windows and stop everything running in them.")
        #expect(message(0, 2) == "Quitting will close 2 windows and stop everything running in them.")
    }
}
