import Foundation

/// Why a `PageFolderServer` cannot serve a folder, for a page to say so in its own words.
public enum PageFolderRefusal: LocalizedError, Equatable, Sendable {
    /// The folder is not there.
    case missing
    /// The machine that holds the folder cannot be reached.
    case unreachable

    public var errorDescription: String? {
        switch self {
        case .missing: "The folder does not exist."
        case .unreachable: "Its machine cannot be reached."
        }
    }
}
