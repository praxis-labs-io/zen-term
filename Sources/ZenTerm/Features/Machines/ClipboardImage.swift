import AppKit
import AppLog
import ServerKit

// A copied image sent to a pane's machine as a file, since a program there reads that machine's clipboard.
nonisolated enum ClipboardImage {
    // The order a GPUI app reads them in. TIFF comes last, since macOS offers one beside every image it decodes.
    static let kept: [(type: NSPasteboard.PasteboardType, ext: String)] = [
        (.png, "png"), (NSPasteboard.PasteboardType("public.jpeg"), "jpg"),
        (NSPasteboard.PasteboardType("org.webmproject.webp"), "webp"),
        (NSPasteboard.PasteboardType("com.compuserve.gif"), "gif"),
    ]
    // Formats a program may not read, so they go as PNG.
    static let converted: [NSPasteboard.PasteboardType] = [NSPasteboard.PasteboardType("com.microsoft.bmp"), .tiff]

    // Read off main, since a promised image renders in the app that copied it. One over the limit is let go at once.
    @concurrent
    static func file(of keypress: ClipboardPaste.Keypress) async -> Result<
        (data: Data, ext: String), ClipboardPaste.Refusal
    > {
        guard let file = keypress.read(read) else { return .failure(.notSent) }
        return file.data.count <= ClipboardPaste.maxFileBytes ? .success(file) : .failure(.tooLarge)
    }

    @concurrent
    static func send(
        _ read: Result<(data: Data, ext: String), ClipboardPaste.Refusal>, beside address: String,
        _ put: ClipboardPaste.Put
    ) async -> Result<String, ClipboardPaste.Refusal> {
        let file: (data: Data, ext: String)
        switch read {
        case .success(let read): file = read
        case .failure(let why): return .failure(why)
        }
        do {
            return .success(
                try await put(
                    file.data, "zen-paste-\(UInt64(Date().timeIntervalSince1970 * 1000)).\(file.ext)", address))
        } catch {
            Log.warning("a copied image did not reach \(address): \(error)", category: .surface)
            return .failure(.notSent)
        }
    }

    // The first offered image's own bytes, or a PNG of a BMP or TIFF. Nil when none reads or decodes.
    static func read(_ pasteboard: NSPasteboard) -> (data: Data, ext: String)? {
        for (type, ext) in kept where pasteboard.availableType(from: [type]) != nil {
            if let data = pasteboard.data(forType: type) { return (data, ext) }
        }
        for type in converted where pasteboard.availableType(from: [type]) != nil {
            if let png = pasteboard.data(forType: type).flatMap({ NSBitmapImageRep(data: $0) })?
                .representation(using: .png, properties: [:])
            {
                return (png, "png")
            }
        }
        return nil
    }
}
