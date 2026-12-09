import AppKit
import XCTest

@testable import ZenTerm

final class ReportIssueOverlayWindowTests: WindowTestCase {
    private final class Sink {
        var opened: [URL] = []
        var openFailure: String?
        var exported = 0
        var cancelled = 0
    }

    private static let sampleReport = SystemReport(
        appVersion: "0.3.0", build: "1234", osVersion: "15.5 (24F74)", architecture: "arm64")

    private var window: NSWindow?

    override func tearDown() {
        window = nil
        super.tearDown()
    }

    private func mount() -> (overlay: ReportIssueOverlay, sink: Sink) {
        let sink = Sink()
        let overlay = ReportIssueOverlay(
            report: Self.sampleReport,
            onOpenURL: {
                sink.opened.append($0)
                return sink.openFailure
            },
            onExportDiagnostics: { sink.exported += 1 },
            onCancel: { sink.cancelled += 1 })
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 640),
            styleMask: [.borderless], backing: .buffered, defer: false)
        win.contentView?.addSubview(overlay)
        overlay.frame = win.contentView!.bounds
        window = win
        return (overlay, sink)
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    private func titleField(_ overlay: NSView) -> FieldBox {
        descendants(of: overlay).compactMap { $0 as? FieldBox }.first { $0.placeholder == "A short summary" }!
    }

    private func whatHappened(_ overlay: NSView) -> TextAreaBox {
        descendants(of: overlay).compactMap { $0 as? TextAreaBox }.first!
    }

    private func button(_ overlay: NSView, _ title: String) -> AppButton? {
        descendants(of: overlay).compactMap { $0 as? AppButton }.first { $0.title == title }
    }

    func test_focusInitialResponder_focusesTitle() {
        let (overlay, _) = mount()
        overlay.focusInitialResponder()
        XCTAssertTrue(KeyboardFocus.isFocused(titleField(overlay).field, in: window))
    }

    func test_openOnGitHub_withEmptyRequiredField_doesNotOpen() {
        let (overlay, sink) = mount()
        whatHappened(overlay).setText("something broke")

        button(overlay, "Open on GitHub")?.onTap()

        XCTAssertTrue(sink.opened.isEmpty, "an empty required field blocks opening the issue")
        XCTAssertTrue(KeyboardFocus.isFocused(titleField(overlay).field, in: window), "the offender is focused")
    }

    func test_downArrow_walksTitleToWhatHappenedToOpen() {
        let (overlay, _) = mount()
        let title = titleField(overlay)
        let what = whatHappened(overlay)
        window!.makeFirstResponder(title.field)

        title.onArrowDown?()
        XCTAssertTrue(KeyboardFocus.isFocused(what.textView, in: window), "Down from title reaches what-happened")

        what.onArrowDown?()
        XCTAssertTrue(
            KeyboardFocus.isFocused(button(overlay, "Open on GitHub")!, in: window),
            "Down from what-happened reaches the footer's Open button")
    }

    func test_tab_fromOpenWrapsBackToTitle() {
        let (overlay, _) = mount()
        let open = button(overlay, "Open on GitHub")!
        window!.makeFirstResponder(open)

        open.onTab?()

        XCTAssertTrue(KeyboardFocus.isFocused(titleField(overlay).field, in: window), "Tab off Open wraps to title")
    }
}
