import AppKit
import Testing
import ZenTermCore
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct ChromeThemePaintTests {
    private let chrome = readTheme(text: nil, accent: nil).theme.chrome

    @Test func aTintLiesOverItsBase() throws {
        let tint = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 0.25)
        let base = NSColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)
        let laid = ChromeTheme.surface(tint: tint, over: base)
        #expect(laid == NSColor(srgbRed: 0.25, green: 0, blue: 0.75, alpha: 1))
    }

    @Test func aFillOverAFillAddsToTheOneBelow() {
        let stacked = chrome.fill(.hover, over: .active).alphaComponent
        let expected: CGFloat = chrome.hoverFillAlpha + chrome.activeFillAlpha * (1 - chrome.hoverFillAlpha)
        #expect(stacked == expected)
    }

    @Test func aTintIsLiftedAndStopsAtOpaque() {
        let lifted: CGFloat = 0.2 * 1.15
        #expect(chrome.tint(chrome.accent, alpha: 0.2).alphaComponent == lifted)
        #expect(chrome.tint(chrome.accent, alpha: 0.9).alphaComponent == 1)
    }
}
