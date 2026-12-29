import ControlProtocol
import Foundation
import PageKit

// The words a page shows for a load that failed, in ZenTerm's voice rather than the system's.
nonisolated struct PageFailureCopy: Equatable {
    let title: String
    let message: String

    init(_ failure: PageFailure) {
        let url = failure.url
        switch failure.missing {
        case .file?:
            title = "File Not Found"
            message = "\(Self.unbroken(url?.lastPathComponent ?? "The file")) was moved or deleted."
            return
        case .folder?:
            title = "Folder Not Found"
            let folder = url.map { $0.hasDirectoryPath ? $0 : $0.deletingLastPathComponent() }
                .map { Self.unbroken($0.lastPathComponent) }
            message = folder.map { "The \($0) folder was moved or deleted." } ?? "The folder was moved or deleted."
            return
        case .machine(let machine)?:
            title = "Can't Reach \(machine)"
            message = "The page loads when \(Self.unbroken(machine)) reconnects."
            return
        case nil:
            break
        }
        if let url, url.isFileURL {
            title = "Page Didn't Load"
            message = "ZenTerm couldn't show \(Self.unbroken(url.lastPathComponent))."
            return
        }
        let site = url?.host(percentEncoded: false).map(Self.unbroken) ?? "the site"
        let place = url.map { Self.unbroken(Self.hostAndPort($0)) } ?? site
        switch failure.code {
        case .cannotFindHost?, .dnsLookupFailed?:
            title = "Can't Find the Server"
            message = "No server answers to \(site). Check the address."
        case .cannotConnectToHost?:
            title = "Can't Connect"
            message =
                url.map(PageAddress.isLoopback) == true
                ? "Nothing is listening on \(place). Start its server, then reload."
                : "The server at \(site) refused the connection."
        case .notConnectedToInternet?, .internationalRoamingOff?, .dataNotAllowed?:
            title = "This Mac Is Offline"
            message = "Connect to the internet, then reload."
        case .timedOut?:
            title = "The Server Didn't Answer"
            message = "The server at \(site) didn't answer in time."
        case .networkConnectionLost?:
            title = "The Connection Dropped"
            message = "The connection to \(site) dropped before the page loaded."
        case .secureConnectionFailed?, .serverCertificateHasBadDate?, .serverCertificateUntrusted?,
            .serverCertificateHasUnknownRoot?, .serverCertificateNotYetValid?, .clientCertificateRejected?,
            .clientCertificateRequired?:
            title = "Can't Verify the Site"
            message = "ZenTerm can't make a secure connection to \(site)."
        case .fileDoesNotExist?:
            title = "File Not Found"
            message = "No file at \(url.map { Self.unbroken($0.path) } ?? "this address")."
        case .badURL?, .unsupportedURL?:
            title = "Can't Open This Address"
            message = "A page can't load \(url.map { Self.unbroken($0.absoluteString) } ?? "this address")."
        case nil:
            title = "Page Didn't Load"
            message = failure.message
        default:
            title = "Page Didn't Load"
            message = "ZenTerm couldn't load \(site)."
        }
    }

    // A word joiner between each character keeps a name on one line, where it would break at a hyphen or a slash.
    private static func unbroken(_ name: String) -> String {
        DisplayName.singleLine(name).map(String.init).joined(separator: "\u{2060}")
    }

    private static func hostAndPort(_ url: URL) -> String {
        let name = url.host(percentEncoded: false) ?? ""
        let host = name.contains(":") ? "[\(name)]" : name
        return url.port.map { "\(host):\($0)" } ?? host
    }
}
