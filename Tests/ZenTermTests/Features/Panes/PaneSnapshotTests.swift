import AppKit
import ControlProtocol
import Foundation
import PaneKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct PaneSnapshotTests {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    private func header() -> PaneHeader {
        PaneHeader(content: PaneHeader.Content(process: .shell, name: "", path: nil), controls: [], onControl: { _ in })
    }

    private func image() throws -> CGImage {
        let context = try #require(
            CGContext(
                data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        return try #require(context.makeImage())
    }

    @Test func aPaneAtTheWindowsTop_cropsFromTheImagesTop() {
        let crop = PaneSnapshot.crop(
            CGRect(x: 10, y: 700, width: 100, height: 100), windowHeight: 800, scale: 2, imageWidth: 1600,
            imageHeight: 1600)
        #expect(crop == CGRect(x: 20, y: 0, width: 200, height: 200))
    }

    @Test func aPaneAtTheWindowsBottom_cropsFromTheImagesBottom() {
        let crop = PaneSnapshot.crop(
            CGRect(x: 0, y: 0, width: 300, height: 100), windowHeight: 800, scale: 1, imageWidth: 800,
            imageHeight: 800)
        #expect(crop == CGRect(x: 0, y: 700, width: 300, height: 100))
    }

    @Test func aFractionalFrame_roundsOutwardToWholePixels() {
        let crop = PaneSnapshot.crop(
            CGRect(x: 10.25, y: 0.5, width: 100.5, height: 99), windowHeight: 200, scale: 1, imageWidth: 200,
            imageHeight: 200)
        #expect(crop == CGRect(x: 10, y: 100, width: 101, height: 100))
    }

    @Test func aFramePastTheImage_isClampedToIt() {
        let crop = PaneSnapshot.crop(
            CGRect(x: -5, y: 0, width: 110, height: 120), windowHeight: 100, scale: 1, imageWidth: 100,
            imageHeight: 100)
        #expect(crop == CGRect(x: 0, y: 0, width: 100, height: 100))
    }

    @Test func aTreePanesChrome_isItsPanelHost() {
        let content = NSView()
        let panel = PanelHostView(content: content, onFocusRequest: {})
        #expect(PaneGeometry.chrome(of: content) === panel)
    }

    @Test func aFloatPanesChrome_isItsCard_notTheBackdrop() {
        let content = NSView()
        let overlay = SurfaceFloatOverlay(card: ToolFloat.paneCard, content: content, header: header()) {}
        let chrome = PaneGeometry.chrome(of: content)
        #expect(chrome === overlay.cardView)
        #expect(chrome !== overlay)
    }

    @Test func aFloatCoversTheCanvasButRemainsCapturable() {
        let frame = NSRect(x: 0, y: 0, width: 200, height: 100)
        let root = NSView(frame: frame)
        let canvas = NSView(frame: frame)
        let panel = PanelHostView(content: NSView(), onFocusRequest: {})
        panel.frame = frame
        canvas.addSubview(panel)
        root.addSubview(canvas)
        let overlay = SurfaceFloatOverlay(card: ToolFloat.paneCard, content: NSView(), header: header()) {}
        overlay.frame = frame
        root.addSubview(overlay)

        #expect(PaneSnapshot.isCoveredByFloat(panel))
        #expect(!PaneSnapshot.isCoveredByFloat(overlay.cardView))
        overlay.removeFromSuperview()
        #expect(!PaneSnapshot.isCoveredByFloat(panel))
    }

    @Test func mountingAndDetachingAWebFloatInvalidatesThePreviousSnapshotRevision() throws {
        let frame = NSRect(x: 0, y: 0, width: 200, height: 100)
        let window = NSWindow(contentRect: frame, styleMask: [], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let host = NSView(frame: frame)
        let floats = PageFloats(host: host, folders: nil, workspace: nil, favicons: nil, machine: { .thisMac })
        defer { floats.shutdown() }
        _ = floats.open("", cwd: nil, record: PaneRecord())
        let before = try #require(PageFloats.snapshotRevision(in: window))

        let content = try #require(window.contentView)
        content.addSubview(host)
        #expect(PageFloats.snapshotRevision(in: window) == nil)

        host.removeFromSuperview()
        let after = try #require(PageFloats.snapshotRevision(in: window))
        #expect(after != before)
    }

    @Test func aPaneNotInTheWindow_answersNotShowing_andWritesNoFile() async throws {
        let content = NSView()
        let panel = PanelHostView(content: content, onFocusRequest: {})
        panel.frame = NSRect(x: 0, y: 0, width: 200, height: 100)
        let file = folder.appendingPathComponent("shot.png")
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [],
            backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false

        await #expect(throws: PaneSnapshot.notShowing(7)) {
            try await PaneSnapshot.take(token: 7, content: content, window: window, path: file.path) { true }
        }
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    private func window(activeTab: Int, workspaceActive: Bool = true) -> ViewResult.Window {
        let tabs = [7, 8].map { token in
            ViewResult.Tab(
                key: UUID(), id: "w1.t\(token)", title: "", active: token == activeTab,
                panes: [ListResult.Pane(token: token, drawer: nil, title: "", cwd: nil, busy: false, agent: nil)])
        }
        let workspace = ViewResult.Workspace(
            key: UUID(), title: "", folder: "/", machine: nil, configured: false, worktree: nil,
            active: workspaceActive, tabs: tabs)
        return ViewResult.Window(id: "w1", key: true, workspaces: [workspace])
    }

    @Test func aPaneInTheActiveTab_isShown_andOneInAnotherTabIsNot() {
        #expect(PaneSnapshot.isInShownTab(7, of: window(activeTab: 7)))
        #expect(!PaneSnapshot.isInShownTab(7, of: window(activeTab: 8)))
        #expect(!PaneSnapshot.isInShownTab(7, of: window(activeTab: 7, workspaceActive: false)))
    }

    @Test func aSnapshotWithNoPath_isSavedReadableOnlyByTheUser() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = try await PaneSnapshot.write(try image(), token: 55, to: nil, in: folder)

        #expect(file.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL)
        #expect(file.lastPathComponent.hasPrefix("55-"))
        #expect(NSImage(contentsOf: file)?.size == NSSize(width: 2, height: 2))
        let attributes = FileManager.default.attributesOfItem
        #expect(try attributes(file.path)[.posixPermissions] as? Int == 0o600)
        #expect(try attributes(folder.path)[.posixPermissions] as? Int == 0o700)
    }

    @Test func onlyAutomaticSnapshotsCountTowardRetention() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let pixels = try image()
        for stamp in 1...PaneSnapshot.kept {
            _ = try await PaneSnapshot.write(
                pixels, token: 3, to: nil, in: folder, now: Date(timeIntervalSince1970: Double(stamp)))
        }
        let explicit = try await PaneSnapshot.write(
            pixels, token: 3, to: folder.appendingPathComponent("3-1000.png").path, in: folder)
        _ = try await PaneSnapshot.write(
            pixels, token: 4, to: nil, in: folder, now: Date(timeIntervalSince1970: 100))
        let file = try await PaneSnapshot.write(
            pixels, token: 4, to: nil, in: folder, now: Date(timeIntervalSince1970: 101))

        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        #expect(names.count == PaneSnapshot.kept + 1)
        #expect(names.contains(explicit.lastPathComponent))
        #expect(!names.contains("3-2000.png"))
        #expect(names.contains(file.lastPathComponent))
    }

    @Test func aSnapshotWithAPath_isWrittenThere() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let path = folder.appendingPathComponent("out.png").path

        let file = try await PaneSnapshot.write(
            try image(), token: 4, to: path, in: folder.appendingPathComponent("unused"))

        #expect(file.path == path)
        #expect(NSImage(contentsOf: file) != nil)
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("unused").path))
    }
}
