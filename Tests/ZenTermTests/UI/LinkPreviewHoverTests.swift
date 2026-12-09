import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct LinkPreviewHoverTests {
    private let pane = NSView()
    private let otherPane = NSView()

    @Test func aHoveredLinkShowsThePreview_andItsPanesClearHidesIt() {
        var hover = LinkPreviewHover()

        #expect(hover.hover("https://example.com/docs", from: pane) == .show("https://example.com/docs"))
        #expect(hover.hover(nil, from: pane) == .hide)
        #expect(hover.owner == nil)
    }

    @Test func theSameLinkReportedAgainKeepsThePreview_andASecondLinkReplacesIt() {
        var hover = LinkPreviewHover()
        _ = hover.hover("https://example.com/first", from: pane)

        #expect(hover.hover("https://example.com/first", from: pane) == .keep)
        #expect(hover.hover("https://example.com/second", from: pane) == .show("https://example.com/second"))
    }

    @Test func aStaleClearFromAnotherPaneDoesNotHideThePreview() {
        var hover = LinkPreviewHover()
        _ = hover.hover("https://example.com/old", from: pane)
        _ = hover.hover("https://example.com/new", from: otherPane)

        #expect(hover.hover(nil, from: pane) == .keep, "the old pane's clear tore down the new pane's preview")
        #expect(hover.owner === otherPane)
    }
}
