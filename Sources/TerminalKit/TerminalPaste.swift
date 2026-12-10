import AppKit
import UniformTypeIdentifiers

/// What a paste into a terminal takes from a pasteboard.
public enum TerminalPaste {
    private static let shellEscaped = Set("\\ ()[]{}<>\"'`!#$&;|*?\t")

    /// Whether `pasteboard` holds an image for the program to read itself: one file URL to a bitmap image file,
    /// or with no file URL and no text, PNG or TIFF data. Reads the file URLs, never the image data.
    public static func holdsImage(_ pasteboard: NSPasteboard) -> Bool {
        guard pasteboard.availableType(from: [.fileURL]) == nil else {
            return imageFile(in: files(on: pasteboard)) != nil
        }
        return pasteboard.availableType(from: [.string]) == nil && pasteboard.availableType(from: [.png, .tiff]) != nil
    }

    /// The text a paste types: each item's file URL as a shell-escaped full path, else its string, joined by
    /// spaces. Nil when no item has either.
    public static func text(_ pasteboard: NSPasteboard) -> String? {
        let strings = (pasteboard.pasteboardItems ?? []).compactMap { item in
            fileURL(of: item).map { escaped($0.path) } ?? item.string(forType: .string)
        }
        return strings.isEmpty ? nil : strings.joined(separator: " ")
    }

    /// The file URLs on `pasteboard`, such as files copied in Finder.
    public static func files(on pasteboard: NSPasteboard) -> [URL] {
        let urls =
            pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [NSURL]
        return (urls ?? []).compactMap(\.filePathURL)
    }

    /// The only file in `files` when it names a bitmap image by its extension, else nil.
    public static func imageFile(in files: [URL]) -> URL? {
        guard files.count == 1, let file = files.first, !file.hasDirectoryPath,
            let type = UTType(filenameExtension: file.pathExtension),
            NSBitmapImageRep.imageTypes.contains(type.identifier)
        else { return nil }
        return file
    }

    private static func fileURL(of item: NSPasteboardItem) -> URL? {
        guard let plist = item.propertyList(forType: .fileURL),
            let url = NSURL(pasteboardPropertyList: plist, ofType: .fileURL), url.isFileURL
        else { return nil }
        return url.filePathURL
    }

    private static func escaped(_ path: String) -> String {
        path.reduce(into: "") { result, character in
            if shellEscaped.contains(character) { result.append("\\") }
            result.append(character)
        }
    }
}
