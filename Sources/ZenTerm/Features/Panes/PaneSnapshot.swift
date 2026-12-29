import AppKit
import ControlProtocol
import PageKit
import ScreenCaptureKit
import UniformTypeIdentifiers

// ScreenCaptureKit on the app's own window: it needs no Screen Recording permission and keeps the terminal's Metal
// layer, which `cacheDisplay` draws black.
enum PaneSnapshot {
    struct ScreenLocked: Error {}

    nonisolated static let kept = 64
    private nonisolated static let automaticSaveAttribute = "com.zenterm.automatic-snapshot"

    nonisolated static var folder: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ZenTerm/snapshots", isDirectory: true)
    }

    static func notShowing(_ token: Int) -> ControlError {
        ControlError(.refused, "Pane \(token) is not showing, so nothing draws it.")
    }

    static func screenLocked(_ token: Int) -> ControlError {
        ControlError(
            .refused,
            "This Mac's screen is locked, so nothing draws pane \(token). Only a page can be captured until it is "
                + "unlocked.")
    }

    // A hidden tab or drawer draws nothing into the window, but WebKit draws a page with no window, so only a page
    // captures there. `drawsPage` captures a page from itself in the shown tab too, as one its pane shrinks needs. An
    // element always draws from its page, since the window shows only what is scrolled into view.
    static func capture(
        of token: Int, isPage: Bool, isElement: Bool, drawsPage: Bool, in window: ViewResult.Window
    ) -> Result<SnapshotCapture, ControlError> {
        if isElement, !isPage { return .failure(terminalHasNoElement(token)) }
        if isInShownTab(token, of: window), !(isPage && (drawsPage || isElement)) { return .success(.window) }
        let tab = window.workspaces.lazy.flatMap(\.tabs).first { $0.panes.contains { $0.token == token } }
        guard let tab else { return .failure(notShowing(token)) }
        if isPage { return .success(.page) }
        return .failure(
            ControlError(
                .refused,
                "Pane \(token) is in tab \"\(tab.title)\" (\(tab.id)), which is not showing, so nothing draws it. "
                    + "Only a page in a hidden tab can be captured."))
    }

    // A tab slid out of an occluded window stays in it, moved only by its layer, until the slide's completion runs.
    static func isInShownTab(_ token: Int, of window: ViewResult.Window) -> Bool {
        let tab = window.workspaces.first(where: \.active)?.tabs.first(where: \.active)
        return tab?.panes.contains { $0.token == token } ?? false
    }

    static func isShowing(_ chrome: NSView, in window: NSWindow) -> Bool {
        chrome.window === window && !chrome.isHiddenOrHasHiddenAncestor && !chrome.visibleRect.isEmpty
            && window.isVisible && !window.isMiniaturized && !isCoveredByFloat(chrome)
    }

    static func isCoveredByFloat(_ chrome: NSView) -> Bool {
        let rect = chrome.convert(chrome.bounds, to: nil)
        var branch = chrome
        while let parent = branch.superview {
            let above = parent.subviews.drop(while: { $0 !== branch }).dropFirst()
            if above.contains(where: {
                $0 is SurfaceFloatOverlay && !$0.isHiddenOrHasHiddenAncestor
                    && $0.convert($0.bounds, to: nil).intersects(rect)
            }) {
                return true
            }
            branch = parent
        }
        return false
    }

    // `rect` is in window coordinates, whose origin is the frame's bottom left; the image's origin is its top left.
    static func crop(_ rect: CGRect, windowHeight: CGFloat, scale: CGFloat, imageWidth: Int, imageHeight: Int)
        -> CGRect
    {
        let minX = (rect.minX * scale).rounded(.down)
        let minY = ((windowHeight - rect.maxY) * scale).rounded(.down)
        let maxX = (rect.maxX * scale).rounded(.up)
        let maxY = ((windowHeight - rect.minY) * scale).rounded(.up)
        let image = CGRect(x: 0, y: 0, width: imageWidth, height: imageHeight)
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY).intersection(image)
    }

    static func take(
        token: Int, address: String?, content: NSView, window: NSWindow, path: String?, isInShownTab: () -> Bool
    ) async throws -> SnapshotResult {
        guard isInShownTab(), let chrome = PaneGeometry.chrome(of: content), isShowing(chrome, in: window) else {
            throw notShowing(token)
        }
        let rect: CGRect
        let image: CGImage
        let scale: CGFloat
        do {
            let filter = try await settled { try await filter(matching: window) }
            rect = chrome.convert(chrome.bounds, to: nil)
            (image, scale) = try await capture(filter)
        } catch {
            throw cause(of: error, isScreenLocked: isScreenLocked())
        }
        guard isInShownTab(), isShowing(chrome, in: window) else { throw notShowing(token) }
        guard PaneGeometry.chrome(of: content) === chrome, chrome.convert(chrome.bounds, to: nil) == rect else {
            throw ControlError(.failed, "Pane \(token) moved while it was captured.")
        }
        let cropRect = crop(
            rect, windowHeight: window.frame.height, scale: scale, imageWidth: image.width, imageHeight: image.height)
        guard let cropped = image.cropping(to: cropRect) else {
            throw ControlError(.failed, "Pane \(token) lies outside its window's image.")
        }
        let destination = try await write(cropped, token: token, to: path)
        return SnapshotResult(
            pane: token, address: address, path: destination.path, width: cropped.width, height: cropped.height,
            scale: Double(scale))
    }

    static func takePage(
        token: Int, page: PageSurface, selector: String?, settle: Double, path: String?, isAllowed: () -> ControlError?
    ) async throws -> SnapshotResult {
        await page.waitForCover()
        let load = await page.settled(within: settle)
        if let failure = page.failure {
            throw ControlError(.failed, "Page \(token) shows a failed load: \(DisplayName.singleLine(failure.message))")
        }
        guard let drawn = try await drawn(page, selector: selector, token: token, beneathCover: load.error == nil)
        else {
            let reason = load.error.map { " \($0)" } ?? ""
            throw ControlError(
                .failed, "Page \(token) has drawn nothing yet, so there is nothing to capture.\(reason)")
        }
        if let refusal = isAllowed() { throw refusal }
        let destination = try await write(drawn.image, token: token, to: path)
        return SnapshotResult(
            pane: token, path: destination.path, capture: .page, width: drawn.image.width, height: drawn.image.height,
            scale: Double(drawn.scale))
    }

    // On a locked screen whose display sleeps, macOS reports every window at 90% of its size and captures none.
    static func cause(of failure: any Error, isScreenLocked: Bool) -> any Error {
        isScreenLocked ? ScreenLocked() : failure
    }

    // AppKit reports no lock state, and CoreGraphics exports no constant for this key.
    private static func isScreenLocked() -> Bool {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        return session?["CGSSessionScreenIsLocked"] as? Bool ?? false
    }

    // macOS reports a resized window's old size for a moment, so the two sizes are measured again before that fails.
    static func settled<Measured>(
        attempts: Int = 10, pause: () async throws -> Void = { try await Task.sleep(for: .milliseconds(100)) },
        measure: () async throws -> Measured?
    ) async throws -> Measured {
        for attempt in 1...attempts {
            if let measured = try await measure() { return measured }
            if attempt < attempts { try await pause() }
        }
        throw ControlError(.failed, "The window moved while it was captured.")
    }

    // Nil while macOS and AppKit disagree on the window's size.
    private static func filter(matching window: NSWindow) async throws -> SCContentFilter? {
        let content = try await SCShareableContent.currentProcess
        guard let number = CGWindowID(exactly: window.windowNumber),
            let shared = content.windows.first(where: { $0.windowID == number })
        else {
            throw ControlError(.failed, "The window could not be captured.")
        }
        let filter = SCContentFilter(desktopIndependentWindow: shared)
        return filter.contentRect.size == window.frame.size ? filter : nil
    }

    private static func capture(_ filter: SCContentFilter) async throws -> (CGImage, CGFloat) {
        let scale = CGFloat(filter.pointPixelScale)
        let configuration = SCStreamConfiguration()
        configuration.width = Int(filter.contentRect.width * scale)
        configuration.height = Int(filter.contentRect.height * scale)
        configuration.showsCursor = false
        configuration.ignoreShadowsSingleWindow = true
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        return (image, scale)
    }

    // A caller on another machine can't read this Mac's file, so its answer carries the bytes.
    @concurrent nonisolated static func carryingBytes(_ result: SnapshotResult) async throws -> SnapshotResult {
        do {
            let png = try Data(contentsOf: URL(fileURLWithPath: result.path))
            return SnapshotResult(
                pane: result.pane, address: result.address, path: result.path, capture: result.capture,
                width: result.width, height: result.height, scale: result.scale, png: png)
        } catch {
            throw ControlError(.failed, "The snapshot could not be read back: \(error.localizedDescription)")
        }
    }

    @concurrent nonisolated static func write(
        _ image: CGImage, token: Int, to path: String?, in folder: URL = folder, now: Date = Date()
    ) async throws -> URL {
        let data = NSMutableData()
        guard let encoder = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            throw ControlError(.failed, "The snapshot could not be encoded.")
        }
        CGImageDestinationAddImage(encoder, image, nil)
        guard CGImageDestinationFinalize(encoder) else {
            throw ControlError(.failed, "The snapshot could not be encoded.")
        }
        guard let path else { return try save(data as Data, token: token, in: folder, now: now) }
        let file = URL(fileURLWithPath: path)
        do {
            try (data as Data).write(to: file, options: .atomic)
        } catch {
            throw ControlError(.failed, "The snapshot could not be written to \(path): \(error.localizedDescription)")
        }
        return file
    }

    // Names end in the save's milliseconds, so the smallest are the oldest.
    private nonisolated static func save(_ data: Data, token: Int, in folder: URL, now: Date) throws -> URL {
        let file = folder.appendingPathComponent("\(token)-\(Int(now.timeIntervalSince1970 * 1000)).png")
        do {
            try FileManager.default.createDirectory(
                at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let fd = open(file.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
            guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            do {
                try handle.write(contentsOf: data)
                var marker: UInt8 = 1
                guard fsetxattr(fd, automaticSaveAttribute, &marker, 1, 0, 0) == 0 else {
                    throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                }
                try handle.close()
            } catch {
                try? FileManager.default.removeItem(at: file)
                throw error
            }
        } catch {
            throw ControlError(.failed, "The snapshot could not be saved: \(error.localizedDescription)")
        }
        prune(folder)
        return file
    }

    private nonisolated static func prune(_ folder: URL) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        let saved = names.compactMap { name -> (String, Int)? in
            let path = folder.appendingPathComponent(name).path
            guard name.hasSuffix(".png"), let stamp = name.dropLast(4).split(separator: "-").last,
                getxattr(path, automaticSaveAttribute, nil, 0, 0, XATTR_NOFOLLOW) == 1
            else { return nil }
            return Int(stamp).map { (name, $0) }
        }
        for (name, _) in saved.sorted(by: { $0.1 < $1.1 }).dropLast(kept) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
    }
}
