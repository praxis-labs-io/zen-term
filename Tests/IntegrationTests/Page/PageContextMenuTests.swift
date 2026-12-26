import AppKit
import LayoutKit
import Testing
import ZenTermTestSupport

@testable import PageKit
@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
final class PageContextMenuTests {
    private final class ConfirmationCounter: PageSurfaceDelegate {
        var confirmations = 0

        func pageDidChange(_ page: PageSurface) {}
        func pageWantsFocus(_ page: PageSurface) {}
        func pageDidFinishLoad(_ page: PageSurface) {}
        func page(_ page: PageSurface, ended download: PageDownloads.Item) {}
        func page(_ page: PageSurface, open url: URL, in destination: PageLinkDestination) {}
        func pageCanOpenBeside(_ page: PageSurface) -> Bool { false }

        func page(
            _ page: PageSurface, confirmDownload name: String, from site: String, answer: @escaping (Bool) -> Void
        ) {
            confirmations += 1
            answer(false)
        }
    }

    private let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: [.borderless], backing: .buffered,
        defer: true)

    init() { window.isReleasedWhenClosed = false }

    isolated deinit { window.close() }

    // Stands in for WebKit's menu, since opening a real one ends the test process with a passing exit code.
    private final class WebKitItems: NSObject {
        private let page: PageSurface
        let menu = NSMenu()

        init(_ page: PageSurface) {
            self.page = page
            super.init()
            for (title, name) in [
                ("Open Link", "OpenLink"), ("Open Link in New Window", "OpenLinkInNewWindow"),
                ("Download Linked File", "DownloadLinkedFile"), ("Copy Link", "CopyLink"),
            ] {
                let item = NSMenuItem(title: title, action: #selector(openWindow), keyEquivalent: "")
                item.target = self
                item.identifier = NSUserInterfaceItemIdentifier("WKMenuItemIdentifier" + name)
                menu.addItem(item)
            }
        }

        @objc private func openWindow() {
            Task { _ = try? await page.evaluate("window.open('/next')", within: 5) }
        }
    }

    private func choose(_ title: String, on page: PageSurface) throws {
        let webKit = WebKitItems(page)
        let event = try #require(
            NSEvent.mouseEvent(
                with: .rightMouseDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        page.webView.willOpenMenu(webKit.menu, with: event)
        #expect(!webKit.menu.items.contains { $0.title.contains("New Window") })
        let item = try #require(webKit.menu.items.first { $0.title == title }, "\(webKit.menu.items.map(\.title))")
        let action = try #require(item.action)
        #expect(NSApplication.shared.sendAction(action, to: item.target, from: item))
    }

    private func show(_ view: NSView) throws {
        let content = try #require(window.contentView)
        view.frame = content.bounds
        content.addSubview(view)
        content.layoutSubtreeIfNeeded()
    }

    @Test func aLinkOpensInTheChosenPlaceAndThePageStays() async throws {
        let site = try await LoopbackSite([
            "/": .init(status: 200, html: "page"), "/next": .init(status: 200, html: "next"),
        ])
        defer { site.stop() }
        let canvas = PaneCanvasController(
            restoring: .leaf(
                LayoutDocument.Terminal(cwd: "/tmp", page: .init(url: site.url("/").absoluteString, token: nil))),
            makeSurface: { RecordingSurface() }, startSurface: { _, _, _, _ in })
        canvas.pageFolders = nil
        canvas.pageImages = PageImageStore(folder: nil)
        defer { canvas.shutdown(by: .agent) }
        var tabs: [URL] = []
        canvas.onOpenLinkInNewTab = { tabs.append($0) }
        try show(canvas.canvasView)
        canvas.start()
        window.contentView?.layoutSubtreeIfNeeded()
        let source = try #require(canvas.pageHandles.first)
        let page = try #require(source.page)
        try #require(await page.settled(within: 5).error == nil)

        try choose("Open Link in New Tab", on: page)
        await waitUntil("the page to report the link", timeout: .seconds(5)) { !tabs.isEmpty }
        #expect(tabs == [site.url("/next")])
        #expect(canvas.pageHandles.count == 1)

        var refusals = 0
        canvas.refusesSplit = {
            refusals += 1
            return true
        }
        try choose("Open Link in New Pane Right", on: page)
        await waitUntil("the split to be refused", timeout: .seconds(5)) { refusals == 1 }
        #expect(canvas.pageHandles.count == 1, "a refused split opened a pane")
        canvas.refusesSplit = { false }
        try choose("Open Link in New Pane Right", on: page)
        await waitUntil("the pane to open", timeout: .seconds(5)) { canvas.pageHandles.count == 2 }
        #expect(canvas.pageHandles.map(\.token).first == source.token, "the pane did not open to the right")
        #expect(canvas.pageHandles.last?.page?.url == site.url("/next"))
        #expect(canvas.focusedPaneToken == canvas.pageHandles.last?.token)
        #expect(tabs.count == 1)

        #expect(page.url == site.url("/"))
        #expect(!page.canGoBack)

        _ = try? await page.evaluate("window.open('/next')", within: 5)
        await waitUntil("a script's window to load in place", timeout: .seconds(5)) { page.url == site.url("/next") }
        try #require(await page.settled(within: 5).error == nil)
        page.load(site.url("/"))
        try #require(await page.settled(within: 5).error == nil)
        _ = try? await page.evaluate(
            "document.body.innerHTML = '<a target=_blank href=/next>n</a>'; document.querySelector('a').click()",
            within: 5)
        await waitUntil("a new-window link to load in place", timeout: .seconds(5)) { page.url == site.url("/next") }
        #expect(tabs.count == 1)
        #expect(canvas.pageHandles.count == 2)

        canvas.zoomFocusedLeaf()
        #expect(!canvas.pageCanOpenBeside(page))
    }

    @Test func aLinkedFileDownloadsWithoutAskingAndThePageStays() async throws {
        let downloads = FileManager.default.temporaryDirectory.appending(path: "PageMenu-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: downloads) }
        let site = try await LoopbackSite([
            "/": .init(status: 200, html: "page"), "/next": .init(status: 200, html: "next"),
        ])
        defer { site.stop() }
        let page = PageSurface(downloadsFolder: downloads)
        defer { page.end() }
        let delegate = ConfirmationCounter()
        page.delegate = delegate
        try show(page.view)
        page.load(site.url("/"))
        #expect(await page.settled(within: 5).error == nil)

        try choose("Download Linked File", on: page)
        await waitUntil("the download to end", timeout: .seconds(5)) {
            page.downloads.items.first.map { $0.state != .inProgress } == true
        }

        let saved = try #require(page.downloads.items.first)
        #expect(saved.state == .done)
        #expect(try String(contentsOf: saved.file, encoding: .utf8) == "next")

        let gone = try await LoopbackSite([
            "/": .init(status: 200, html: "page"), "/next": .init(status: 404, html: "missing"),
        ])
        defer { gone.stop() }
        page.load(gone.url("/"))
        try #require(await page.settled(within: 5).error == nil)
        try choose("Download Linked File", on: page)
        await waitUntil("the missing file to fail", timeout: .seconds(5)) { page.downloads.items.count == 2 }
        #expect(page.downloads.items.last?.state == .failed("The site answered with status 404."))

        gone.stop()
        try choose("Download Linked File", on: page)
        await waitUntil("the refused download to fail", timeout: .seconds(5)) {
            page.downloads.items.count == 3 && page.downloads.items.last?.state != .inProgress
        }
        let refused = try #require(page.downloads.items.last)
        guard case .failed = refused.state else {
            Issue.record("a download from a stopped site ended as \(refused.state)")
            return
        }
        #expect(refused.file.lastPathComponent == "next")
        #expect(delegate.confirmations == 0)
        #expect(page.url == gone.url("/"))
    }
}
