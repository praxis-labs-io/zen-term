import Foundation
import ZenTermCore

// One page a pane showed: the file or URL it loads from again, and the id of the machine it loads through, nil
// for this Mac.
nonisolated struct RecentPage: Codable, Equatable, Identifiable, Sendable {
    let address: URL
    let machine: String?
    let title: String
    let contentType: String?

    var id: String { Self.id(of: address, on: machine) }
    var file: URL? { address.isFileURL ? address : nil }

    static func id(of address: URL, on machine: String?) -> String {
        recentPageId(address: address.absoluteString, machine: machine)
    }

    // Nil for a page with no address a later launch can load, and for a temporary file.
    init?(url: URL, file: URL? = nil, title: String, contentType: String? = nil, machine: String? = nil) {
        let address = (file ?? url).absoluteURL
        let pathParts = Array(address.pathComponents.dropFirst())
        guard keepsRecentPage(scheme: address.scheme ?? "", host: address.host(), pathParts: pathParts) else {
            return nil
        }
        self.address = address
        self.machine = machine
        self.title = title
        self.contentType = contentType
    }
}
