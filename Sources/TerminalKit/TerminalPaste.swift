import AppKit

/// What a paste into a terminal takes from a pasteboard.
public enum TerminalPaste: Equatable {
    /// Copied files, such as from Finder, which paste as their paths.
    case files([URL])
    /// An image with no text and no file beside it, which the program reads itself on Ctrl+V.
    case image
    case text(String)

    private static let shellEscaped = Set("\\ ()[]{}<>\"'`!#$&;|*?\t".unicodeScalars)

    /// What `pasteboard` pastes: its files, else its text, else an image alone. Nil when it holds none of them.
    /// Reads the file URLs and the text, never the image data.
    public init?(_ pasteboard: NSPasteboard) {
        let files = Self.files(on: pasteboard)
        if !files.isEmpty {
            self = .files(files)
        } else if let text = Self.text(pasteboard) {
            self = .text(text)
        } else if pasteboard.availableType(from: [.png, .tiff]) != nil {
            self = .image
        } else {
            return nil
        }
    }

    /// Whether `pasteboard` offers anything a paste could take. Reads only its types, so macOS never asks about it.
    public static func isOffered(by pasteboard: NSPasteboard) -> Bool {
        pasteboard.availableType(from: [.string, .fileURL, .png, .tiff]) != nil
    }

    /// The text a paste types: each item's file URL as a shell-escaped full path, else its string, joined by
    /// spaces. Leaves out a path with a control character. Nil when no item has either.
    public static func text(_ pasteboard: NSPasteboard) -> String? {
        let strings = (pasteboard.pasteboardItems ?? []).compactMap { item in
            if let file = fileURL(of: item) { return typed(paths: [file.path]) }
            return item.string(forType: .string)
        }
        return strings.isEmpty ? nil : strings.joined(separator: " ")
    }

    /// `paths` as a paste types them: each shell-escaped, joined by spaces. Nil when any path is empty or has a
    /// control character, which even escaped acts as typed, such as a line break pressing Return.
    public static func typed(paths: [String]) -> String? {
        guard !paths.isEmpty, !paths.contains(where: { $0.isEmpty || $0.unicodeScalars.contains(where: isControl) })
        else { return nil }
        return paths.map(escaped).joined(separator: " ")
    }

    private static func isControl(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.generalCategory == .control
    }

    /// The file URLs on `pasteboard`, such as files copied in Finder.
    public static func files(on pasteboard: NSPasteboard) -> [URL] {
        (pasteboard.pasteboardItems ?? []).compactMap(fileURL(of:))
    }

    private static func fileURL(of item: NSPasteboardItem) -> URL? {
        guard let plist = item.propertyList(forType: .fileURL),
            let url = NSURL(pasteboardPropertyList: plist, ofType: .fileURL), url.isFileURL
        else { return nil }
        return url.filePathURL
    }

    private static func escaped(_ path: String) -> String {
        var result = String.UnicodeScalarView()
        for scalar in path.unicodeScalars {
            if shellEscaped.contains(scalar) { result.append("\\") }
            result.append(scalar)
        }
        return String(result)
    }
}
