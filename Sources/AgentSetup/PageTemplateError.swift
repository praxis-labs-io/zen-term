public enum PageTemplateError: Error, Equatable, Sendable {
    case folderExists(String)
    case notBundled
    case copyFailed(String, String)

    public var message: String {
        switch self {
        case .folderExists(let path): "\(path) already exists. Name a folder that doesn't, so nothing is overwritten."
        case .notBundled:
            "zen can't find the page templates it ships with. Run the zen inside ZenTerm, at "
                + "ZenTerm.app/Contents/MacOS/zen."
        case .copyFailed(let path, let reason): "zen couldn't write the page to \(path): \(reason)"
        }
    }
}
