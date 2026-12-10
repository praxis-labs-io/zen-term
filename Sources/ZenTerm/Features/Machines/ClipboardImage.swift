import AppKit
import AppLog
import ServerKit

// A copied image sent to a pane's machine as a file, since a program there reads that machine's clipboard.
nonisolated enum ClipboardImage {
    // The clipboard as of one keypress, read off main by name, since a promised image renders in the app that copied it.
    struct Source: Sendable {
        let pasteboard: NSPasteboard.Name
        let changeCount: Int
    }

    // The order a GPUI app reads them in. TIFF comes last, since macOS offers one beside every image it decodes.
    static let kept: [(type: NSPasteboard.PasteboardType, ext: String)] = [
        (.png, "png"), (NSPasteboard.PasteboardType("public.jpeg"), "jpg"),
        (NSPasteboard.PasteboardType("org.webmproject.webp"), "webp"),
        (NSPasteboard.PasteboardType("com.compuserve.gif"), "gif"),
    ]
    // Formats a program may not read, so they go as PNG.
    static let converted: [NSPasteboard.PasteboardType] = [NSPasteboard.PasteboardType("com.microsoft.bmp"), .tiff]

    @concurrent
    static func send(
        _ source: Source, beside address: String, _ put: ClipboardPaste.Put
    ) async -> Result<String, ClipboardPaste.Refusal> {
        guard let file = read(source) else { return .failure(.notSent) }
        guard file.data.count <= ClipboardPaste.maxFileBytes else { return .failure(.tooLarge) }
        do {
            return .success(
                try await put(
                    file.data, "zen-paste-\(UInt64(Date().timeIntervalSince1970 * 1000)).\(file.ext)", address))
        } catch {
            Log.warning("a copied image did not reach \(address): \(error)", category: .surface)
            return .failure(.notSent)
        }
    }

    // The image's own bytes, or a PNG of a BMP or TIFF. Nil when the clipboard changed since the keypress or the
    // image does not decode.
    static func read(_ source: Source) -> (data: Data, ext: String)? {
        let pasteboard = NSPasteboard(name: source.pasteboard)
        guard pasteboard.changeCount == source.changeCount else { return nil }
        let file: (data: Data, ext: String)? =
            if let kept = kept.first(where: { pasteboard.availableType(from: [$0.type]) != nil }) {
                pasteboard.data(forType: kept.type).map { ($0, kept.ext) }
            } else if let type = pasteboard.availableType(from: converted) {
                pasteboard.data(forType: type).flatMap { NSBitmapImageRep(data: $0) }
                    .flatMap { $0.representation(using: .png, properties: [:]) }.map { ($0, "png") }
            } else {
                nil
            }
        return pasteboard.changeCount == source.changeCount ? file : nil
    }
}
